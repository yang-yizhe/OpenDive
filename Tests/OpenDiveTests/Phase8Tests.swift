import Darwin
import Foundation
@testable import OpenDiveKit

// MARK: - Test doubles for live engines

final class FakeLiveTransport: LiveSessionTransportProtocol, @unchecked Sendable {
    struct ToolResponse: Sendable {
        let callID: String?
        let name: String
        let response: JSONValue
    }

    let events: AsyncStream<LiveSessionEvent>
    private let continuation: AsyncStream<LiveSessionEvent>.Continuation
    private let lock = NSLock()
    private var _connectCount = 0
    private var _disconnectCount = 0
    private var _audioChunks: [Data] = []
    private var _videoFrames: [Data] = []
    private var _texts: [(String, Bool)] = []
    private var _toolResponses: [ToolResponse] = []
    let supportsVideoFrames: Bool

    init(supportsVideoFrames: Bool = true) {
        let pair = AsyncStream<LiveSessionEvent>.makeStream()
        self.events = pair.stream
        self.continuation = pair.continuation
        self.supportsVideoFrames = supportsVideoFrames
    }

    func connect() async throws { lock.withLock { _connectCount += 1 } }
    func disconnect() async { lock.withLock { _disconnectCount += 1 } }

    func sendAudio(_ pcm16k: Data) async throws {
        lock.withLock { _audioChunks.append(pcm16k) }
    }

    func sendVideoFrame(_ jpeg: Data) async throws {
        lock.withLock { _videoFrames.append(jpeg) }
    }

    func sendText(_ text: String, respond: Bool) async throws {
        lock.withLock { _texts.append((text, respond)) }
    }

    func sendToolResponse(callID: String?, name: String, response: JSONValue) async throws {
        lock.withLock {
            _toolResponses.append(ToolResponse(callID: callID, name: name, response: response))
        }
    }

    func emit(_ event: LiveSessionEvent) { continuation.yield(event) }

    var connectCount: Int { lock.withLock { _connectCount } }
    var disconnectCount: Int { lock.withLock { _disconnectCount } }
    var audioChunks: [Data] { lock.withLock { _audioChunks } }
    var videoFrames: [Data] { lock.withLock { _videoFrames } }
    var texts: [(String, Bool)] { lock.withLock { _texts } }
    var toolResponses: [ToolResponse] { lock.withLock { _toolResponses } }
}

final class FakeLiveAudio: LiveAudioPipelineProtocol, @unchecked Sendable {
    let inputPCM: AsyncStream<Data>
    private let inputContinuation: AsyncStream<Data>.Continuation
    private let lock = NSLock()
    private var _startCount = 0
    private var _stopCount = 0
    private var _enqueued: [Data] = []
    private var _flushCount = 0
    private var _pending = 0
    private var _lastOutputRate = 0.0

    init() {
        let pair = AsyncStream<Data>.makeStream()
        self.inputPCM = pair.stream
        self.inputContinuation = pair.continuation
    }

    func start(outputSampleRate: Double) async throws {
        lock.withLock {
            _startCount += 1
            _lastOutputRate = outputSampleRate
        }
    }

    func stop() async { lock.withLock { _stopCount += 1; _pending = 0 } }

    func enqueuePCM16(_ data: Data, sampleRate: Double) async {
        lock.withLock {
            _enqueued.append(data)
            _pending += 1
        }
    }

    func flushPlayback() async { lock.withLock { _flushCount += 1; _pending = 0 } }

    func pendingPlaybackChunkCount() async -> Int { lock.withLock { _pending } }

    func pushInput(_ data: Data) { inputContinuation.yield(data) }

    var startCount: Int { lock.withLock { _startCount } }
    var stopCount: Int { lock.withLock { _stopCount } }
    var enqueuedCount: Int { lock.withLock { _enqueued.count } }
    var flushCount: Int { lock.withLock { _flushCount } }
    var pending: Int { lock.withLock { _pending } }
    var lastOutputRate: Double { lock.withLock { _lastOutputRate } }
}

final class FakeActionExecutor: ActionExecutorProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var _actions: [AgentAction] = []
    private var _cancelled = 0
    private var _released = 0

    func execute(_ action: AgentAction, context: ExecutionContext) async throws -> ActionExecutionOutcome {
        lock.withLock { _actions.append(action) }
        return .executed("ok")
    }

    func releaseAllModifiers() async { lock.withLock { _released += 1 } }
    func cancelAll() async { lock.withLock { _cancelled += 1 } }

    var actions: [AgentAction] { lock.withLock { _actions } }
    var cancelCount: Int { lock.withLock { _cancelled } }
    var releaseCount: Int { lock.withLock { _released } }
}

@MainActor
private func waitForLive(
    _ description: String,
    timeout: TimeInterval = 2.5,
    _ condition: @escaping @MainActor () -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(15))
    }
    try TestReporter.expect(condition(), "超时等待：\(description)")
}

private func makeLivePerceptionPayload() -> PerceptionPayload {
    PerceptionPayload(
        status: .ok,
        appName: "Safari",
        bundleID: "com.apple.Safari",
        windowTitle: "OpenDive Test",
        viewportSize: CGSize(width: 1_200, height: 800),
        windowFrame: CGRect(x: 0, y: 0, width: 1_200, height: 800),
        diffText: "[+] button #7",
        nodeMap: [:],
        nodeCount: 0,
        screenshotJPEG: Data([0xFF, 0xD8, 0xFF, 0xD9]),
        screenshotReason: "test",
        visualFingerprint: "fp-live-test"
    )
}

@MainActor
private func jsonObject(_ data: Data) throws -> [String: Any] {
    let raw = try JSONSerialization.jsonObject(with: data)
    return try TestReporter.require(raw as? [String: Any], "expected JSON object")
}

@MainActor
func runPhase8Tests(reporter: TestReporter) async {
    // MARK: Gemini protocol

    await reporter.test("Gemini Live：setup / realtimeInput / clientContent / toolResponse 编解码") {
        let tools = LiveToolCatalog.desktopTools()
        let config = GeminiLiveConfiguration(
            apiKey: "secret-test-key",
            modelID: "gemini-4-live",
            baseURL: "",
            thinkingLevel: .minimal,
            systemInstruction: "你是 OpenDive",
            tools: tools,
            idleDisconnectMinutes: 3
        )
        let setupData = try GeminiLiveProtocol.setupMessage(configuration: config)
        let root = try jsonObject(setupData)
        // `setup` must be the first WebSocket message, never the HTTP upgrade body.
        let wsRequest = try GeminiLiveProtocol.websocketRequest(configuration: config)
        try TestReporter.expect(wsRequest.httpBody == nil)
        try TestReporter.expect(GeminiLiveProtocol.friendlyErrorMessage("Your prepayment credits are depleted. x").contains("预付费额度已用完"))
        let setup = try TestReporter.require(root["setup"] as? [String: Any])
        try TestReporter.expectEqual(setup["model"] as? String, "models/gemini-4-live")
        let generation = try TestReporter.require(setup["generationConfig"] as? [String: Any])
        let modalities = try TestReporter.require(generation["responseModalities"] as? [String])
        try TestReporter.expectEqual(modalities, ["AUDIO"])
        let thinking = try TestReporter.require(generation["thinkingConfig"] as? [String: Any])
        try TestReporter.expectEqual(thinking["thinkingLevel"] as? String, "MINIMAL")
        try TestReporter.expect(setup["inputAudioTranscription"] != nil)
        try TestReporter.expect(setup["outputAudioTranscription"] != nil)
        let toolObjects = try TestReporter.require(setup["tools"] as? [[String: Any]])
        let declarations = try TestReporter.require(toolObjects.first?["functionDeclarations"] as? [[String: Any]])
        try TestReporter.expectEqual(declarations.count, 11)
        let names = Set(declarations.compactMap { $0["name"] as? String })
        for expected in ["open_app", "open_url", "spotlight_launch", "list_windows", "focus_app", "click_element", "click_point", "type_text", "press_key", "scroll", "get_screen_elements"] {
            try TestReporter.expect(names.contains(expected), "missing tool \(expected)")
        }

        let audio = try GeminiLiveProtocol.mediaChunkMessage(data: Data([1, 2, 3]), mimeType: "audio/pcm;rate=16000")
        let audioRoot = try jsonObject(audio)
        let realtime = try TestReporter.require(audioRoot["realtimeInput"] as? [String: Any])
        let chunks = try TestReporter.require(realtime["mediaChunks"] as? [[String: Any]])
        try TestReporter.expectEqual(chunks.first?["mimeType"] as? String, "audio/pcm;rate=16000")
        try TestReporter.expectEqual(chunks.first?["data"] as? String, Data([1, 2, 3]).base64EncodedString())

        let text = try GeminiLiveProtocol.clientContentMessage(text: "看一下屏幕")
        let textRoot = try jsonObject(text)
        let content = try TestReporter.require(textRoot["clientContent"] as? [String: Any])
        try TestReporter.expectEqual(content["turnComplete"] as? Bool, true)

        let response = try GeminiLiveProtocol.toolResponseMessage(
            callID: "call-1",
            name: "click_element",
            response: .object(["ok": .bool(true), "summary": .string("clicked")])
        )
        let responseRoot = try jsonObject(response)
        let toolResponse = try TestReporter.require(responseRoot["toolResponse"] as? [String: Any])
        let functionResponses = try TestReporter.require(toolResponse["functionResponses"] as? [[String: Any]])
        try TestReporter.expectEqual(functionResponses.first?["id"] as? String, "call-1")
        try TestReporter.expectEqual(functionResponses.first?["name"] as? String, "click_element")
        let body = try TestReporter.require(functionResponses.first?["response"] as? [String: Any])
        try TestReporter.expectEqual(body["ok"] as? Bool, true)

        let url = try GeminiLiveProtocol.endpoint(baseURL: "", apiKey: "secret-test-key")
        try TestReporter.expect(url.absoluteString.contains("key=secret-test-key"))
        try TestReporter.expect(url.absoluteString.contains("BidiGenerateContent"))
        try TestReporter.expect(!(url.absoluteString).contains("secret-test-key&"))
        let custom = try GeminiLiveProtocol.endpoint(baseURL: "wss://proxy.example.com/custom", apiKey: "k")
        try TestReporter.expect(custom.absoluteString.hasPrefix("wss://proxy.example.com/custom?"))
        let proxied = try GeminiLiveProtocol.endpoint(baseURL: "wss://proxy.example.com", apiKey: "k")
        try TestReporter.expect(proxied.absoluteString.contains("/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"))
        var invalidRejected = false
        do { _ = try GeminiLiveProtocol.endpoint(baseURL: "https://[bad", apiKey: "k") } catch { invalidRejected = true }
        try TestReporter.expect(invalidRejected)
    }

    await reporter.test("Gemini Live：下行 setupComplete/音频/转写/工具/打断/断线与 goAway 解析") {
        let ready = GeminiLiveProtocol.parseServerMessage("{\"setupComplete\":{}}")
        try TestReporter.expect(ready.contains { if case .ready(inputSampleRate: 16000, outputSampleRate: 24000) = $0 { return true }; return false })

        let content = "{\"serverContent\":{\"modelTurn\":{\"parts\":[{\"inlineData\":{\"mimeType\":\"audio/pcm;rate=24000\",\"data\":\"AQID\"}},{\"text\":\"已打开\"}]},\"inputTranscription\":{\"text\":\"打开设置\"},\"outputTranscription\":{\"text\":\"好的\"},\"turnComplete\":true,\"interrupted\":true}}"
        let events = GeminiLiveProtocol.parseServerMessage(content)
        try TestReporter.expect(events.contains { if case .outputAudio(let data) = $0 { return data == Data([1, 2, 3]) }; return false }, "audio missing")
        try TestReporter.expect(events.contains { if case .assistantTextDelta(let text) = $0 { return text == "已打开" }; return false }, "model text missing")
        try TestReporter.expect(events.contains { if case .userTextDelta(let text) = $0 { return text == "打开设置" }; return false }, "user transcript missing")
        try TestReporter.expect(events.contains { if case .interrupted = $0 { return true }; return false }, "interrupted missing")
        try TestReporter.expect(events.contains { if case .turnComplete = $0 { return true }; return false }, "turnComplete missing")

        let transcriptionOnly = "{\"serverContent\":{\"outputTranscription\":{\"text\":\"备用转写\"}}}"
        let transEvents = GeminiLiveProtocol.parseServerMessage(transcriptionOnly)
        try TestReporter.expect(transEvents.contains { if case .assistantTextDelta(let text) = $0 { return text == "备用转写" }; return false }, "outputTranscription fallback missing")

        let tool = "{\"toolCall\":{\"functionCalls\":[{\"id\":\"call-9\",\"name\":\"click_element\",\"args\":{\"id\":7}}]}}"
        let toolEvents = GeminiLiveProtocol.parseServerMessage(tool)
        let parsedCall = toolEvents.compactMap { event -> (String, String, JSONValue)? in
            if case .toolCall(let id, let name, let args) = event { return (id, name, args) }
            return nil
        }.first
        let call = try TestReporter.require(parsedCall)
        try TestReporter.expectEqual(call.0, "call-9")
        try TestReporter.expectEqual(call.1, "click_element")
        try TestReporter.expectEqual(call.2["id"]?.intValue, 7)

        let cancel = GeminiLiveProtocol.parseServerMessage("{\"toolCallCancellation\":{\"ids\":[\"call-1\",\"call-2\"]}}")
        try TestReporter.expect(cancel.contains { if case .toolCallCancellation(let ids) = $0 { return ids == ["call-1", "call-2"] }; return false })

        let resume = GeminiLiveProtocol.parseServerMessage("{\"sessionResumptionUpdate\":{\"newHandle\":\"handle-1\"}}")
        try TestReporter.expect(resume.contains { if case .sessionResumption(let handle) = $0 { return handle == "handle-1" }; return false })
        let goAway = GeminiLiveProtocol.parseServerMessage("{\"goAway\":{}}")
        try TestReporter.expect(goAway.contains { if case .goAway = $0 { return true }; return false })
        let failure = GeminiLiveProtocol.parseServerMessage("{\"error\":{\"message\":\"quota\"}}")
        try TestReporter.expect(failure.contains { if case .failure(let message) = $0 { return message == "quota" }; return false })
    }

    await reporter.test("Gemini Live 控制器：工具执行闭环、toolCallCancellation、interrupted 清空播放") {
        let transport = FakeLiveTransport()
        let audio = FakeLiveAudio()
        let executor = FakeActionExecutor()
        let perception = MockPerceptionEngine(payloads: [makeLivePerceptionPayload()])
        let overlay = RecordingOverlayManager()
        let controller = LiveVoiceSessionController(
            transport: transport,
            audio: audio,
            executor: executor,
            perception: perception,
            overlay: overlay,
            safetyGuard: LocalSafetyGuard()
        )
        await controller.start()
        transport.emit(.ready(inputSampleRate: 16000, outputSampleRate: 24000))
        try await waitForLive("audio pipeline start") { audio.startCount == 1 }
        try TestReporter.expectEqual(audio.lastOutputRate, 24000)

        transport.emit(.outputAudio(Data([0, 1, 0, 2])))
        try await waitForLive("audio enqueue") { audio.enqueuedCount == 1 }

        transport.emit(.toolCall(id: "call-1", name: "click_element", arguments: .object(["id": .number(7)])))
        try await waitForLive("tool response") { transport.toolResponses.count == 1 }
        try TestReporter.expect(executor.actions.contains { if case .click(let id, _, _) = $0 { return id == 7 }; return false }, "click_element was not dispatched")
        let firstResponse = try TestReporter.require(transport.toolResponses.first)
        try TestReporter.expectEqual(firstResponse.callID, "call-1")
        try TestReporter.expectEqual(firstResponse.response["ok"]?.boolValue, true)

        transport.emit(.toolCall(id: "call-2", name: "click_element", arguments: .object(["id": .number(8)])))
        try await waitForLive("second tool response") { transport.toolResponses.count == 2 }
        let cancelsBefore = executor.cancelCount
        transport.emit(.toolCallCancellation(["call-2"]))
        try await waitForLive("tool cancellation") { executor.cancelCount > cancelsBefore }
        try TestReporter.expect(executor.releaseCount > 0)

        let flushesBefore = audio.flushCount
        transport.emit(.outputAudio(Data([0, 3, 0, 4])))
        transport.emit(.interrupted)
        try await waitForLive("interrupted flush") { audio.flushCount > flushesBefore }
        try TestReporter.expectEqual(audio.pending, 0)

        let disconnectsBefore = transport.disconnectCount
        await controller.stop()
        try TestReporter.expect(transport.disconnectCount > disconnectsBefore)
        try TestReporter.expect(audio.stopCount > 0)
        try TestReporter.expect(overlay.stoppedCount > 0)
        try TestReporter.expect(executor.cancelCount > 0)
    }


    await reporter.test("实时设置：DeepSeek/Gemini 默认值、唤醒快捷键与 Keychain 账号") {
        let suite = "OpenDiveSelfTest.liveSettings.\(UUID().uuidString)"
        let defaults = try TestReporter.require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = SettingsStore(defaults: defaults)
        try TestReporter.expectEqual(store.brainProvider, .deepseek)
        try TestReporter.expectEqual(store.geminiModelID, "gemini-4-live")
        try TestReporter.expectEqual(store.geminiThinkingLevel, .minimal)
        try TestReporter.expectEqual(store.geminiIdleDisconnectMinutes, 3)
        try TestReporter.expectEqual(store.wakeShortcut, "option+cmd+space")
        try TestReporter.expectEqual(store.effectiveGeminiModelID, "gemini-4-live")
        try TestReporter.expectEqual(SettingsStore.geminiKeychainAccount, "geminiLive")

        store.brainProvider = .geminiLive
        store.geminiCustomModelID = "gemini-custom-live"
        store.geminiIdleDisconnectMinutes = 7
        store.wakeShortcut = "ctrl+option+w"
        try TestReporter.expectEqual(store.effectiveGeminiModelID, "gemini-custom-live")
        let reloaded = SettingsStore(defaults: defaults)
        try TestReporter.expectEqual(reloaded.brainProvider, .geminiLive)
        try TestReporter.expectEqual(reloaded.geminiCustomModelID, "gemini-custom-live")
        try TestReporter.expectEqual(reloaded.geminiIdleDisconnectMinutes, 7)
        try TestReporter.expectEqual(reloaded.wakeShortcut, "ctrl+option+w")
        defaults.removePersistentDomain(forName: suite)
    }

    await reporter.test("PCM 播放队列在 barge-in 时立即清空") {
        var queue = PCMPlaybackQueue()
        queue.enqueue(Data([1, 2, 3]))
        queue.enqueue(Data([4, 5]))
        try TestReporter.expectEqual(queue.pendingChunkCount, 2)
        try TestReporter.expect(queue.pendingByteCount == 5)
        queue.flush()
        try TestReporter.expect(queue.isEmpty)
        try TestReporter.expectEqual(queue.pendingChunkCount, 0)
    }
}
