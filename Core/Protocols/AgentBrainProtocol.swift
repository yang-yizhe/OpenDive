import Foundation

/// Streaming cloud/local brain adapter.
public protocol AgentBrainProtocol: Sendable {
    func streamActions(
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord]
    ) -> AsyncThrowingStream<AgentAction, Error>
}

/// Optional extension implemented by real brains so timing and token usage can
/// update the same telemetry record the orchestrator opened.
public protocol TelemetryAwareAgentBrain: AgentBrainProtocol {
    func streamActions(
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord],
        telemetryRecordID: UUID?
    ) -> AsyncThrowingStream<AgentAction, Error>
}

/// Implemented by brains that can accept persistent task context and
/// user-visible conversation memory. The system prompt stays a fixed prefix;
/// only the user message tail grows with these dynamic sections.
public protocol TaskAwareAgentBrain: TelemetryAwareAgentBrain {
    func streamActions(
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord],
        telemetryRecordID: UUID?,
        taskContext: TaskPromptContext?,
        conversation: [ConversationTurn]
    ) -> AsyncThrowingStream<AgentAction, Error>
}
