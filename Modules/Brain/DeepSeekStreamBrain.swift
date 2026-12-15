import Foundation

private final class ActiveTaskRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [UUID: Task<Void, Never>] = [:]

    func register(_ task: Task<Void, Never>, id: UUID) {
        lock.lock()
        tasks[id] = task
        lock.unlock()
    }

    func remove(_ id: UUID) {
        lock.lock()
        tasks.removeValue(forKey: id)
        lock.unlock()
    }

    func cancelAll() {
        lock.lock()
        let snapshot = Array(tasks.values)
        tasks.removeAll()
        lock.unlock()
        snapshot.forEach { $0.cancel() }
    }
}

/// OpenAI-compatible SSE client that decodes streamed NDJSON actions line by
/// line, updating telemetry with TTFT and token usage.
public final class DeepSeekStreamBrain: TaskAwareAgentBrain, Sendable {
    public let systemPrompt: String

    private let configurationProvider: @Sendable () async throws -> BrainConfiguration
    private let telemetry: TelemetryTracker?
    private let session: URLSession
    private let registry = ActiveTaskRegistry()

    public init(
        configurationProvider: @escaping @Sendable () async throws -> BrainConfiguration,
        telemetry: TelemetryTracker? = nil,
        session: URLSession = .shared,
        systemPrompt: String? = nil
    ) throws {
        self.systemPrompt = try systemPrompt ?? BrainPrompt.loadSystemPrompt()
        self.configurationProvider = configurationProvider
        self.telemetry = telemetry
        self.session = session
    }

    deinit {
        registry.cancelAll()
    }

    public func streamActions(
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord]
    ) -> AsyncThrowingStream<AgentAction, Error> {
        streamActions(
            intent: intent,
            perception: perception,
            history: history,
            telemetryRecordID: nil
        )
    }

    public func streamActions(
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord],
        telemetryRecordID: UUID?
    ) -> AsyncThrowingStream<AgentAction, Error> {
        streamActions(
            intent: intent,
            perception: perception,
            history: history,
            telemetryRecordID: telemetryRecordID,
            taskContext: nil,
            conversation: []
        )
    }

    public func streamActions(
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord],
        telemetryRecordID: UUID?,
        taskContext: TaskPromptContext?,
        conversation: [ConversationTurn]
    ) -> AsyncThrowingStream<AgentAction, Error> {
        let requestID = UUID()
        return AsyncThrowingStream { [weak self] continuation in
            let task = Task { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                defer { self.removeTask(requestID) }
                do {
                    try await self.produce(
                        intent: intent,
                        perception: perception,
                        history: history,
                        telemetryRecordID: telemetryRecordID,
                        taskContext: taskContext,
                        conversation: conversation,
                        continuation: continuation
                    )
                    continuation.finish()
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: CancellationError())
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            self?.registerTask(task, id: requestID)
            continuation.onTermination = { [weak self] _ in
                task.cancel()
                self?.removeTask(requestID)
            }
        }
    }

    /// Explicitly cancels every in-flight streaming request. Consumer Task
    /// cancellation works as well through AsyncThrowingStream termination.
    public func cancelAll() {
        registry.cancelAll()
    }

    private func registerTask(_ task: Task<Void, Never>, id: UUID) {
        registry.register(task, id: id)
    }

    private func removeTask(_ id: UUID) {
        registry.remove(id)
    }

    // MARK: - Streaming

    private struct StreamState {
        var contentBuffer = ""
        var usage: TokenUsage?
        var firstTokenSeen = false
    }

    private func produce(
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord],
        telemetryRecordID: UUID?,
        taskContext: TaskPromptContext?,
        conversation: [ConversationTurn],
        continuation: AsyncThrowingStream<AgentAction, Error>.Continuation
    ) async throws {
        let configuration = try await configurationProvider().validated()
        let request = try DeepSeekRequestBuilder.makeRequest(
            configuration: configuration,
            systemPrompt: systemPrompt,
            intent: intent,
            perception: perception,
            history: history,
            taskContext: taskContext,
            conversation: conversation,
            reasoningModeOverride: taskContext?.reasoningModeOverride
        )

        let clock = ContinuousClock()
        let started = clock.now
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BrainError.invalidResponse("响应不是 HTTP 响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = try await Self.readPrefix(bytes, limit: 32_768)
            throw BrainError.httpError(
                statusCode: http.statusCode,
                message: Self.apiErrorMessage(from: body) ?? Self.shortBody(body)
            )
        }

        let mime = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        var state = StreamState()

        if mime.contains("text/event-stream") {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard line.hasPrefix("data:") else { continue }
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" {
                    break
                }
                guard let data = payload.data(using: .utf8) else { continue }
                guard let chunk = try? JSONDecoder().decode(StreamChunk.self, from: data) else {
                    continue
                }
                if let message = chunk.error?.message, !message.isEmpty {
                    throw BrainError.serverError(message)
                }
                if let usage = chunk.usage?.tokenUsage {
                    state.usage = usage
                    await recordUsage(usage, for: telemetryRecordID)
                }
                guard let choice = chunk.choices?.first else { continue }
                let tokenText = choice.delta?.content ?? ""
                let reasoningText = choice.delta?.reasoningContent ?? choice.delta?.reasoning ?? ""
                if !state.firstTokenSeen,
                   !tokenText.isEmpty || !reasoningText.isEmpty || choice.finishReason != nil
                {
                    state.firstTokenSeen = true
                    if let telemetryRecordID {
                        let elapsed = Self.milliseconds(since: started, clock: clock)
                        await telemetry?.markTTFT(elapsed, for: telemetryRecordID)
                    }
                }
                if !tokenText.isEmpty {
                    state.contentBuffer += tokenText
                    drainCompleteLines(&state.contentBuffer, continuation: continuation)
                }
            }
        } else {
            let body = try await Self.readPrefix(bytes, limit: 2_097_152)
            if let data = body.data(using: .utf8),
               let chunk = try? JSONDecoder().decode(StreamChunk.self, from: data)
            {
                if let message = chunk.error?.message, !message.isEmpty {
                    throw BrainError.serverError(message)
                }
                if let usage = chunk.usage?.tokenUsage {
                    state.usage = usage
                    await recordUsage(usage, for: telemetryRecordID)
                }
                guard let choice = chunk.choices?.first else {
                    throw BrainError.invalidResponse(Self.shortBody(body))
                }
                let content = choice.message?.content ?? choice.delta?.content ?? ""
                if !state.firstTokenSeen, !content.isEmpty {
                    state.firstTokenSeen = true
                    if let telemetryRecordID {
                        let elapsed = Self.milliseconds(since: started, clock: clock)
                        await telemetry?.markTTFT(elapsed, for: telemetryRecordID)
                    }
                }
                state.contentBuffer = content
                drainCompleteLines(&state.contentBuffer, continuation: continuation)
            } else {
                throw BrainError.invalidResponse(Self.shortBody(body))
            }
        }

        if let usage = state.usage {
            await recordUsage(usage, for: telemetryRecordID)
        }
        // Flush a final NDJSON line that arrived without a trailing newline.
        let tail = state.contentBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            emit(line: tail, continuation: continuation)
        }
    }

    private func drainCompleteLines(
        _ buffer: inout String,
        continuation: AsyncThrowingStream<AgentAction, Error>.Continuation
    ) {
        while let newline = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<newline])
            buffer = String(buffer[buffer.index(after: newline)...])
            emit(line: line, continuation: continuation)
        }
    }

    private func emit(
        line: String,
        continuation: AsyncThrowingStream<AgentAction, Error>.Continuation
    ) {
        guard let parsed = ActionStreamParser.parse(line: line) else {
            return
        }
        if case .success(let action) = parsed {
            continuation.yield(action)
        }
        // Invalid or explanatory lines are ignored; a malformed line must not
        // tear down the rest of a streaming response.
    }

    private func recordUsage(_ usage: TokenUsage, for recordID: UUID?) async {
        guard let recordID, let telemetry else { return }
        await telemetry.recordUsage(usage, for: recordID)
    }

    private static func readPrefix(_ bytes: URLSession.AsyncBytes, limit: Int) async throws -> String {
        var data = Data()
        data.reserveCapacity(min(limit, 8192))
        for try await byte in bytes {
            data.append(byte)
            if data.count >= limit {
                break
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func apiErrorMessage(from body: String) -> String? {
        if let data = body.data(using: .utf8),
           let chunk = try? JSONDecoder().decode(StreamChunk.self, from: data),
           let message = chunk.error?.message
        {
            return message
        }
        if let data = body.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = object["error"] as? [String: Any],
           let message = error["message"] as? String
        {
            return message
        }
        if let data = body.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = object["error"] as? String
        {
            return message
        }
        return nil
    }

    private static func shortBody(_ body: String) -> String {
        let singleLine = body
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return "空响应" }
        return singleLine.count > 300 ? String(singleLine.prefix(300)) + "…" : singleLine
    }

    private static func milliseconds(since start: ContinuousClock.Instant, clock: ContinuousClock) -> Double {
        let duration = start.duration(to: clock.now)
        let seconds = Double(duration.components.seconds)
        let attoseconds = Double(duration.components.attoseconds) / 1_000_000_000_000_000_000
        return (seconds + attoseconds) * 1000
    }
}

/// SSE / non-stream OpenAI response subset.
private struct StreamChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable {
            let content: String?
            let reasoningContent: String?
            let reasoning: String?

            enum CodingKeys: String, CodingKey {
                case content
                case reasoningContent = "reasoning_content"
                case reasoning
            }
        }

        struct Message: Decodable {
            let content: String?
        }

        let delta: Delta?
        let message: Message?
        let finishReason: String?

        enum CodingKeys: String, CodingKey {
            case delta
            case message
            case finishReason = "finish_reason"
        }
    }

    struct APIError: Decodable {
        let message: String?
    }

    struct PromptDetails: Decodable {
        let cachedTokens: Int?

        enum CodingKeys: String, CodingKey {
            case cachedTokens = "cached_tokens"
        }
    }

    struct Usage: Decodable {
        let promptTokens: Int?
        let completionTokens: Int?
        let promptCacheHitTokens: Int?
        let promptCacheMissTokens: Int?
        let promptTokensDetails: PromptDetails?

        enum CodingKeys: String, CodingKey {
            case promptTokens = "prompt_tokens"
            case completionTokens = "completion_tokens"
            case promptCacheHitTokens = "prompt_cache_hit_tokens"
            case promptCacheMissTokens = "prompt_cache_miss_tokens"
            case promptTokensDetails = "prompt_tokens_details"
        }

        var tokenUsage: TokenUsage {
            let prompt = promptTokens
                ?? ((promptCacheHitTokens ?? 0) + (promptCacheMissTokens ?? 0))
            let cacheHit = promptCacheHitTokens ?? promptTokensDetails?.cachedTokens ?? 0
            return TokenUsage(
                promptTokens: prompt,
                cacheHitTokens: cacheHit,
                completionTokens: completionTokens ?? 0
            )
        }
    }

    let choices: [Choice]?
    let usage: Usage?
    let error: APIError?
}
