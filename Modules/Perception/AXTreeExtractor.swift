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
        let nodes = traverse(
            root: root,
            windowFrame: windowFrame,
            hasFocusedSecureInput: focusedSecure
        )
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

    // MARK: - Focus scoping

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
        hasFocusedSecureInput: Bool
    ) -> [AXElementSnapshot] {
        var snapshots: [AXElementSnapshot] = []
        var visited = Set<Element>()
        var queue: [(element: Element, depth: Int)] = [(root, 0)]
        var head = 0

        while head < queue.count,
              visited.count < maxVisitedElements,
              snapshots.count < maxInteractiveNodes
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
            let intersectsViewport = windowFrame.width <= 0 || windowFrame.height <= 0
                || frame.intersects(windowFrame)

            if isInteractiveRole(role), validFrame, intersectsViewport {
                let isSecure = rawRole == "AXSecureTextField" || role == "SecureTextField"
                let title = firstNonEmpty(
                    item.element.title(),
                    item.element.descriptionText(),
                    item.element.help()
                )
                let value = isSecure ? "" : stringValue(item.element.value())
                let identifier = item.element.identifier() ?? ""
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
                if snapshots.count >= maxInteractiveNodes { break }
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
