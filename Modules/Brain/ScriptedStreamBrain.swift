import Foundation

/// Deterministic in-process brain used by self-tests, the offline demo mode and
/// end-to-end orchestration scenarios. It never touches the network.
public final class ScriptedStreamBrain: AgentBrainProtocol, Sendable {
    public typealias Responder = @Sendable (
        _ intent: String,
        _ perception: PerceptionPayload,
        _ history: [ActionRecord]
    ) -> [AgentAction]

    private let responder: Responder
    private let chunkDelayMilliseconds: Int

    public init(
        actions: [AgentAction],
        chunkDelayMilliseconds: Int = 15
    ) {
        self.responder = { _, _, _ in actions }
        self.chunkDelayMilliseconds = chunkDelayMilliseconds
    }

    public init(
        chunkDelayMilliseconds: Int = 15,
        responder: @escaping Responder
    ) {
        self.responder = responder
        self.chunkDelayMilliseconds = chunkDelayMilliseconds
    }

    public func streamActions(
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord]
    ) -> AsyncThrowingStream<AgentAction, Error> {
        let actions = responder(intent, perception, history)
        let delay = chunkDelayMilliseconds
        return AsyncThrowingStream { continuation in
            let task = Task {
                for action in actions {
                    if Task.isCancelled {
                        continuation.finish(throwing: CancellationError())
                        return
                    }
                    if delay > 0 {
                        try? await Task.sleep(for: .milliseconds(delay))
                    }
                    if Task.isCancelled {
                        continuation.finish(throwing: CancellationError())
                        return
                    }
                    continuation.yield(action)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
