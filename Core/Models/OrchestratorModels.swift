import Foundation

public enum OrchestratorState: String, Codable, Sendable, CaseIterable {
    case idle
    case listening
    case speculating
    case executing
    case waitingConfirm = "waiting_confirm"
    case paused

    public var title: String {
        switch self {
        case .idle: return "空闲"
        case .listening: return "监听中"
        case .speculating: return "抢跑推理"
        case .executing: return "执行中"
        case .waitingConfirm: return "等待确认"
        case .paused: return "已暂停"
        }
    }
}

public enum ConfirmationSource: String, Codable, Sendable {
    case model
    case safetyGuard
}

public struct ConfirmationRequest: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let message: String
    public let source: ConfirmationSource
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        message: String,
        source: ConfirmationSource,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.message = message
        self.source = source
        self.createdAt = createdAt
    }
}

/// Snapshot rendered by the HUD, capsule and diagnostics views.
public struct HUDState: Sendable, Equatable {
    public var state: OrchestratorState
    public var mode: ExecutionMode
    public var partialTranscript: String
    public var finalTranscript: String
    public var statusMessage: String
    public var lastError: String?
    public var isSpeaking: Bool
    public var isListening: Bool
    public var pendingConfirmation: ConfirmationRequest?
    public var actionsThisTurn: Int
    public var lastActionDescription: String?
    public var lastInteractionTTFTMs: Double?
    public var stopSummary: StopSummary?
    public var taskMode: TaskExecutionMode?
    public var taskGoal: String?
    public var taskStep: Int
    public var lastStepDurationMs: Double?
    public var consecutiveNoChange: Int

    public init(
        state: OrchestratorState = .idle,
        mode: ExecutionMode = .drive,
        partialTranscript: String = "",
        finalTranscript: String = "",
        statusMessage: String = "等待开始",
        lastError: String? = nil,
        isSpeaking: Bool = false,
        isListening: Bool = false,
        pendingConfirmation: ConfirmationRequest? = nil,
        actionsThisTurn: Int = 0,
        lastActionDescription: String? = nil,
        lastInteractionTTFTMs: Double? = nil,
        stopSummary: StopSummary? = nil,
        taskMode: TaskExecutionMode? = nil,
        taskGoal: String? = nil,
        taskStep: Int = 0,
        lastStepDurationMs: Double? = nil,
        consecutiveNoChange: Int = 0
    ) {
        self.state = state
        self.mode = mode
        self.partialTranscript = partialTranscript
        self.finalTranscript = finalTranscript
        self.statusMessage = statusMessage
        self.lastError = lastError
        self.isSpeaking = isSpeaking
        self.isListening = isListening
        self.pendingConfirmation = pendingConfirmation
        self.actionsThisTurn = actionsThisTurn
        self.lastActionDescription = lastActionDescription
        self.lastInteractionTTFTMs = lastInteractionTTFTMs
        self.stopSummary = stopSummary
        self.taskMode = taskMode
        self.taskGoal = taskGoal
        self.taskStep = taskStep
        self.lastStepDurationMs = lastStepDurationMs
        self.consecutiveNoChange = consecutiveNoChange
    }
}

public struct AppLogEntry: Sendable, Equatable, Identifiable {
    public enum Level: String, Sendable {
        case info
        case warning
        case error
        case action
    }

    public let id: UUID
    public let timestamp: Date
    public let level: Level
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: Level = .info,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.message = message
    }
}
