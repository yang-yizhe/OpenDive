import AXorcist
import ApplicationServices
import CoreGraphics
import Foundation

public struct AXExtractionResult: Sendable {
    public let status: PerceptionStatus
    public let appName: String
    public let bundleID: String
    public let windowTitle: String
    public let windowFrame: CGRect
    public let viewportSize: CGSize
    /// Snapshots carry temporary id 0; `AXDiffEngine` assigns stable ids.
    public let nodes: [AXElementSnapshot]
    public let hasFocusedSecureInput: Bool

    public init(
        status: PerceptionStatus,
        appName: String = "",
        bundleID: String = "",
        windowTitle: String = "",
        windowFrame: CGRect = .zero,
        viewportSize: CGSize = .zero,
        nodes: [AXElementSnapshot] = [],
        hasFocusedSecureInput: Bool = false
    ) {
        self.status = status
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.windowFrame = windowFrame
        self.viewportSize = viewportSize
        self.nodes = nodes
        self.hasFocusedSecureInput = hasFocusedSecureInput
    }
}

public protocol AXTreeExtracting: Sendable {
    func extract(
        activeApp: ActiveApplicationInfo,
        privacyPolicy: PrivacyPolicy
    ) async -> AXExtractionResult
}

/// AXorcist-backed extractor with focus scoping, viewport filtering, secure
/// field redaction and a hard traversal budget.
@MainActor
public final class AXTreeExtractor: AXTreeExtracting {
    private let maxVisitedElements = 1_600
    private let maxDepth = 28
    private let maxInteractiveNodes = 260
    private let maxModalScan = 450

    public init() {}

    public func extract(
        activeApp: ActiveApplicationInfo,
        privacyPolicy: PrivacyPolicy
    ) async -> AXExtractionResult {
        let base = AXExtractionResult(
            status: .ok,
            appName: activeApp.name,
            bundleID: activeApp.bundleID ?? "",
            windowTitle: ""
        )

        // Privacy gate runs before any AX read. A blocked app contributes zero
        // text and zero visual data.
        if privacyPolicy.isBlocked(bundleID: activeApp.bundleID, appName: activeApp.name) {
            return AXExtractionResult(
                status: .privacyBlocked,
                appName: activeApp.name,
                bundleID: activeApp.bundleID ?? ""
            )
        }

        guard AXIsProcessTrusted() else {
            return AXExtractionResult(
                status: .accessibilityDenied,
                appName: base.appName,
                bundleID: base.bundleID
            )
        }

        guard let application = Element.application(for: activeApp.pid) else {
            return AXExtractionResult(
                status: .noFocusedWindow,
                appName: base.appName,
                bundleID: base.bundleID
            )
        }

        let focusedElement = application.focusedUIElement()
        let focusedRole = focusedElement?.role() ?? ""
        let focusedSecure = focusedRole == "AXSecureTextField" || focusedRole == "AXSecureTextField"
            || normalizeRole(focusedRole) == "SecureTextField"

        guard let window = application.focusedWindow()
            ?? application.mainWindow()
            ?? application.windows()?.first
        else {
            return AXExtractionResult(
                status: .noFocusedWindow,
                appName: base.appName,
                bundleID: base.bundleID,
                hasFocusedSecureInput: focusedSecure
            )
        }

        let windowFrame = window.frame() ?? .zero
        let windowTitle = firstNonEmpty(window.title(), window.descriptionText(), activeApp.name)
        let root = modalRoot(in: window) ?? window

        // Discover any open native dropdown menus, popovers, or floating panels
        // owned by this application (which often live outside `focusedWindow`
        // or extend beyond `windowFrame`) and traverse them FIRST without
        // clipping to `windowFrame`.
        let popupRoots = collectFloatingMenusAndPopups(
            application: application,
            mainWindow: window,
            focusedElement: focusedElement
        )
        var visited = Set<Element>()
        var nodes: [AXElementSnapshot] = []
        for popup in popupRoots {
            let popupNodes = traverse(
                root: popup,
                windowFrame: windowFrame,
                clipToWindowFrame: false,
                allowMenuTextFallback: true,
                visited: &visited,
                budget: max(0, maxInteractiveNodes - nodes.count),
                hasFocusedSecureInput: focusedSecure
            )
            nodes.append(contentsOf: popupNodes)
            if nodes.count >= maxInteractiveNodes { break }
        }
        if nodes.count < maxInteractiveNodes {
            let mainNodes = traverse(
                root: root,
                windowFrame: windowFrame,
                clipToWindowFrame: true,
                allowMenuTextFallback: false,
                visited: &visited,
                budget: maxInteractiveNodes - nodes.count,
                hasFocusedSecureInput: focusedSecure
            )
            nodes.append(contentsOf: mainNodes)
        }

        let viewport = windowFrame.width > 0 && windowFrame.height > 0
            ? windowFrame.size
            : CGSize(width: 0, height: 0)

        return AXExtractionResult(
            status: .ok,
            appName: activeApp.name,
            bundleID: activeApp.bundleID ?? "",
            windowTitle: windowTitle,
            windowFrame: windowFrame,
            viewportSize: viewport,
            nodes: nodes,
            hasFocusedSecureInput: focusedSecure
        )
    }

    // MARK: - Focus scoping & open menus / popovers

    private func collectFloatingMenusAndPopups(
        application: Element,
        mainWindow: Element,
        focusedElement: Element?
    ) -> [Element] {
        var popups: [Element] = []
        var seen = Set<Element>([mainWindow])
        let popupRoles: Set<String> = ["Menu", "Popover", "Sheet", "Dialog"]
        let popupSubroles: Set<String> = [
            "Popover", "Dialog", "SystemDialog", "FloatingWindow", "Sheet", "Unknown",
        ]

        // 1. Direct application children (native NSMenu / NSPopUpButton menus live here).
        if let appChildren = application.children(strict: true) {
            for child in appChildren where !seen.contains(child) {
                if child.isHidden() ?? false { continue }
                let role = normalizeRole(child.role() ?? "")
                if popupRoles.contains(role) {
                    seen.insert(child)
                    popups.append(child)
                }
            }
        }

        // 2. Additional visible windows (popovers, floating menus, custom dropdowns).
        if let windows = application.windows() {
            for win in windows where !seen.contains(win) {
                if win.isHidden() ?? false { continue }
                let frame = win.frame() ?? .zero
                guard frame.width >= 20, frame.height >= 16 else { continue }
                let role = normalizeRole(win.role() ?? "")
                let subrole = normalizeRole(win.subrole() ?? "")
                let isPopupLike = popupRoles.contains(role)
                    || popupSubroles.contains(subrole)
                    || (win.title() ?? "").isEmpty
                if isPopupLike {
                    seen.insert(win)
                    popups.append(win)
                    if popups.count >= 6 { break }
                }
            }
        }

        // 3. Menu directly attached as child of the currently focused control.
        if let focusedElement, let children = focusedElement.children(strict: true) {
            for child in children where !seen.contains(child) {
                if child.isHidden() ?? false { continue }
                let role = normalizeRole(child.role() ?? "")
                if popupRoles.contains(role) {
                    seen.insert(child)
                    popups.append(child)
                }
            }
        }

        return popups
    }

    private func modalRoot(in window: Element) -> Element? {
        if let sheets = window.sheets(), let sheet = sheets.first(where: { !($0.isHidden() ?? false) }) {
            return sheet
        }

        var current: [Element] = window.children(strict: true) ?? []
        var visited = Set<Element>()
        var scanned = 0
        var depth = 0
        let modalRoles: Set<String> = ["Sheet", "Dialog", "Popover"]

        while !current.isEmpty, scanned < maxModalScan, depth < 8 {
            var next: [Element] = []
            for element in current {
                scanned += 1
                if scanned > maxModalScan { break }
                guard visited.insert(element).inserted else { continue }
                if element.isHidden() ?? false { continue }
                let role = normalizeRole(element.role() ?? "")
                let subrole = normalizeRole(element.subrole() ?? "")
                if modalRoles.contains(role) || (role == "Window" && modalRoles.contains(subrole)) {
                    return element
                }
                if let children = element.children(strict: true) {
                    next.append(contentsOf: children)
                }
            }
            current = next
            depth += 1
        }
        return nil
    }

    // MARK: - Tree flattening

    private func traverse(
        root: Element,
        windowFrame: CGRect,
        clipToWindowFrame: Bool,
        allowMenuTextFallback: Bool,
        visited: inout Set<Element>,
        budget: Int,
        hasFocusedSecureInput: Bool
    ) -> [AXElementSnapshot] {
        guard budget > 0 else { return [] }
        var snapshots: [AXElementSnapshot] = []
        var queue: [(element: Element, depth: Int)] = [(root, 0)]
        var head = 0

        while head < queue.count,
              visited.count < maxVisitedElements,
              snapshots.count < budget
        {
            let item = queue[head]
            head += 1
            guard item.depth <= maxDepth else { continue }
            guard visited.insert(item.element).inserted else { continue }

            let rawRole = item.element.role() ?? ""
            let role = normalizeRole(rawRole)
            if role == "ScrollBar" || role == "Splitter" {
                continue
            }
            if item.element.isHidden() ?? false {
                continue
            }

            let frame = item.element.frame() ?? .zero
            let validFrame = frame.width >= 1
                && frame.height >= 1
                && !frame.isNull
                && !frame.isInfinite
            let intersectsViewport = !clipToWindowFrame
                || windowFrame.width <= 0
                || windowFrame.height <= 0
                || frame.intersects(windowFrame)

            let isMenuRowText = allowMenuTextFallback && (role == "StaticText" || role == "Row" || role == "Cell")
            if (isInteractiveRole(role) || isMenuRowText), validFrame, intersectsViewport {
                let isSecure = rawRole == "AXSecureTextField" || role == "SecureTextField"
                let title = firstNonEmpty(
                    item.element.title(),
                    item.element.descriptionText(),
                    item.element.help()
                )
                let value = isSecure ? "" : stringValue(item.element.value())
                let identifier = item.element.identifier() ?? ""
                if isMenuRowText && title.isEmpty && value.isEmpty {
                    // Skip unnamed layout containers inside popups.
                } else {
                    let snapshot = AXElementSnapshot(
                        id: 0,
                        role: role,
                        title: title,
                        value: value,
                        identifier: identifier,
                        frame: frame,
                        isInteractable: true,
                        isSecure: isSecure,
                        isEnabled: item.element.isEnabled() ?? true,
                        element: item.element
                    )
                    snapshots.append(snapshot)
                    if snapshots.count >= budget { break }
                }
            }

            if item.depth < maxDepth,
               let children = item.element.children(strict: true)
            {
                for child in children where queue.count < maxVisitedElements {
                    queue.append((child, item.depth + 1))
                }
            }
        }

        _ = hasFocusedSecureInput
        return snapshots
    }

    private func isInteractiveRole(_ role: String) -> Bool {
        switch role {
        case "Button", "TextField", "TextArea", "SecureTextField", "SearchField",
             "MenuItem", "MenuButton", "PopUpButton", "ComboBox", "Link",
             "CheckBox", "RadioButton", "Slider", "Tab", "Toggle",
             "Incrementor", "ColorWell", "DisclosureTriangle":
            return true
        default:
            return false
        }
    }

    private func normalizeRole(_ rawRole: String) -> String {
        if rawRole.hasPrefix("AX") {
            return String(rawRole.dropFirst(2))
        }
        return rawRole
    }

    private func stringValue(_ value: Any?) -> String {
        guard let value else { return "" }
        if let string = value as? String {
            return string
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        if let attributed = value as? NSAttributedString {
            return attributed.string
        }
        return ""
    }

    private func firstNonEmpty(_ values: String?...) -> String {
        for case let value? in values {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return ""
    }
}
