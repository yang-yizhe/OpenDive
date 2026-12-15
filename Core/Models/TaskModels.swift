import Foundation

/// Whether a task ends after one user request or keeps running until an
/// explicit stop / budget limit.
public enum TaskExecutionMode: String, Codable, Sendable, CaseIterable {
    case single
    case continuous

    public var title: String {
        switch self {
        case .single: return "单次任务"
        case .continuous: return "持续任务"
        }
    }
}

/// How the user wants to guard against ambient speech accidentally steering a
/// continuous task.
public enum VoiceSteeringMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case continuous
    case wakeWord

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .continuous: return "持续监听"
        case .wakeWord: return "唤醒词（OpenDive）"
        }
    }

    public var hint: String {
        switch self {
        case .continuous:
            return "持续任务期间，普通语音经轻量指令判定后作为改向；停止词始终有效。"
        case .wakeWord:
            return "持续任务期间，只有以“OpenDive / 小O”开头的语音才会改向；停止词仍然免唤醒。"
        }
    }
}

/// One user-visible exchange. Reasoning / chain-of-thought is deliberately
/// excluded from this model.
public struct ConversationTurn: Sendable, Equatable {
    public var user: String
    public var assistant: String

    public init(user: String, assistant: String = "") {
        self.user = user
        self.assistant = assistant
    }
}

/// Strongly typed reason a task paused or finished. Every terminal path in the
/// outer task loop must provide one so the diagnostics UI and the caption badge
/// can explain exactly why execution stopped.
public enum StopReason: String, Codable, Sendable, CaseIterable {
    case modelFinish
    case userStopButton
    case userStopWord
    case emergencyStop
    case physicalMouseTakeover
    case voiceInterruption
    case userSteering
    case stepLimit
    case timeLimit
    case consecutiveFailures
    case apiError
    case visionError
    case permissionDenied
    case privacyBlocked
    case noFocusedWindow
    case localFastPath
    case liveSessionIdle
    case liveSessionError
    case appStopped
    case unknown

    public var title: String {
        switch self {
        case .modelFinish: return "任务完成（模型 finish）"
        case .userStopButton: return "已由停止按钮终止"
        case .userStopWord: return "已按语音停止词终止"
        case .emergencyStop: return "双击 Esc 急停"
        case .physicalMouseTakeover: return "物理鼠标接管"
        case .voiceInterruption: return "语音打断当前任务"
        case .userSteering: return "语音改向"
        case .stepLimit: return "达到步数上限"
        case .timeLimit: return "达到运行时间上限"
        case .consecutiveFailures: return "连续失败达到上限"
        case .apiError: return "模型接口错误"
        case .visionError: return "视觉/感知接口错误"
        case .permissionDenied: return "系统权限不足"
        case .privacyBlocked: return "隐私屏蔽"
        case .noFocusedWindow: return "没有活跃窗口"
        case .localFastPath: return "本地快速通道完成"
        case .liveSessionIdle: return "实时语音会话空闲暂停"
        case .liveSessionError: return "实时语音会话错误"
        case .appStopped: return "应用已停止"
        case .unknown: return "未知原因"
        }
    }
}

/// Snapshot of why a task ended, shown in the caption bubble and diagnostics.
public struct StopSummary: Sendable, Equatable {
    public var reason: StopReason
    public var message: String
    public var steps: Int
    public var lastStepDurationMs: Double?
    public var consecutiveNoChange: Int
    public var consecutiveFailures: Int

    public init(
        reason: StopReason,
        message: String? = nil,
        steps: Int = 0,
        lastStepDurationMs: Double? = nil,
        consecutiveNoChange: Int = 0,
        consecutiveFailures: Int = 0
    ) {
        self.reason = reason
        self.message = message ?? reason.title
        self.steps = steps
        self.lastStepDurationMs = lastStepDurationMs
        self.consecutiveNoChange = consecutiveNoChange
        self.consecutiveFailures = consecutiveFailures
    }

    public var badge: String {
        "任务结束 · \(reason.title)"
    }

    public var statisticsLine: String {
        let stepText = "\(steps) 步"
        let timeText = lastStepDurationMs.map { "单步 \(Int($0.rounded())) ms" } ?? "单步 —"
        return "\(stepText) · \(timeText) · 连续无变化 \(consecutiveNoChange)"
    }
}

/// Dynamic task context appended to the prompt tail (never to the locked
/// system prefix, so Prompt Caching stays effective).
public struct TaskPromptContext: Sendable, Equatable {
    public var goal: String
    public var mode: TaskExecutionMode
    public var step: Int
    public var stopCondition: String?
    public var steering: String?
    public var milestones: [String]
    public var lastVerification: String?
    public var consecutiveNoChange: Int
    public var consecutiveFailures: Int
    public var strategyHint: String?
    /// One-shot override used when the task is stuck; nil means use the user's
    /// setting (fast by default).
    public var reasoningModeOverride: ReasoningMode?

    public init(
        goal: String,
        mode: TaskExecutionMode = .single,
        step: Int = 1,
        stopCondition: String? = nil,
        steering: String? = nil,
        milestones: [String] = [],
        lastVerification: String? = nil,
        consecutiveNoChange: Int = 0,
        consecutiveFailures: Int = 0,
        strategyHint: String? = nil,
        reasoningModeOverride: ReasoningMode? = nil
    ) {
        self.goal = goal
        self.mode = mode
        self.step = step
        self.stopCondition = stopCondition
        self.steering = steering
        self.milestones = milestones
        self.lastVerification = lastVerification
        self.consecutiveNoChange = consecutiveNoChange
        self.consecutiveFailures = consecutiveFailures
        self.strategyHint = strategyHint
        self.reasoningModeOverride = reasoningModeOverride
    }
}
