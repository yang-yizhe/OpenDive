import AppKit
import CoreGraphics
import Foundation
import OpenDiveKit

/// Local manual trigger for Phase 2 acceptance checks. Run from the repository:
///
///     swift run OpenDiveDebug type "修复登录页崩溃"
///     swift run OpenDiveDebug click 720 450
///     swift run OpenDiveDebug monitor
///
/// `--delay 5` inserts a countdown so you can focus Chrome/Finder first.
@main
struct ExecutorDebugMain {
    @MainActor
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let command = arguments.first else {
            printUsage()
            exit(2)
        }
        do {
            switch command {
            case "type":
                try await runType(Array(arguments.dropFirst()))
            case "click":
                try await runClick(Array(arguments.dropFirst()))
            case "hotkey":
                try await runHotkey(Array(arguments.dropFirst()))
            case "scroll":
                try await runScroll(Array(arguments.dropFirst()))
            case "monitor":
                try await runMonitor()
            case "perceive":
                try await runPerceive()
            case "help", "--help", "-h":
                printUsage()
            default:
                printUsage()
                exit(2)
            }
        } catch {
            print("❌ \(error.localizedDescription)")
            exit(1)
        }
    }

    @MainActor
    private static func makeContext(mode: ExecutionMode = .drive) -> ExecutionContext {
        let frontmost = NSWorkspace.shared.frontmostApplication
        return ExecutionContext(
            mode: mode,
            frontmostBundleID: frontmost?.bundleIdentifier,
            frontmostAppName: frontmost?.localizedName
        )
    }

    @MainActor
    private static func sleepIfRequested(_ arguments: [String]) async throws {
        if let index = arguments.firstIndex(of: "--delay"), index + 1 < arguments.count {
            let seconds = Double(arguments[index + 1]) ?? 3
            let clamped = max(0, min(seconds, 30))
            if clamped > 0 {
                print("⏳ \(Int(clamped)) 秒后将执行，请切换到目标窗口并聚焦输入框…")
                try await Task.sleep(for: .seconds(clamped))
            }
        }
    }

    @MainActor
    private static func runType(_ arguments: [String]) async throws {
        var positional: [String] = []
        var submit = false
        var index = 0
        while index < arguments.count {
            if arguments[index] == "--submit" {
                submit = true
            } else if arguments[index] == "--delay" {
                index += 1
            } else {
                positional.append(arguments[index])
            }
            index += 1
        }
        guard !positional.isEmpty else {
            printUsage()
            exit(2)
        }
        try await sleepIfRequested(arguments)
        let text = positional.joined(separator: " ")
        let clipboard = SystemClipboardAccess()
        let before = clipboard.describeBackup()
        let executor = ActionExecutor()
        let outcome = try await executor.execute(
            .type(text: text, submit: submit),
            context: makeContext()
        )
        let clipboardIntact = clipboard.describeBackup() == before
        print("动作结果：\(outcome.summary)")
        print("剪贴板恢复：\(clipboardIntact ? "✅ 与执行前一致" : "❌ 与执行前不一致")")
        print("请检查目标应用是否收到：\(text)")
        if !clipboardIntact { exit(1) }
        if !outcome.isSuccess { exit(1) }
    }

    @MainActor
    private static func runClick(_ arguments: [String]) async throws {
        guard let x = Double(argumentValue(arguments, at: 0) ?? ""),
              let y = Double(argumentValue(arguments, at: 1) ?? "")
        else {
            print("用法：OpenDiveDebug click <x> <y> [--delay N]")
            exit(2)
        }
        try await sleepIfRequested(arguments)
        let executor = ActionExecutor()
        let outcome = try await executor.execute(
            .click(id: nil, x: x, y: y),
            context: makeContext()
        )
        print("动作结果：\(outcome.summary)")
        if !outcome.isSuccess { exit(1) }
    }

    @MainActor
    private static func runHotkey(_ arguments: [String]) async throws {
        guard let raw = argumentValue(arguments, at: 0) else {
            print("用法：OpenDiveDebug hotkey cmd,c [--delay N]")
            exit(2)
        }
        try await sleepIfRequested(arguments)
        let keys = raw.split(separator: ",").map { String($0) }
        let executor = ActionExecutor()
        let outcome = try await executor.execute(.hotkey(keys: keys), context: makeContext())
        print("动作结果：\(outcome.summary)")
        if case .confirmationRequired(let reason) = outcome {
            print("安全拦截：\(reason)")
            exit(1)
        }
    }

    @MainActor
    private static func runScroll(_ arguments: [String]) async throws {
        guard let dx = Double(argumentValue(arguments, at: 0) ?? ""),
              let dy = Double(argumentValue(arguments, at: 1) ?? "")
        else {
            print("用法：OpenDiveDebug scroll <dx> <dy> [x y] [--delay N]")
            exit(2)
        }
        let x = Double(argumentValue(arguments, at: 2) ?? "")
        let y = Double(argumentValue(arguments, at: 3) ?? "")
        try await sleepIfRequested(arguments)
        let executor = ActionExecutor()
        let outcome = try await executor.execute(
            .scroll(dx: dx, dy: dy, x: x, y: y),
            context: makeContext()
        )
        print("动作结果：\(outcome.summary)")
        if !outcome.isSuccess { exit(1) }
    }

    @MainActor
    private static func runMonitor() async throws {
        let monitor = EmergencyStopMonitor()
        let stream = monitor.events()
        print("监听已请求启动。请快速连按两次 Esc，或在 Drive 模式下移动物理鼠标 > 30px。等待最多 30 秒…")
        try await monitor.start()
        let signal = await withTaskGroup(of: EmergencySignal?.self) { group -> EmergencySignal? in
            group.addTask {
                var iterator = stream.makeAsyncIterator()
                return await iterator.next()
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(30))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        await monitor.stop()
        if let signal {
            print(signal == .emergencyStop ? "✅ 捕获 EMERGENCY_STOP（命令/修饰键已释放）" : "✅ 捕获 HUMAN_TAKEOVER（物理鼠标抢占）")
        } else {
            print("⏱️ 超时未捕获信号")
            exit(1)
        }
    }

    @MainActor
    private static func runPerceive() async throws {
        guard AXIsProcessTrusted() else {
            print("❌ 需要辅助功能权限才能读取 AX Tree。请先在系统设置中授权。")
            exit(1)
        }
        let engine = HybridPerceptionEngine(
            extractor: AXTreeExtractor(),
            privacyPolicyProvider: {
                PrivacyPolicy(bundleIDs: PrivacyDefaults.bundleIDs)
            }
        )
        let clock = ContinuousClock()
        for pass in 1...2 {
            let started = clock.now
            let payload = try await engine.capture(PerceptionRequest())
            let elapsed = started.duration(to: clock.now)
            let ms = Double(elapsed.components.seconds) * 1000
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000
            print("── 第 \(pass) 次抓取（\(Int(ms.rounded())) ms，状态 \(payload.status.rawValue)，\(payload.nodeCount) 个节点）──")
            print(payload.diffText)
        }
        print("提示：切换到 1Password/Bitwarden/Keychain Access 后再次运行应返回 privacy_blocked 且无任何文本。")
    }

    private static func argumentValue(_ arguments: [String], at index: Int) -> String? {
        var positionals: [String] = []
        var i = 0
        while i < arguments.count {
            if arguments[i] == "--delay" {
                i += 2
                continue
            }
            if arguments[i].hasPrefix("--") {
                i += 1
                continue
            }
            positionals.append(arguments[i])
            i += 1
        }
        return index < positionals.count ? positionals[index] : nil
    }

    private static func printUsage() {
        print("""
        OpenDive 本地执行器调试触发器（需要辅助功能权限）

          swift run OpenDiveDebug type "修复登录页崩溃" [--submit] [--delay 5]
          swift run OpenDiveDebug click <x> <y> [--delay 5]
          swift run OpenDiveDebug hotkey cmd,c [--delay 5]
          swift run OpenDiveDebug scroll <dx> <dy> [x y] [--delay 5]
          swift run OpenDiveDebug monitor
          swift run OpenDiveDebug perceive

        type 会打印剪贴板恢复校验结果；monitor 用于验证双击 Esc 急停与物理鼠标抢占；
        perceive 连续抓取两次并打印 AX Diff 文本与 T2 耗时。
        """)
    }
}

private extension SystemClipboardAccess {
    func describeBackup() -> String {
        let payload = backup()
        return payload.items.map { item in
            item.entries.map { "\($0.type)=\($0.data.base64EncodedString())" }
                .joined(separator: "|")
        }.joined(separator: "||")
    }
}
