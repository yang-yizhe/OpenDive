import AppKit
import ApplicationServices
import AXorcist
import CoreGraphics
import Foundation

public enum ExecutorError: Error, LocalizedError, Equatable, Sendable {
    case missingElement(Int)
    case missingCoordinates
    case missingCoordinatePair
    case invalidFrame(id: Int)
    case emptyText
    case invalidScroll
    case invalidNormalizedPoint
    case targetIsMarked(Int)
    case appNotFound(String)
    case notAnInstalledApp(String)
    case invalidURL(String)
    case unsupportedAction(String)

    public var errorDescription: String? {
        switch self {
        case .missingElement(let id):
            return "找不到 AX 节点 #\(id)（可能界面已变化，请重新感知）"
        case .missingCoordinates:
            return "点击动作缺少 id 或 x/y 坐标"
        case .missingCoordinatePair:
            return "坐标 x 与 y 必须同时提供"
        case .invalidFrame(let id):
            return "节点 #\(id) 没有可点击的有效屏幕区域"
        case .emptyText:
            return "输入文本为空"
        case .invalidScroll:
            return "滚动参数无效"
        case .invalidNormalizedPoint:
            return "归一化视觉坐标无效"
        case .targetIsMarked(let id):
            return "该位置落在已标记的控件 #\(id) 上，请改用 click(id:#\(id)) 或 find"
        case .appNotFound(let target):
            return "找不到可切换的应用：\(target)"
        case .notAnInstalledApp(let target):
            return "本地应用索引中没有「\(target)」。open_app 只用于已安装应用；页面上的链接、按钮或列表项请用 find/click；只有用户明确要搜索本地文件/系统项时才用 spotlight_launch"
        case .invalidURL(let raw):
            return "无效的网址：\(raw)"
        case .unsupportedAction(let op):
            return "执行器不处理动作：\(op)"
        }
    }
}

public enum ClickTier: String, Sendable, Equatable {
    case axPress = "AXPress"
    case axClick = "AXClick"
    case cgEvent = "CGEvent"
}

public enum ClickStrategyResolver {
    /// Mainstream browsers whose AX shims acknowledge AXPress without actually
    /// activating the web element. They must go straight to CGEvent.
    public static let browserBundleIDs: Set<String> = [
        "com.google.chrome",
        "com.apple.safari",
        "company.thebrowser.browser",
        "org.mozilla.firefox",
        "com.microsoft.edgemac",
        "com.brave.browser",
        "org.chromium.chromium",
    ]

    public static func isBrowser(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return browserBundleIDs.contains(bundleID.lowercased())
    }

    public static func tiers(isBrowser: Bool) -> [ClickTier] {
        isBrowser ? [.cgEvent] : [.axPress, .axClick, .cgEvent]
    }
}

public enum TextInputStrategy: Sendable, Equatable {
    case unicodeKeys
    case clipboardPaste
}

public enum TextInputStrategyResolver {
    /// Pure ASCII short single-line text uses `CGEventKeyboardSetUnicodeString`;
    /// Chinese, Emoji, multiline or long text goes through a temporary
    /// non-destructive clipboard paste.
    public static func strategy(for text: String) -> TextInputStrategy {
        guard !text.isEmpty else { return .unicodeKeys }
        let isPrintableASCII = text.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 0x20 && scalar.value <= 0x7E
        }
        return isPrintableASCII && text.count <= 200 ? .unicodeKeys : .clipboardPaste
    }
}

@MainActor
public final class ActionExecutor: ActionExecutorProtocol {
    private let poster: any InputPosting
    private let clipboard: any ClipboardAccess
    private let safetyGuard: any SafetyGuardProtocol

    public init(
        poster: any InputPosting = SystemInputPoster(),
        clipboard: any ClipboardAccess = SystemClipboardAccess(),
        safetyGuard: any SafetyGuardProtocol = LocalSafetyGuard()
    ) {
        self.poster = poster
        self.clipboard = clipboard
        self.safetyGuard = safetyGuard
    }

    public func execute(
        _ action: AgentAction,
        context: ExecutionContext
    ) async throws -> ActionExecutionOutcome {
        try Task.checkCancellation()

        if context.mode == .dryRun && action.isSideEffecting {
            return .skipped("Dry-run 模式不执行真实动作")
        }

        if action.isSideEffecting && !context.bypassSafetyGuard {
            if case .requireConfirmation(let reason) = safetyGuard.evaluate(action: action, context: context) {
                return .confirmationRequired(reason: reason)
            }
        }

        switch action {
        case .click(let id, let x, let y):
            return try executeClick(kind: .left, id: id, x: x, y: y, context: context)
        case .doubleClick(let id, let x, let y):
            return try executeClick(kind: .doubleLeft, id: id, x: x, y: y, context: context)
        case .rightClick(let id, let x, let y):
            return try executeClick(kind: .right, id: id, x: x, y: y, context: context)
        case .type(let text, let submit):
            return try await executeType(text: text, submit: submit, context: context)
        case .hotkey(let keys):
            try poster.sendHotkey(keys: keys)
            return .executed("hotkey \(keys.joined(separator: "+")) via CGEvent")
        case .scroll(let dx, let dy, let x, let y):
            return try executeScroll(dx: dx, dy: dy, x: x, y: y)
        case .dragPath(let points, let durationMs):
            return try executeDragPath(points: points, durationMs: durationMs, context: context)
        case .inspectScreen, .drawHint, .drawCircle, .drawArrow, .drawShape,
             .drawStroke, .clearInk, .askConfirm, .speak,
             .yield, .finish, .find:
            return .skipped("该动作由编排层或叠加层处理")
        case .listWindows:
            return .executed(executeListWindows())
        case .focusApp(let bundleID, let appName, let windowTitle):
            return try executeFocusApp(bundleID: bundleID, appName: appName, windowTitle: windowTitle)
        case .visualClick(let x, let y):
            return try executeVisualClick(x: x, y: y, context: context)
        case .openApp(let name):
            return try await executeOpenApp(name: name)
        case .openUrl(let url):
            return try executeOpenUrl(url: url)
        case .spotlightLaunch(let query):
            return try await executeSpotlightLaunch(query: query)
        case .adjustVolume(let operation):
            try SystemAudioController.adjust(operation)
            let verb: String
            switch operation {
            case .up: verb = "已调大音量"
            case .down: verb = "已调小音量"
            case .mute: verb = "已静音"
            case .unmute: verb = "已取消静音"
            }
            return .executed(verb)
        }
    }

    private func executeOpenApp(name: String) async throws -> ActionExecutionOutcome {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ExecutorError.appNotFound(name) }
        guard let entry = await ApplicationCatalog.shared.resolve(name: trimmed) else {
            // Never auto-fallback to Spotlight here. The local fast path only
            // routes resolved applications; page elements such as "第一个链接"
            // must be handled by the model with find/click. The model may still
            // explicitly choose spotlight_launch for a genuine local-file or
            // system-item search.
            throw ExecutorError.notAnInstalledApp(trimmed)
        }
        if let bundleID = entry.bundleIdentifier,
           let running = NSWorkspace.shared.runningApplications.first(where: {
               $0.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame
           }),
           running.activate(options: [.activateAllWindows])
        {
            return .executed("已切换到 \(entry.name) (\(bundleID))")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let app: NSRunningApplication = try await withCheckedThrowingContinuation { continuation in
            NSWorkspace.shared.openApplication(
                at: entry.url,
                configuration: configuration
            ) { app, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let app {
                    continuation.resume(returning: app)
                } else {
                    continuation.resume(throwing: ExecutorError.appNotFound(entry.name))
                }
            }
        }
        let suffix = app.bundleIdentifier.map { " (\($0))" } ?? ""
        return .executed("已打开 \(entry.name)\(suffix)")
    }

    private func executeOpenUrl(url raw: String) throws -> ActionExecutionOutcome {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ExecutorError.invalidURL(raw) }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto", "tel"].contains(scheme)
        else {
            throw ExecutorError.invalidURL(raw)
        }
        let opened = NSWorkspace.shared.open(url)
        guard opened else { throw ExecutorError.invalidURL(raw) }
        return .executed("已打开网址 \(url.absoluteString)")
    }

    private func executeSpotlightLaunch(query: String) async throws -> ActionExecutionOutcome {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ExecutorError.unsupportedAction("spotlight_launch 缺少查询词")
        }
        let backup = clipboard.backup()
        try Task.checkCancellation()
        try poster.sendHotkey(keys: ["cmd", "space"])
        try await Task.sleep(for: .milliseconds(150))
        if TextInputStrategyResolver.strategy(for: trimmed) == .clipboardPaste {
            clipboard.writeText(trimmed)
            try await Task.sleep(for: .milliseconds(30))
            poster.sendPasteShortcut()
            try await Task.sleep(for: .milliseconds(140))
            clipboard.restore(backup)
        } else {
            poster.sendUnicodeText(trimmed)
        }
        try await Task.sleep(for: .milliseconds(200))
        poster.sendReturn()
        return .executed("spotlight_launch：已在聚焦搜索中输入「\(trimmed)」并回车")
    }

    private func executeFocusApp(
        bundleID: String?,
        appName: String?,
        windowTitle: String?
    ) throws -> ActionExecutionOutcome {
        let running = NSWorkspace.shared.runningApplications
        let target: NSRunningApplication?
        if let bundleID, !bundleID.isEmpty {
            target = running.first { $0.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame }
        } else if let appName, !appName.isEmpty {
            let needle = appName.lowercased()
            target = running.first { ($0.localizedName ?? "").lowercased() == needle }
                ?? running.first { ($0.localizedName ?? "").lowercased().contains(needle) }
        } else {
            target = nil
        }
        guard let target else {
            throw ExecutorError.appNotFound(bundleID ?? appName ?? windowTitle ?? "(missing)")
        }
        let activated = target.activate(options: [.activateAllWindows])
        guard activated else {
            throw ExecutorError.appNotFound(target.localizedName ?? bundleID ?? appName ?? "应用")
        }
        let name = target.localizedName ?? bundleID ?? appName ?? "应用"
        let id = target.bundleIdentifier ?? "unknown"
        let titleNote = windowTitle.flatMap { $0.isEmpty ? nil : "，目标窗口标题：\($0)" } ?? ""
        return .executed("已切换到 \(name) (\(id))\(titleNote)")
    }

    private func executeListWindows() -> String {
        let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] ?? []
        let policy = PrivacyPolicy(bundleIDs: PrivacyDefaults.bundleIDs)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var rows: [String] = []
        var seen = Set<String>()
        for item in info {
            guard let layer = item[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let pid = item[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID else { continue }
            guard let name = item[kCGWindowOwnerName as String] as? String, !name.isEmpty else { continue }
            let bounds = item[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let width = (bounds["Width"] as? Double) ?? 0
            let height = (bounds["Height"] as? Double) ?? 0
            guard width >= 80, height >= 80 else { continue }
            let app = NSRunningApplication(processIdentifier: pid)
            let bundleID = app?.bundleIdentifier ?? ""
            if policy.isBlocked(bundleID: bundleID, appName: name) { continue }
            let title = (item[kCGWindowName as String] as? String) ?? ""
            let key = "\(pid)|\(title)"
            guard seen.insert(key).inserted else { continue }
            let x = (bounds["X"] as? Double) ?? 0
            let y = (bounds["Y"] as? Double) ?? 0
            rows.append(
                "- \(name) (\(bundleID.isEmpty ? "unknown" : bundleID)) pid=\(pid) "
                    + "title=\"\(title.isEmpty ? "(untitled)" : title)\" "
                    + "frame=(\(Int(x)),\(Int(y)),\(Int(width))x\(Int(height)))"
            )
            if rows.count >= 16 { break }
        }
        if rows.isEmpty {
            return "没有可列出的普通窗口（需要录屏权限读取窗口标题）"
        }
        return "可见窗口：\n" + rows.joined(separator: "\n")
    }

    private func executeVisualClick(
        x: Double,
        y: Double,
        context: ExecutionContext
    ) throws -> ActionExecutionOutcome {
        guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else {
            throw ExecutorError.invalidNormalizedPoint
        }
        guard let windowFrame = context.windowFrame,
              windowFrame.width > 0,
              windowFrame.height > 0
        else {
            throw ExecutorError.invalidNormalizedPoint
        }
        let point = CGPoint(
            x: windowFrame.minX + x * windowFrame.width,
            y: windowFrame.minY + y * windowFrame.height
        )
        // Pure canvas regions are allowed. If the point lands on an AX or OCR
        // target we already marked, prefer the stable id instead.
        if let marked = context.nodeMap.values.first(where: { node in
            node.isInteractable && node.frame.contains(point)
        }) {
            throw ExecutorError.targetIsMarked(marked.id)
        }
        poster.click(at: point, kind: .left)
        return .executed(
            "visual_click normalized(\(String(format: "%.3f", x)), \(String(format: "%.3f", y))) "
                + "at (\(Int(point.x)), \(Int(point.y))) via CGEvent"
        )
    }

    public func releaseAllModifiers() async {
        poster.releaseAllModifiers()
    }

    public func cancelAll() async {
        poster.releaseAllModifiers()
    }

    private func executeClick(
        kind: MouseClickKind,
        id: Int?,
        x: Double?,
        y: Double?,
        context: ExecutionContext
    ) throws -> ActionExecutionOutcome {
        let isBrowser = ClickStrategyResolver.isBrowser(bundleID: context.frontmostBundleID)

        if let id {
            guard let node = context.nodeMap[id] else {
                throw ExecutorError.missingElement(id)
            }
            let frame = node.frame
            guard frame.width > 0, frame.height > 0, !frame.isNull, !frame.isInfinite else {
                throw ExecutorError.invalidFrame(id: id)
            }

            // Native PopUpButton / MenuButton controls often block AXPress
            // until the popup closes; direct CGEvent click opens the dropdown
            // cleanly and returns immediately for the next perception round.
            let prefersDirectCGClick = isBrowser
                || node.role == "PopUpButton"
                || node.role == "MenuButton"
            if kind == .left, !prefersDirectCGClick, let element = node.element {
                if (try? element.performAction(.press)) != nil {
                    return .executed("click #\(id) via AXPress")
                }
                if (try? element.performAction("AXClick")) != nil {
                    return .executed("click #\(id) via AXClick")
                }
            }

            let point = CGPoint(x: frame.midX, y: frame.midY)
            poster.click(at: point, kind: kind)
            let strategy = isBrowser && kind == .left
                ? " (browser direct CGEvent)"
                : ""
            return .executed("\(kindLabel(kind)) #\(id) via CGEvent\(strategy)")
        }

        if let x, let y {
            guard x.isFinite, y.isFinite else {
                throw ExecutorError.missingCoordinatePair
            }
            let point: CGPoint
            if (0...1).contains(x), (0...1).contains(y),
               let frame = context.windowFrame,
               frame.width > 0, frame.height > 0
            {
                point = CGPoint(
                    x: frame.minX + CGFloat(x) * frame.width,
                    y: frame.minY + CGFloat(y) * frame.height
                )
            } else {
                point = CGPoint(x: x, y: y)
            }
            poster.click(at: point, kind: kind)
            return .executed("\(kindLabel(kind)) (\(Int(point.x)), \(Int(point.y))) via CGEvent")
        }
        if x != nil || y != nil {
            throw ExecutorError.missingCoordinatePair
        }
        throw ExecutorError.missingCoordinates
    }

    private func executeType(
        text: String,
        submit: Bool,
        context: ExecutionContext
    ) async throws -> ActionExecutionOutcome {
        if text.isEmpty {
            if submit {
                poster.sendReturn()
                return .executed("提交回车")
            }
            return .skipped("空文本")
        }

        // Fast native path: in non-browser apps, try setting AXValue directly on
        // an empty focused text field so we skip the 120ms clipboard-paste round
        // trip and leave the user's clipboard untouched.
        if !ClickStrategyResolver.isBrowser(bundleID: context.frontmostBundleID),
           tryDirectAXTextInsert(text)
        {
            if submit {
                poster.sendReturn()
            }
            return .executed("type \(text.count) chars via AXValue")
        }

        switch TextInputStrategyResolver.strategy(for: text) {
        case .unicodeKeys:
            poster.sendUnicodeText(text)
            if submit {
                poster.sendReturn()
            }
            return .executed("type \(text.count) chars via CGEventKeyboardSetUnicodeString")

        case .clipboardPaste:
            let backup = clipboard.backup()
            var restored = false
            clipboard.writeText(text)
            defer {
                if !restored {
                    clipboard.restore(backup)
                }
            }
            poster.sendPasteShortcut()
            try await Task.sleep(for: .milliseconds(120))
            clipboard.restore(backup)
            restored = true
            if submit {
                poster.sendReturn()
            }
            return .executed("type \(text.count) chars via clipboard paste, then restored clipboard")
        }
    }

    private func tryDirectAXTextInsert(_ text: String) -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        ) == .success,
            let focusedRef
        else {
            return false
        }
        let element = focusedRef as! AXUIElement

        var roleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXRoleAttribute as CFString,
            &roleRef
        ) == .success,
            let role = roleRef as? String,
            ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role)
        else {
            return false
        }

        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(
            element,
            kAXValueAttribute as CFString,
            &settable
        ) == .success, settable.boolValue else {
            return false
        }

        // Only direct-set when the field is currently empty so we never
        // overwrite existing text that the user meant to append to.
        var currentRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element,
            kAXValueAttribute as CFString,
            &currentRef
        ) == .success,
            let current = currentRef as? String,
            !current.isEmpty
        {
            return false
        }

        return AXUIElementSetAttributeValue(
            element,
            kAXValueAttribute as CFString,
            text as CFTypeRef
        ) == .success
    }

    private func executeScroll(dx: Double, dy: Double, x: Double?, y: Double?) throws -> ActionExecutionOutcome {
        guard dx.isFinite, dy.isFinite else {
            throw ExecutorError.invalidScroll
        }
        let point: CGPoint?
        if let x, let y {
            guard x.isFinite, y.isFinite else {
                throw ExecutorError.invalidScroll
            }
            point = CGPoint(x: x, y: y)
        } else if x != nil || y != nil {
            throw ExecutorError.missingCoordinatePair
        } else {
            point = nil
        }
        poster.scroll(dx: dx, dy: dy, at: point)
        if let point {
            return .executed("scroll dx=\(Int(dx)) dy=\(Int(dy)) at (\(Int(point.x)), \(Int(point.y))) via CGEvent")
        }
        return .executed("scroll dx=\(Int(dx)) dy=\(Int(dy)) at cursor via CGEvent")
    }

    private func executeDragPath(
        points: [ActionPoint],
        durationMs: Int?,
        context: ExecutionContext
    ) throws -> ActionExecutionOutcome {
        guard points.count >= 2 else {
            throw ExecutorError.unsupportedAction("drag_path 至少需要 2 个点")
        }
        let allNormalized = points.allSatisfy {
            $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y)
        }
        let resolved: [CGPoint]
        if allNormalized, let frame = context.windowFrame, frame.width > 0, frame.height > 0 {
            resolved = points.map {
                CGPoint(
                    x: frame.minX + CGFloat($0.x) * frame.width,
                    y: frame.minY + CGFloat($0.y) * frame.height
                )
            }
        } else {
            guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
                throw ExecutorError.missingCoordinatePair
            }
            resolved = points.map { CGPoint(x: $0.x, y: $0.y) }
        }
        let duration = max(40, min(600, durationMs ?? 180))
        poster.dragPath(points: resolved, durationMs: duration)
        return .executed("drag_path \(resolved.count) pts (\(duration)ms) via CGEvent")
    }

    private func kindLabel(_ kind: MouseClickKind) -> String {
        switch kind {
        case .left: return "click"
        case .doubleLeft: return "double_click"
        case .right: return "right_click"
        }
    }
}
