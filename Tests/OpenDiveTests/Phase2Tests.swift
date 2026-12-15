import CoreGraphics
import Foundation
@testable import OpenDiveKit

@MainActor
final class RecordingInputPoster: InputPosting {
    struct Click: Equatable {
        let point: CGPoint
        let kind: MouseClickKind
    }

    var clicks: [Click] = []
    var unicodeTexts: [String] = []
    var pasteCount = 0
    var returnCount = 0
    var releaseCount = 0
    var hotkeys: [[String]] = []
    var scrolls: [(dx: Double, dy: Double, point: CGPoint?)] = []
    var events: [String] = []

    func moveMouse(to point: CGPoint) {
        events.append("move")
    }

    func click(at point: CGPoint, kind: MouseClickKind) {
        clicks.append(Click(point: point, kind: kind))
        events.append("click")
    }

    func scroll(dx: Double, dy: Double, at point: CGPoint?) {
        scrolls.append((dx, dy, point))
        events.append("scroll")
    }

    func sendHotkey(keys: [String]) throws {
        hotkeys.append(keys)
        events.append("hotkey")
    }

    func sendUnicodeText(_ text: String) {
        unicodeTexts.append(text)
        events.append("unicode:\(text)")
    }

    func sendPasteShortcut() {
        pasteCount += 1
        events.append("paste")
    }

    func sendReturn() {
        returnCount += 1
        events.append("return")
    }

    func releaseAllModifiers() {
        releaseCount += 1
        events.append("release")
    }
}

@MainActor
final class InMemoryClipboardAccess: ClipboardAccess {
    var text: String
    var writeCount = 0
    var restoreCount = 0

    init(text: String) {
        self.text = text
    }

    func backup() -> ClipboardPayload {
        guard !text.isEmpty else { return ClipboardPayload(items: []) }
        return ClipboardPayload(items: [
            ClipboardPayload.Item(entries: [
                ClipboardPayload.Entry(type: "public.utf8-plain-text", data: Data(text.utf8)),
            ]),
        ])
    }

    func writeText(_ text: String) {
        writeCount += 1
        self.text = text
    }

    func restore(_ payload: ClipboardPayload) {
        restoreCount += 1
        if let data = payload.items.first?.entries.first(where: { $0.type == "public.utf8-plain-text" })?.data,
           let restored = String(data: data, encoding: .utf8)
        {
            text = restored
        } else {
            text = ""
        }
    }
}

@MainActor
func runPhase2Tests(reporter: TestReporter) async {
    await reporter.test("浏览器白名单强制 CGEvent 直通，原生应用按三层降级") {
        for bundleID in [
            "com.google.Chrome",
            "com.apple.Safari",
            "company.thebrowser.Browser",
            "org.mozilla.firefox",
            "com.microsoft.edgemac",
            "com.brave.Browser",
        ] {
            try TestReporter.expect(ClickStrategyResolver.isBrowser(bundleID: bundleID), bundleID)
            try TestReporter.expectEqual(
                ClickStrategyResolver.tiers(isBrowser: true),
                [.cgEvent]
            )
        }
        try TestReporter.expect(!ClickStrategyResolver.isBrowser(bundleID: "com.apple.finder"))
        try TestReporter.expectEqual(
            ClickStrategyResolver.tiers(isBrowser: false),
            [.axPress, .axClick, .cgEvent]
        )
    }

    await reporter.test("浏览器点击读取节点 frame 中心并直接发送 CGEvent") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let snapshot = AXElementSnapshot(
            id: 12,
            role: "Button",
            title: "Search",
            frame: CGRect(x: 100, y: 200, width: 40, height: 20)
        )
        let context = ExecutionContext(
            mode: .drive,
            nodeMap: [12: snapshot],
            frontmostBundleID: "com.google.Chrome",
            frontmostAppName: "Google Chrome"
        )
        let outcome = try await executor.execute(.click(id: 12, x: nil, y: nil), context: context)
        try TestReporter.expectEqual(outcome, .executed("click #12 via CGEvent (browser direct CGEvent)"))
        try TestReporter.expectEqual(poster.clicks.count, 1)
        try TestReporter.expectEqual(poster.clicks.first?.kind, .left)
        try TestReporter.expectEqual(poster.clicks.first?.point, CGPoint(x: 120, y: 210))
    }

    await reporter.test("原生应用无 AX 元素时降级到 CGEvent，坐标点击与双击/右键正确") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let snapshot = AXElementSnapshot(
            id: 3,
            role: "Button",
            title: "OK",
            frame: CGRect(x: 10, y: 20, width: 60, height: 30)
        )
        let context = ExecutionContext(
            mode: .drive,
            nodeMap: [3: snapshot],
            frontmostBundleID: "com.apple.finder",
            frontmostAppName: "Finder"
        )

        let click = try await executor.execute(.click(id: 3, x: nil, y: nil), context: context)
        try TestReporter.expectEqual(click, .executed("click #3 via CGEvent"))

        let double = try await executor.execute(.doubleClick(id: 3, x: nil, y: nil), context: context)
        try TestReporter.expectEqual(double, .executed("double_click #3 via CGEvent"))

        let right = try await executor.execute(.rightClick(id: nil, x: 55, y: 66), context: context)
        try TestReporter.expectEqual(right, .executed("right_click (55, 66) via CGEvent"))

        try TestReporter.expectEqual(poster.clicks.map(\.kind), [.left, .doubleLeft, .right])
        try TestReporter.expectEqual(poster.clicks[0].point, CGPoint(x: 40, y: 35))
        try TestReporter.expectEqual(poster.clicks[2].point, CGPoint(x: 55, y: 66))

        var missingID = context
        missingID.nodeMap = [:]
        do {
            _ = try await executor.execute(.click(id: 99, x: nil, y: nil), context: missingID)
            throw TestFailure(message: "expected missingElement", file: #filePath, line: #line)
        } catch let error as ExecutorError {
            try TestReporter.expectEqual(error, .missingElement(99))
        }
        do {
            _ = try await executor.execute(.click(id: nil, x: 10, y: nil), context: context)
            throw TestFailure(message: "expected missingCoordinatePair", file: #filePath, line: #line)
        } catch let error as ExecutorError {
            try TestReporter.expectEqual(error, .missingCoordinatePair)
        }
    }

    await reporter.test("文本输入双轨策略：ASCII 短文本走 Unicode，中文/Emoji/多行走剪贴板") {
        try TestReporter.expectEqual(TextInputStrategyResolver.strategy(for: "hello world"), .unicodeKeys)
        try TestReporter.expectEqual(TextInputStrategyResolver.strategy(for: ""), .unicodeKeys)
        try TestReporter.expectEqual(TextInputStrategyResolver.strategy(for: "你好"), .clipboardPaste)
        try TestReporter.expectEqual(TextInputStrategyResolver.strategy(for: "hi 🙂"), .clipboardPaste)
        try TestReporter.expectEqual(TextInputStrategyResolver.strategy(for: "line1\nline2"), .clipboardPaste)
        try TestReporter.expectEqual(
            TextInputStrategyResolver.strategy(for: String(repeating: "a", count: 201)),
            .clipboardPaste
        )
    }

    await reporter.test("ASCII 输入走 CGEventKeyboardSetUnicodeString 并可提交回车") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "user clipboard")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let outcome = try await executor.execute(
            .type(text: "hello", submit: true),
            context: ExecutionContext(mode: .drive, frontmostBundleID: "com.apple.finder")
        )
        try TestReporter.expect(outcome.summary.contains("CGEventKeyboardSetUnicodeString"))
        try TestReporter.expectEqual(poster.unicodeTexts, ["hello"])
        try TestReporter.expectEqual(poster.pasteCount, 0)
        try TestReporter.expectEqual(poster.returnCount, 1)
        try TestReporter.expectEqual(clipboard.text, "user clipboard")
        try TestReporter.expectEqual(clipboard.writeCount, 0)
    }

    await reporter.test("中文输入走剪贴板粘贴并恢复用户原剪贴板内容") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "用户原来的剪贴板")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let outcome = try await executor.execute(
            .type(text: "修复登录页崩溃", submit: true),
            context: ExecutionContext(mode: .drive, frontmostBundleID: "com.google.Chrome")
        )
        try TestReporter.expect(outcome.summary.contains("clipboard paste"))
        try TestReporter.expectEqual(poster.events, ["paste", "return"])
        try TestReporter.expectEqual(poster.pasteCount, 1)
        try TestReporter.expectEqual(poster.returnCount, 1)
        try TestReporter.expectEqual(poster.unicodeTexts, [])
        try TestReporter.expectEqual(clipboard.text, "用户原来的剪贴板")
        try TestReporter.expectEqual(clipboard.writeCount, 1)
        try TestReporter.expectEqual(clipboard.restoreCount, 1)
    }

    await reporter.test("LocalSafetyGuard 拦截 Cmd+Backspace / Cmd+Return / 终端 rm -rf 与 sudo") {
        let guardrail = LocalSafetyGuard()
        let finder = ExecutionContext(mode: .drive, frontmostBundleID: "com.apple.finder", frontmostAppName: "Finder")
        let terminal = ExecutionContext(mode: .drive, frontmostBundleID: "com.apple.Terminal", frontmostAppName: "Terminal")

        for keys in [["cmd", "backspace"], ["command", "delete"], ["cmd", "backspace"], ["cmd", "return"], ["cmd", "enter"]] {
            let decision = guardrail.evaluate(action: .hotkey(keys: keys), context: finder)
            guard case .requireConfirmation = decision else {
                throw TestFailure(message: "快捷键 \(keys) 应触发确认", file: #filePath, line: #line)
            }
        }
        let allowHotkey = guardrail.evaluate(action: .hotkey(keys: ["cmd", "c"]), context: finder)
        try TestReporter.expectEqual(allowHotkey, .allow)

        for text in ["rm -rf /tmp/demo", "rm -fr ./build", "echo ok && sudo reboot", "sudo -i"] {
            let decision = guardrail.evaluate(action: .type(text: text, submit: true), context: terminal)
            guard case .requireConfirmation = decision else {
                throw TestFailure(message: "终端文本 \(text) 应触发确认", file: #filePath, line: #line)
            }
        }
        let safeTerminal = guardrail.evaluate(action: .type(text: "echo hello", submit: true), context: terminal)
        try TestReporter.expectEqual(safeTerminal, .allow)
        let nonTerminal = guardrail.evaluate(action: .type(text: "rm -rf /tmp/demo", submit: false), context: finder)
        try TestReporter.expectEqual(nonTerminal, .allow)
        let iterm = ExecutionContext(mode: .drive, frontmostBundleID: "com.googlecode.iterm2", frontmostAppName: "iTerm2")
        let itermDecision = guardrail.evaluate(action: .type(text: "sudo ls", submit: true), context: iterm)
        guard case .requireConfirmation = itermDecision else {
            throw TestFailure(message: "iTerm2 应被识别为终端", file: #filePath, line: #line)
        }
    }

    await reporter.test("执行器内置安全拦截，确认后可绕过并执行；Dry-run 不产生真实动作") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let context = ExecutionContext(mode: .drive, frontmostBundleID: "com.apple.finder")

        let blocked = try await executor.execute(.hotkey(keys: ["cmd", "backspace"]), context: context)
        guard case .confirmationRequired = blocked else {
            throw TestFailure(message: "应返回 confirmationRequired", file: #filePath, line: #line)
        }
        try TestReporter.expectEqual(poster.hotkeys.count, 0)

        var confirmed = context
        confirmed.bypassSafetyGuard = true
        let allowed = try await executor.execute(.hotkey(keys: ["cmd", "backspace"]), context: confirmed)
        try TestReporter.expect(allowed.isSuccess)
        try TestReporter.expectEqual(poster.hotkeys.count, 1)

        let snapshot = AXElementSnapshot(
            id: 1,
            role: "Button",
            title: "Test",
            frame: CGRect(x: 0, y: 0, width: 100, height: 40)
        )
        let dry = ExecutionContext(
            mode: .dryRun,
            nodeMap: [1: snapshot],
            frontmostBundleID: "com.apple.finder"
        )
        let skipped = try await executor.execute(.click(id: 1, x: nil, y: nil), context: dry)
        try TestReporter.expectEqual(skipped, .skipped("Dry-run 模式不执行真实动作"))
        try TestReporter.expectEqual(poster.clicks.count, 0)
    }

    await reporter.test("HotkeyParser 支持常见快捷键映射并拒绝未知键") {
        let chord = try HotkeyParser.parse(["cmd", "shift", "t"])
        try TestReporter.expectEqual(chord.keyCode, 17)
        try TestReporter.expect(chord.flags.contains(.maskCommand))
        try TestReporter.expect(chord.flags.contains(.maskShift))
        let paste = try HotkeyParser.parse(["command", "v"])
        try TestReporter.expectEqual(paste.keyCode, 9)
        try TestReporter.expectThrows(HotkeyParseError.missingMainKey) {
            _ = try HotkeyParser.parse(["cmd", "shift"])
        }
        try TestReporter.expectThrows(HotkeyParseError.unsupportedKey("notakey")) {
            _ = try HotkeyParser.parse(["cmd", "notakey"])
        }
    }

    await reporter.test("双击 Esc 判定严格 < 400ms，并在触发后重置") {
        var detector = DoubleEscapeDetector(interval: 0.4)
        try TestReporter.expect(!detector.register(at: 10.0))
        try TestReporter.expect(detector.register(at: 10.39))
        try TestReporter.expect(!detector.register(at: 10.50))
        try TestReporter.expect(!detector.register(at: 10.90))
        try TestReporter.expect(!detector.register(at: 11.40))
        try TestReporter.expect(detector.register(at: 11.79))
    }

    await reporter.test("物理鼠标超过 30px 触发抢占，合成事件与释放模式不计入") {
        var tracker = HumanMovementTracker(threshold: 30)
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 0, y: 0), isSynthetic: false, armed: true))
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 10, y: 0), isSynthetic: false, armed: true))
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 20, y: 0), isSynthetic: false, armed: true))
        try TestReporter.expect(tracker.ingest(point: CGPoint(x: 31, y: 0), isSynthetic: false, armed: true))

        tracker.reset()
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 0, y: 0), isSynthetic: false, armed: true))
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 80, y: 80), isSynthetic: true, armed: true))
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 90, y: 80), isSynthetic: false, armed: true))
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 95, y: 80), isSynthetic: false, armed: true))

        tracker.reset()
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 0, y: 0), isSynthetic: false, armed: false))
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 100, y: 0), isSynthetic: false, armed: false))
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 110, y: 0), isSynthetic: false, armed: true))
        try TestReporter.expect(!tracker.ingest(point: CGPoint(x: 125, y: 0), isSynthetic: false, armed: true))
        try TestReporter.expect(tracker.ingest(point: CGPoint(x: 141, y: 0), isSynthetic: false, armed: true))
    }

    await reporter.test("执行器取消/急停时释放所有修饰键") {
        let poster = RecordingInputPoster()
        let executor = ActionExecutor(poster: poster, clipboard: InMemoryClipboardAccess(text: ""))
        await executor.releaseAllModifiers()
        await executor.cancelAll()
        try TestReporter.expectEqual(poster.releaseCount, 2)
    }
}
