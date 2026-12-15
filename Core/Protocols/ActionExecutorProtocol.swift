import CoreGraphics
import Foundation

public struct ExecutionContext: Sendable {
    public var mode: ExecutionMode
    public var nodeMap: [Int: AXElementSnapshot]
    public var frontmostBundleID: String?
    public var frontmostAppName: String?
    public var windowFrame: CGRect?
    public var allowBackgroundAX: Bool
    /// Set after the user confirms via `ask_confirm`; skips the local safety
    /// guard for the retried action only.
    public var bypassSafetyGuard: Bool

    public init(
        mode: ExecutionMode,
        nodeMap: [Int: AXElementSnapshot] = [:],
        frontmostBundleID: String? = nil,
        frontmostAppName: String? = nil,
        windowFrame: CGRect? = nil,
        allowBackgroundAX: Bool = true,
        bypassSafetyGuard: Bool = false
    ) {
        self.mode = mode
        self.nodeMap = nodeMap
        self.frontmostBundleID = frontmostBundleID
        self.frontmostAppName = frontmostAppName
        self.windowFrame = windowFrame
        self.allowBackgroundAX = allowBackgroundAX
        self.bypassSafetyGuard = bypassSafetyGuard
    }
}

public enum ActionExecutionOutcome: Sendable, Equatable {
    case executed(String)
    case skipped(String)
    case confirmationRequired(reason: String)

    public var isSuccess: Bool {
        switch self {
        case .executed: return true
        case .skipped, .confirmationRequired: return false
        }
    }

    public var summary: String {
        switch self {
        case .executed(let detail): return detail
        case .skipped(let detail): return "跳过：\(detail)"
        case .confirmationRequired(let reason): return "需要确认：\(reason)"
        }
    }
}

public protocol ActionExecutorProtocol: Sendable {
    func execute(
        _ action: AgentAction,
        context: ExecutionContext
    ) async throws -> ActionExecutionOutcome

    /// Releases Cmd/Ctrl/Option/Shift key-up state to prevent stuck modifiers.
    func releaseAllModifiers() async

    /// Cancels in-flight synthetic input and clears the executor queue.
    func cancelAll() async
}

public enum SafetyDecision: Sendable, Equatable {
    case allow
    case requireConfirmation(reason: String)
}

public protocol SafetyGuardProtocol: Sendable {
    func evaluate(action: AgentAction, context: ExecutionContext) -> SafetyDecision
}
