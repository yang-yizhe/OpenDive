import Foundation

/// Minimal on-device safety layer in front of every side-effecting action.
public struct LocalSafetyGuard: SafetyGuardProtocol, Sendable {
    public init() {}

    public func evaluate(action: AgentAction, context: ExecutionContext) -> SafetyDecision {
        switch action {
        case .hotkey(let keys):
            let tokens = Set(HotkeyParser.normalizedTokens(from: keys))
            let hasCommand = tokens.contains("cmd")
            if hasCommand && (tokens.contains("backspace") || tokens.contains("forwarddelete")) {
                return .requireConfirmation(
                    reason: "检测到 Cmd+Backspace（可能删除文件），请确认是否继续。"
                )
            }
            if hasCommand && tokens.contains("return") {
                return .requireConfirmation(
                    reason: "检测到 Cmd+Return（可能发送邮件或消息），请确认是否继续。"
                )
            }
            return .allow

        case .type(let text, _):
            guard isTerminal(bundleID: context.frontmostBundleID, appName: context.frontmostAppName) else {
                return .allow
            }
            let lowered = text.lowercased()
            let hasSudo = lowered.range(
                of: #"(^|[\s;&|])sudo(\s|$)"#,
                options: .regularExpression
            ) != nil
            let hasRecursiveForceDelete = lowered.contains("rm -rf") || lowered.contains("rm -fr")
            if hasSudo || hasRecursiveForceDelete {
                return .requireConfirmation(
                    reason: "检测到终端中的高危命令（rm -rf / sudo），请确认是否继续。"
                )
            }
            return .allow

        case .click, .doubleClick, .rightClick, .scroll, .find,
             .focusApp, .visualClick, .listWindows,
             .openApp, .openUrl, .spotlightLaunch, .adjustVolume,
             .inspectScreen, .drawHint, .drawCircle, .drawArrow,
             .drawShape, .drawStroke, .clearInk, .dragPath,
             .askConfirm, .speak, .yield, .finish:
            return .allow
        }
    }

    private func isTerminal(bundleID: String?, appName: String?) -> Bool {
        let terminalBundleIDs: Set<String> = [
            "com.apple.terminal",
            "com.googlecode.iterm2",
            "dev.warp.warp-stable",
            "dev.warp.warp",
        ]
        if let bundleID, terminalBundleIDs.contains(bundleID.lowercased()) {
            return true
        }
        if let appName {
            let lowered = appName.lowercased()
            if lowered.contains("terminal") || lowered.contains("iterm") || lowered.contains("warp") {
                return true
            }
        }
        return false
    }
}
