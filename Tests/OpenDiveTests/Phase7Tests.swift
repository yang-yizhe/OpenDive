import AppKit
import CoreGraphics
import Foundation
@testable import OpenDiveKit

// MARK: - Test doubles

final class MockPerceptionEngine: PerceptionProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var payloads: [PerceptionPayload]
    private var index = 0
    private var capturedRequests: [PerceptionRequest] = []

    init(payloads: [PerceptionPayload]) {
        self.payloads = payloads.isEmpty ? [.blocked(.noFocusedWindow)] : payloads
    }

    func capture(_ request: PerceptionRequest) async throws -> PerceptionPayload {
        lock.withLock {
            capturedRequests.append(request)
            let payload = payloads[min(index, payloads.count - 1)]
            index += 1
            return payload
        }
    }

    func reset() async {}

    func captureScreenshot() async -> Data? { nil }

    var requests: [PerceptionRequest] {
        lock.withLock { capturedRequests }
    }
}

final class RecordingOverlayManager: OverlayManagerProtocol, @unchecked Sendable {
    struct Hint: Equatable {
        let frame: CGRect
        let label: String
        let persistent: Bool
    }

    private let lock = NSLock()
    private var _hints: [Hint] = []
    private var _ripples: [CGRect] = []
    private var _inkStrokes: [OverlayInkStroke] = []
    private var _isAnnotating = false
    private var _confirmations: [ConfirmationRequest] = []
    private var _hiddenConfirmations = 0
    private var _captions: [String] = []
    private var _stopSummaries: [StopSummary] = []
    private var _huds: [HUDState] = []
    private var _started = 0
    private var _stopped = 0
    private var _cleared = 0

    func start() async { lock.withLock { _started += 1 } }
    func stop() async { lock.withLock { _stopped += 1 } }

    func showHint(at frame: CGRect, label: String, persistent: Bool) async {
        lock.withLock { _hints.append(Hint(frame: frame, label: label, persistent: persistent)) }
    }

    func showRipple(at frame: CGRect) async {
        lock.withLock { _ripples.append(frame) }
    }

    func addInkStrokes(_ strokes: [OverlayInkStroke]) async {
        lock.withLock { _inkStrokes.append(contentsOf: strokes) }
    }

    func clearInk(userOnly: Bool) async {
        lock.withLock {
            if userOnly {
                _inkStrokes.removeAll { $0.isUserAuthored }
            } else {
                _inkStrokes.removeAll()
            }
        }
    }

    func setAnnotationMode(_ enabled: Bool) async {
        lock.withLock { _isAnnotating = enabled }
    }

    func isAnnotationModeEnabled() async -> Bool {
        lock.withLock { _isAnnotating }
    }

    func userInkSnapshot() async -> [OverlayInkStroke] {
        lock.withLock { _inkStrokes.filter(\.isUserAuthored) }
    }

    func clearTransient() async {
        lock.withLock { _cleared += 1 }
    }

    func showConfirmation(_ request: ConfirmationRequest) async {
        lock.withLock { _confirmations.append(request) }
    }

    func hideConfirmation() async {
        lock.withLock { _hiddenConfirmations += 1 }
    }

    func showAssistantCaption(_ text: String) async {
        lock.withLock { _captions.append(text) }
    }

    func showStopSummary(_ summary: StopSummary) async {
        lock.withLock { _stopSummaries.append(summary) }
    }

    func updateHUD(_ hud: HUDState) async {
        lock.withLock { _huds.append(hud) }
    }

    var hints: [Hint] { lock.withLock { _hints } }
    var ripples: [CGRect] { lock.withLock { _ripples } }
    var inkStrokes: [OverlayInkStroke] { lock.withLock { _inkStrokes } }
    var confirmations: [ConfirmationRequest] { lock.withLock { _confirmations } }
    var hiddenConfirmations: Int { lock.withLock { _hiddenConfirmations } }
    var captions: [String] { lock.withLock { _captions } }
    var stopSummaries: [StopSummary] { lock.withLock { _stopSummaries } }
    var lastHUD: HUDState? { lock.withLock { _huds.last } }
    var startedCount: Int { lock.withLock { _started } }
    var stoppedCount: Int { lock.withLock { _stopped } }
}

final class MockVoiceReflex: VoiceReflexProtocol, @unchecked Sendable {
    let events: AsyncStream<VoiceEvent>
    private let continuation: AsyncStream<VoiceEvent>.Continuation
    private let lock = NSLock()
    private var _speaks: [String] = []
    private var _armed: [Bool] = []
    private var _startCount = 0
    private var _stopCount = 0
    private var _stopSpeakingCount = 0
    private var _pauseCount = 0
    private var _resumeCount = 0
    private var _isSpeaking = false
    private var _duckingStates: [Bool] = []
    let startError: VoiceReflexError?

    init(startError: VoiceReflexError? = nil) {
        let pair = AsyncStream<VoiceEvent>.makeStream()
        self.events = pair.stream
        self.continuation = pair.continuation
        self.startError = startError
    }

    func start() async throws {
        if let startError { throw startError }
        lock.withLock { _startCount += 1 }
    }

    func stop() async {
        lock.withLock { _stopCount += 1 }
    }

    func setBargeInArmed(_ armed: Bool) async {
        lock.withLock { _armed.append(armed) }
    }

    func speak(_ text: String) async throws {
        lock.withLock { _speaks.append(text) }
    }

    func stopSpeaking() async {
        lock.withLock { _stopSpeakingCount += 1 }
    }

    func isSpeaking() async -> Bool {
        lock.withLock { _isSpeaking }
    }

    func setPlaybackDucking(_ ducked: Bool) async {
        lock.withLock { _duckingStates.append(ducked) }
    }

    func pauseCapture() async {
        lock.withLock { _pauseCount += 1 }
    }

    func resumeCapture() async throws {
        lock.withLock { _resumeCount += 1 }
    }

    func setSpeaking(_ speaking: Bool) {
        lock.withLock { _isSpeaking = speaking }
    }

    func emit(_ event: VoiceEvent) {
        continuation.yield(event)
    }

    var speaks: [String] { lock.withLock { _speaks } }
    var armed: [Bool] { lock.withLock { _armed } }
    var stopSpeakingCount: Int { lock.withLock { _stopSpeakingCount } }
    var startCount: Int { lock.withLock { _startCount } }
    var stopCount: Int { lock.withLock { _stopCount } }
    var pauseCount: Int { lock.withLock { _pauseCount } }
    var resumeCount: Int { lock.withLock { _resumeCount } }
    var duckingStates: [Bool] { lock.withLock { _duckingStates } }
}

final class MockEmergencyMonitor: EmergencyMonitorProtocol, @unchecked Sendable {
    private let stream: AsyncStream<EmergencySignal>
    private let continuation: AsyncStream<EmergencySignal>.Continuation
    private let lock = NSLock()
    private var _modes: [ExecutionMode] = []
    private var _started = 0
    private var _stopped = 0

    init() {
        let pair = AsyncStream<EmergencySignal>.makeStream()
        self.stream = pair.stream
        self.continuation = pair.continuation
    }

    func events() -> AsyncStream<EmergencySignal> { stream }

    func start() async throws {
        lock.withLock { _started += 1 }
    }

    func stop() async {
        lock.withLock { _stopped += 1 }
    }

    func setMode(_ mode: ExecutionMode) async {
        lock.withLock { _modes.append(mode) }
    }

    func emit(_ signal: EmergencySignal) {
        continuation.yield(signal)
    }

    var modes: [ExecutionMode] { lock.withLock { _modes } }
    var startedCount: Int { lock.withLock { _started } }
}

final class IntentRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _intents: [String] = []
    private var _callCount = 0

    func record(_ intent: String) -> Int {
        lock.withLock {
            _intents.append(intent)
            _callCount += 1
            return _callCount
        }
    }

    var intents: [String] { lock.withLock { _intents } }
    var callCount: Int { lock.withLock { _callCount } }
}

// MARK: - Helpers

private func elementNode(
    id: Int,
    role: String = "Button",
    title: String,
    frame: CGRect
) -> AXElementSnapshot {
    AXElementSnapshot(
        id: id,
        role: role,
        title: title,
        frame: frame,
        element: nil
    )
}

private func perceptionPayload(
    bundleID: String = "com.apple.finder",
    appName: String = "Finder",
    windowTitle: String = "Test",
    nodes: [AXElementSnapshot] = [],
    windowFrame: CGRect = CGRect(x: 0, y: 0, width: 1440, height: 900)
) -> PerceptionPayload {
    let map = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
    let text = nodes.isEmpty
        ? "[Perception: empty]"
        : nodes.map { $0.promptLine(prefix: "ADDED") }.joined(separator: "\n")
    return PerceptionPayload(
        status: .ok,
        appName: appName,
        bundleID: bundleID,
        windowTitle: windowTitle,
        viewportSize: windowFrame.size,
        windowFrame: windowFrame,
        diffText: text,
        nodeMap: map,
        nodeCount: map.count,
        capturedAt: Date(),
        isFullSnapshot: true
    )
}

@MainActor
private func waitUntil(
    _ label: String,
    timeout: TimeInterval = 5,
    file: String = #filePath,
    line: UInt = #line,
    _ predicate: @escaping @MainActor () async -> Bool
) async throws {
    let deadline = ContinuousClock.now + .seconds(timeout)
    while ContinuousClock.now < deadline {
        if await predicate() { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
    throw TestFailure(message: "等待超时：\(label)", file: file, line: line)
}

@MainActor
private func makeOrchestrator(
    mode: ExecutionMode = .drive,
    perception: any PerceptionProtocol,
    brain: any AgentBrainProtocol,
    voice: any VoiceReflexProtocol,
    executor: any ActionExecutorProtocol,
    overlay: any OverlayManagerProtocol,
    emergency: (any EmergencyMonitorProtocol)? = nil,
    telemetry: TelemetryTracker,
    voiceIdleSleepSeconds: TimeInterval = 300
) -> OrchestratorActor {
    OrchestratorActor(
        mode: mode,
        perception: perception,
        brain: brain,
        voice: voice,
        executor: executor,
        overlay: overlay,
        safetyGuard: LocalSafetyGuard(),
        emergencyMonitor: emergency,
        telemetry: telemetry,
        brainMetadataProvider: {
            BrainMetadata(provider: "TestProvider", model: "test-model")
        },
        voiceIdleSleepSeconds: voiceIdleSleepSeconds
    )
}

// MARK: - Tests

@MainActor
func runPhase7Tests(reporter: TestReporter) async {
    await reporter.test("抢跑阈值、语义变化与语音确认词匹配策略") {
        try TestReporter.expect(SpeculationPolicy.isActionable("把 Chrome 里这个标签页关掉"))
        try TestReporter.expect(SpeculationPolicy.isActionable("open the settings"))
        try TestReporter.expect(!SpeculationPolicy.isActionable("呃"))
        try TestReporter.expect(!SpeculationPolicy.isActionable("嗯嗯"))
        try TestReporter.expect(SpeculationPolicy.isSignificantChange(
            from: "打开 Chrome 搜索 DeepSeek",
            to: "算了打开 Safari"
        ))
        try TestReporter.expect(SpeculationPolicy.isSignificantChange(
            from: "打开 Chrome 搜索",
            to: "打开 Chrome 搜索 DeepSeek"
        ))
        try TestReporter.expectEqual(VoiceConfirmationMatcher.evaluate("确认"), .confirm)
        try TestReporter.expectEqual(VoiceConfirmationMatcher.evaluate("取消"), .cancel)
        try TestReporter.expectEqual(VoiceConfirmationMatcher.evaluate("不要取消"), .confirm)
        try TestReporter.expectEqual(VoiceConfirmationMatcher.evaluate("不确认"), .cancel)
        try TestReporter.expectEqual(VoiceConfirmationMatcher.evaluate("今天天气怎么样"), .unknown)
        // Expanded conversational stop words & negation/compound-command guards
        try TestReporter.expect(VoiceStopWordMatcher.matches("别点了"))
        try TestReporter.expect(VoiceStopWordMatcher.matches("先停一下"))
        try TestReporter.expect(VoiceStopWordMatcher.matches("算了别点了"))
        try TestReporter.expect(VoiceStopWordMatcher.matches("stop clicking"))
        try TestReporter.expect(!VoiceStopWordMatcher.matches("不要停"))
        try TestReporter.expect(!VoiceStopWordMatcher.matches("玩 2048 不要停"))
        try TestReporter.expect(!VoiceStopWordMatcher.matches("停一下，别点那个，点右边那个"))
    }

    await reporter.test("任务复杂度：单步不升级，跨应用/多步进入持续循环并按需思考") {
        try TestReporter.expect(!TaskComplexityPolicy.requiresMultiStep("打开 Edge"))
        try TestReporter.expect(!TaskComplexityPolicy.requiresMultiStep("切换下一页"))
        try TestReporter.expect(!TaskComplexityPolicy.requiresMultiStep("关闭这个弹窗"))
        try TestReporter.expect(TaskComplexityPolicy.requiresMultiStep("把浏览器里这个表格整理到备忘录里"))
        try TestReporter.expect(TaskComplexityPolicy.requiresMultiStep("打开浏览器然后点击登录"))
        try TestReporter.expect(TaskComplexityPolicy.requiresMultiStep("从桌面把文件移动到备忘录"))
        try TestReporter.expect(TaskComplexityPolicy.requiresMultiStep("滚动到底部"))
        try TestReporter.expect(TaskComplexityPolicy.requiresMultiStep("新建标签页并搜索"))
        try TestReporter.expectEqual(TaskIntentPolicy.mode(for: "打开 Edge"), .single)
        try TestReporter.expectEqual(TaskIntentPolicy.mode(for: "把浏览器里这个表格整理到备忘录里"), .continuous)
        try TestReporter.expectEqual(TaskIntentPolicy.mode(for: "一直玩 2048 到我说停"), .continuous)
    }

    await reporter.test("无可用窗口：仅在字幕提示，不把内部状态当作用户消息发给模型") {
        let perception = MockPerceptionEngine(payloads: [.blocked(.noFocusedWindow)])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 5) { intent, _, _ in
            _ = recorder.record(intent)
            return []
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: ActionExecutor(
                poster: RecordingInputPoster(),
                clipboard: InMemoryClipboardAccess(text: "")
            ),
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("打开当前窗口里的设置"))
        try await waitUntil("无窗口字幕提示") {
            overlay.stopSummaries.last?.reason == .noFocusedWindow
        }
        try TestReporter.expectEqual(recorder.callCount, 0, "无窗口时不应请求云端模型")
        try TestReporter.expect(
            overlay.captions.contains(where: { $0.contains("没有找到当前窗口") }),
            "无窗口原因应显示在字幕气泡"
        )
        await orchestrator.stop()
    }

    await reporter.test("CUA 幂等锁：相邻轮相同动作且帧未变化被拦截") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(id: 1, title: "按钮", frame: CGRect(x: 100, y: 100, width: 80, height: 30))
        let perception = MockPerceptionEngine(payloads: [perceptionPayload(nodes: [node])])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 5) { intent, _, _ in
            let call = recorder.record(intent)
            if call == 1 {
                return [.click(id: 1, x: nil, y: nil), .yield]
            }
            return [.click(id: 1, x: nil, y: nil), .finish]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("一直点击这个按钮，直到我说停"))
        try await waitUntil("幂等锁拦截第二次点击并完成") {
            recorder.callCount == 2
                && overlay.stopSummaries.last?.reason == .modelFinish
        }
        try TestReporter.expectEqual(poster.clicks.count, 1, "重复点击应被幂等锁拦截")
        await orchestrator.stop()
    }

    await reporter.test("单步任务动作后变化即收尾，不发起第二轮云端请求") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(id: 1, title: "提交", frame: CGRect(x: 100, y: 100, width: 80, height: 30))
        let perception = MockPerceptionEngine(payloads: [perceptionPayload(nodes: [node])])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 5) { intent, _, _ in
            _ = recorder.record(intent)
            return [.click(id: 1, x: nil, y: nil)]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("点击提交按钮"))
        try await waitUntil("单步任务自动收尾") {
            overlay.stopSummaries.last?.reason == .modelFinish
        }
        try TestReporter.expectEqual(recorder.callCount, 1, "单步任务不应再次请求云端模型")
        try TestReporter.expectEqual(poster.clicks.count, 1)
        await orchestrator.stop()
    }

    await reporter.test("5 分钟静音休眠：释放麦克风保留模型，唤醒后恢复监听") {
        let perception = MockPerceptionEngine(payloads: [perceptionPayload(nodes: [])])
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 5) { _, _, _ in [] }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: ActionExecutor(
                poster: RecordingInputPoster(),
                clipboard: InMemoryClipboardAccess(text: "")
            ),
            overlay: overlay,
            telemetry: TelemetryTracker(),
            voiceIdleSleepSeconds: 0.4
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        try await waitUntil("语音在空闲超时后休眠") {
            voice.pauseCount == 1 && overlay.lastHUD?.isListening == false
        }
        try await orchestrator.setVoiceEnabled(true)
        try await waitUntil("唤醒后恢复监听") {
            voice.resumeCount == 1 && overlay.lastHUD?.isListening == true
        }
        await orchestrator.stop()
    }

    await reporter.test("场景 1：Chrome 搜索栏点击（CGEvent 直通）+ 中文粘贴输入 + 回车，剪贴板无感恢复") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "原剪贴板")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(
            id: 12,
            role: "TextField",
            title: "Search",
            frame: CGRect(x: 210, y: 48, width: 320, height: 32)
        )
        let perception = MockPerceptionEngine(payloads: [
            perceptionPayload(
                bundleID: "com.google.Chrome",
                appName: "Google Chrome",
                windowTitle: "New Tab",
                nodes: [node]
            ),
        ])
        let brain = ScriptedStreamBrain(
            actions: [
                .click(id: 12, x: nil, y: nil),
                .type(text: "DeepSeek 深度求索", submit: true),
                .finish,
            ],
            chunkDelayMilliseconds: 25
        )
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let telemetry = TelemetryTracker()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: telemetry
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)

        voice.emit(.vadSilence)
        try? await Task.sleep(for: .milliseconds(15))
        voice.emit(.finalTranscript("在 Chrome 搜索栏里搜 DeepSeek 并回车"))

        try await waitUntil("Chrome 动作完成") {
            poster.clicks.count == 1
                && clipboard.restoreCount == 1
                && clipboard.text == "原剪贴板"
                && overlay.lastHUD?.state == .listening
        }

        try TestReporter.expectEqual(poster.clicks.count, 1)
        try TestReporter.expectEqual(poster.clicks.first?.point, CGPoint(x: 370, y: 64))
        try TestReporter.expectEqual(poster.pasteCount, 1)
        try TestReporter.expectEqual(poster.returnCount, 1)
        try TestReporter.expectEqual(poster.unicodeTexts, [])
        try TestReporter.expectEqual(clipboard.text, "原剪贴板")
        try TestReporter.expectEqual(clipboard.writeCount, 1)
        try TestReporter.expectEqual(clipboard.restoreCount, 1)
        try TestReporter.expect(overlay.ripples.contains(node.frame))
        try TestReporter.expectEqual(overlay.lastHUD?.actionsThisTurn, 2)
        try TestReporter.expect(overlay.lastHUD?.statusMessage.contains("完成") == true)

        let snapshot = await telemetry.snapshot()
        try TestReporter.expectEqual(snapshot.records.count, 1)
        let record = try TestReporter.require(snapshot.records.first)
        try TestReporter.expect(record.t1ms != nil)
        try TestReporter.expect(record.t2ms != nil)
        try TestReporter.expect(record.t3ms != nil)
        try TestReporter.expect(record.t4ms != nil)
        try TestReporter.expectEqual(record.actionCount, 2)
        try TestReporter.expectEqual(record.outcome, "完成")
        try TestReporter.expectEqual(record.model, "test-model")
        await orchestrator.stop()
    }

    await reporter.test("场景 2：Dry-run 教学模式只画框标注，真实点击与输入均不发生") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "原始内容")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(
            id: 5,
            title: "新建文件夹",
            frame: CGRect(x: 300, y: 240, width: 140, height: 36)
        )
        let perception = MockPerceptionEngine(payloads: [
            perceptionPayload(nodes: [node]),
        ])
        let brain = ScriptedStreamBrain(
            actions: [
                .click(id: 5, x: nil, y: nil),
                .drawHint(id: 5, x: nil, y: nil, label: "点这里新建文件夹"),
                .finish,
            ],
            chunkDelayMilliseconds: 20
        )
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            mode: .dryRun,
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("告诉我怎么新建文件夹"))

        try await waitUntil("Dry-run 标注完成") {
            overlay.hints.contains { $0.label == "点这里新建文件夹" }
                && overlay.lastHUD?.state == .listening
        }

        try TestReporter.expectEqual(poster.clicks.count, 0)
        try TestReporter.expectEqual(poster.pasteCount, 0)
        try TestReporter.expectEqual(poster.unicodeTexts, [])
        try TestReporter.expectEqual(poster.hotkeys, [])
        try TestReporter.expectEqual(clipboard.writeCount, 0)
        try TestReporter.expectEqual(clipboard.text, "原始内容")
        try TestReporter.expect(!overlay.inkStrokes.isEmpty, "click 降级应绘制手绘红圈反馈")
        try TestReporter.expect(overlay.hints.contains { $0.label.contains("仅标注：点击这里") && $0.frame == node.frame })
        try TestReporter.expect(overlay.hints.contains { $0.label == "点这里新建文件夹" })
        try TestReporter.expectEqual(overlay.lastHUD?.actionsThisTurn, 2)
        try TestReporter.expectEqual(overlay.lastHUD?.mode, .dryRun)
        await orchestrator.stop()
    }

    await reporter.test("场景 3：执行中被打断，旧动作队列立即清空，新意图无缝接管") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let left = elementNode(id: 1, title: "左边按钮", frame: CGRect(x: 100, y: 100, width: 60, height: 30))
        let right = elementNode(id: 2, title: "右边按钮", frame: CGRect(x: 400, y: 100, width: 60, height: 30))
        let perception = MockPerceptionEngine(payloads: [
            perceptionPayload(nodes: [left, right]),
        ])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 200) { intent, _, _ in
            _ = recorder.record(intent)
            if intent.contains("右边") {
                return [.click(id: 2, x: nil, y: nil), .finish]
            }
            return [
                .click(id: 1, x: nil, y: nil),
                .click(id: 1, x: nil, y: nil),
                .click(id: 1, x: nil, y: nil),
                .click(id: 1, x: nil, y: nil),
                .click(id: 1, x: nil, y: nil),
                .finish,
            ]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("点那个按钮"))

        try await waitUntil("旧任务首动作已执行") {
            poster.clicks.count == 1
        }
        voice.emit(.bargeInDetected)
        try await waitUntil("打断后进入监听态") {
            overlay.lastHUD?.state == .listening
                && overlay.lastHUD?.statusMessage.contains("打断") == true
        }
        try? await Task.sleep(for: .milliseconds(350))
        try TestReporter.expectEqual(poster.clicks.count, 1, "旧队列应已被清空")
        try TestReporter.expect(poster.releaseCount >= 1, "打断时应释放修饰键")
        try TestReporter.expect(voice.stopSpeakingCount >= 1)

        voice.emit(.finalTranscript("停一下，别点那个，点右边那个"))
        try await waitUntil("新意图动作完成") {
            poster.clicks.count == 2
                && overlay.lastHUD?.state == .listening
        }
        try TestReporter.expectEqual(poster.clicks.last?.point, CGPoint(x: 430, y: 115))
        try TestReporter.expect(recorder.intents.contains { $0.contains("右边") })
        await orchestrator.stop()
    }

    await reporter.test("场景 4a：终端 rm -rf 触发确认，语音确认后才执行") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "终端测试剪贴板")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let terminal = perceptionPayload(
            bundleID: "com.apple.Terminal",
            appName: "Terminal",
            windowTitle: "zsh"
        )
        let perception = MockPerceptionEngine(payloads: [terminal])
        let brain = ScriptedStreamBrain(
            actions: [.type(text: "rm -rf /tmp/demo", submit: true), .finish],
            chunkDelayMilliseconds: 15
        )
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let telemetry = TelemetryTracker()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: telemetry
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("在终端里删除临时目录"))

        try await waitUntil("出现安全确认气泡") {
            overlay.confirmations.count == 1
                && overlay.lastHUD?.state == .waitingConfirm
        }
        try TestReporter.expectEqual(overlay.confirmations.first?.source, .safetyGuard)
        try TestReporter.expectEqual(poster.pasteCount, 0)
        try TestReporter.expectEqual(clipboard.writeCount, 0)
        try TestReporter.expectEqual(clipboard.text, "终端测试剪贴板")

        voice.emit(.finalTranscript("确认"))
        try await waitUntil("确认后执行终端输入") {
            poster.unicodeTexts == ["rm -rf /tmp/demo"]
                && poster.returnCount == 1
                && overlay.lastHUD?.state == .listening
        }
        try TestReporter.expectEqual(poster.returnCount, 1)
        try TestReporter.expectEqual(poster.pasteCount, 0)
        try TestReporter.expectEqual(clipboard.writeCount, 0)
        try TestReporter.expectEqual(clipboard.text, "终端测试剪贴板")
        try TestReporter.expectEqual(overlay.confirmations.count, 1)
        let snapshot = await telemetry.snapshot()
        try TestReporter.expectEqual(snapshot.records.first?.outcome, "完成")
        await orchestrator.stop()
    }

    await reporter.test("场景 4b：全局急停立即取消流式动作、释放修饰键并进入 paused") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(id: 1, title: "按钮", frame: CGRect(x: 100, y: 100, width: 80, height: 30))
        let perception = MockPerceptionEngine(payloads: [perceptionPayload(nodes: [node])])
        let brain = ScriptedStreamBrain(
            actions: [
                .click(id: 1, x: nil, y: nil),
                .click(id: 1, x: nil, y: nil),
                .click(id: 1, x: nil, y: nil),
                .click(id: 1, x: nil, y: nil),
                .finish,
            ],
            chunkDelayMilliseconds: 250
        )
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let emergency = MockEmergencyMonitor()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            emergency: emergency,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("连续点击这个按钮"))

        try await waitUntil("急停前首动作已执行") {
            poster.clicks.count == 1
        }
        emergency.emit(.emergencyStop)
        try await waitUntil("进入急停暂停态") {
            overlay.lastHUD?.state == .paused
                && overlay.lastHUD?.statusMessage.contains("急停") == true
        }
        try? await Task.sleep(for: .milliseconds(400))
        try TestReporter.expectEqual(poster.clicks.count, 1)
        try TestReporter.expect(poster.releaseCount >= 1)
        try TestReporter.expect(voice.stopSpeakingCount >= 1)
        try TestReporter.expectEqual(emergency.modes.last, .drive)
        await orchestrator.stop()
    }

    await reporter.test("物理鼠标抢占只中断进行中的任务，暂停后可继续说指令恢复") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(id: 1, title: "按钮", frame: CGRect(x: 100, y: 100, width: 80, height: 30))
        let perception = MockPerceptionEngine(payloads: [perceptionPayload(nodes: [node])])
        let brain = ScriptedStreamBrain(
            actions: [
                .click(id: 1, x: nil, y: nil),
                .click(id: 1, x: nil, y: nil),
                .click(id: 1, x: nil, y: nil),
                .click(id: 1, x: nil, y: nil),
                .finish,
            ],
            chunkDelayMilliseconds: 250
        )
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let emergency = MockEmergencyMonitor()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            emergency: emergency,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)

        // 空闲/监听状态下移动鼠标属于正常用户活动，不应把会话钉在 paused。
        emergency.emit(.humanTakeover)
        try? await Task.sleep(for: .milliseconds(150))
        try TestReporter.expect(
            overlay.lastHUD?.state == .listening,
            "空闲监听时移动鼠标不应触发暂停"
        )

        voice.emit(.finalTranscript("连续点击这个按钮"))
        try await waitUntil("首个动作已执行") {
            poster.clicks.count >= 1
        }

        emergency.emit(.humanTakeover)
        try await waitUntil("执行中的物理鼠标抢占进入暂停") {
            overlay.lastHUD?.state == .paused
                && overlay.lastHUD?.statusMessage.contains("交还") == true
        }
        try? await Task.sleep(for: .milliseconds(350))
        let clicksAtPause = poster.clicks.count
        try? await Task.sleep(for: .milliseconds(250))
        try TestReporter.expectEqual(poster.clicks.count, clicksAtPause)

        // 暂停后再移动鼠标不应重复触发暂停，也不应阻断恢复。
        emergency.emit(.humanTakeover)
        try? await Task.sleep(for: .milliseconds(100))
        try TestReporter.expect(overlay.lastHUD?.state == .paused)

        voice.emit(.finalTranscript("继续点击这个按钮"))
        try await waitUntil("暂停后可继续说指令恢复执行") {
            poster.clicks.count > clicksAtPause
        }
        await orchestrator.stop()
    }

    await reporter.test("speak 的最终回答会进入字幕气泡并同步语音播报") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let perception = MockPerceptionEngine(payloads: [perceptionPayload()])
        let answer = "可以，我能看到当前窗口。"
        let brain = ScriptedStreamBrain(
            actions: [
                .speak(text: answer),
                .finish,
            ],
            chunkDelayMilliseconds: 5
        )
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("你能看到当前窗口吗？"))
        try await waitUntil("回答文字进入字幕气泡") {
            overlay.captions.last == answer
        }
        try await waitUntil("语音同步播报回答") {
            voice.speaks == [answer]
        }
        try await waitUntil("本轮结束后回到监听") {
            overlay.lastHUD?.state == .listening
                && overlay.lastHUD?.statusMessage.contains("已完成") == true
        }
        await orchestrator.stop()
    }

    await reporter.test("抢跑：partial 提前发起推理，语义变化取消重发，final 相同则沿用不重复") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(id: 1, title: "按钮", frame: CGRect(x: 100, y: 100, width: 80, height: 30))
        let perception = MockPerceptionEngine(payloads: [perceptionPayload(nodes: [node])])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 180) { intent, _, _ in
            _ = recorder.record(intent)
            return [.click(id: 1, x: nil, y: nil), .finish]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)

        voice.emit(.partialTranscript("打开 Chrome 搜索 DeepSeek"))
        try await waitUntil("partial 已触发抢跑") {
            recorder.callCount == 1 && overlay.lastHUD?.state == .speculating
        }
        try TestReporter.expect(!recorder.intents[0].isEmpty)

        voice.emit(.partialTranscript("算了打开 Safari 搜索"))
        try await waitUntil("语义变化后取消并重发") {
            recorder.callCount == 2
                && (recorder.intents.last?.contains("Safari") ?? false)
        }
        voice.emit(.finalTranscript("算了打开 Safari 搜索"))
        try? await Task.sleep(for: .milliseconds(60))
        try TestReporter.expectEqual(recorder.callCount, 2, "final 与当前抢跑意图一致时不应重复请求")
        try await waitUntil("final 任务执行完成") {
            poster.clicks.count == 1 && overlay.lastHUD?.state == .listening
        }
        try TestReporter.expect(voice.armed.contains(true), "final 之后应武装打断门")
        await orchestrator.stop()
    }

    await reporter.test("yield 自动续轮，finish 结束任务并生成 StopSummary") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(id: 1, title: "按钮", frame: CGRect(x: 100, y: 100, width: 80, height: 30))
        let secondNode = elementNode(id: 2, title: "第二个按钮", frame: CGRect(x: 200, y: 100, width: 80, height: 30))
        let perception = MockPerceptionEngine(payloads: [perceptionPayload(nodes: [node, secondNode])])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 5) { intent, _, _ in
            let call = recorder.record(intent)
            if call == 1 {
                return [.click(id: 1, x: nil, y: nil), .yield]
            }
            return [.click(id: 2, x: nil, y: nil), .finish]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("一直点击这个按钮，直到我说停"))

        try await waitUntil("yield 后自动进入下一轮并完成") {
            poster.clicks.count == 2
                && overlay.lastHUD?.state == .listening
                && overlay.stopSummaries.last?.reason == .modelFinish
        }
        try TestReporter.expectEqual(recorder.callCount, 2)
        try TestReporter.expectEqual(overlay.stopSummaries.last?.steps, 2)
        try TestReporter.expect(overlay.lastHUD?.stopSummary?.reason == .modelFinish)
        try TestReporter.expectEqual(overlay.lastHUD?.taskMode, nil)
        await orchestrator.stop()
    }

    await reporter.test("持续任务命中停止词立即终止，且不会把停止词当新任务") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(id: 1, title: "按钮", frame: CGRect(x: 100, y: 100, width: 80, height: 30))
        let perception = MockPerceptionEngine(payloads: [perceptionPayload(nodes: [node])])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 5) { _, _, _ in
            _ = recorder.record("tick")
            return [.click(id: 1, x: nil, y: nil), .yield]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("一直点击这个按钮，直到我说停"))
        try await waitUntil("持续任务已运行") {
            poster.clicks.count >= 1
        }
        voice.emit(.finalTranscript("停"))
        try await waitUntil("停止词终止持续任务") {
            overlay.lastHUD?.state == .paused
                && overlay.stopSummaries.last?.reason == .userStopWord
        }
        try? await Task.sleep(for: .milliseconds(350))
        let callsAfterStop = recorder.callCount
        try? await Task.sleep(for: .milliseconds(500))
        try TestReporter.expectEqual(recorder.callCount, callsAfterStop, "停止后不应自动开启新推理")
        await orchestrator.stop()
    }

    await reporter.test("find 可按 AX → OCR 顺序解析并点击 OCR 目标") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let ocrNode = AXElementSnapshot(
            id: 900,
            role: "OCR",
            title: "搜索按钮",
            frame: CGRect(x: 400, y: 300, width: 100, height: 36),
            isInteractable: true,
            element: nil
        )
        let perception = MockPerceptionEngine(payloads: [
            perceptionPayload(nodes: [ocrNode]),
        ])
        let brain = ScriptedStreamBrain(
            actions: [.find(query: "搜索按钮"), .finish],
            chunkDelayMilliseconds: 5
        )
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("点击搜索按钮"))
        try await waitUntil("find 点击 OCR 目标") {
            poster.clicks.count == 1
        }
        try TestReporter.expectEqual(poster.clicks.first?.point, CGPoint(x: 450, y: 318))
        await orchestrator.stop()
    }

    await reporter.test("纯画布 visual_click 使用归一化坐标直击") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let perception = MockPerceptionEngine(payloads: [
            perceptionPayload(nodes: [], windowFrame: CGRect(x: 0, y: 0, width: 1000, height: 800)),
        ])
        let brain = ScriptedStreamBrain(
            actions: [.visualClick(x: 0.5, y: 0.25), .finish],
            chunkDelayMilliseconds: 5
        )
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("点击棋盘中间偏上"))
        try await waitUntil("画布归一化点击完成") {
            poster.clicks.count == 1
        }
        try TestReporter.expectEqual(poster.clicks.first?.point, CGPoint(x: 500, y: 200))
        await orchestrator.stop()
    }

    await reporter.test("本地应用索引支持中英文别名与模糊匹配") {
        let edge = ApplicationEntry(
            name: "Microsoft Edge",
            bundleIdentifier: "com.microsoft.edgemac",
            url: URL(fileURLWithPath: "/Applications/Microsoft Edge.app"),
            aliases: ["microsoftedge", "edge", "微软浏览器"]
        )
        let terminal = ApplicationEntry(
            name: "Terminal",
            bundleIdentifier: "com.apple.Terminal",
            url: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
            aliases: ["terminal", "终端"]
        )
        let entries = [edge, terminal]
        try TestReporter.expectEqual(
            ApplicationCatalog.bestMatch(query: "微软浏览器", entries: entries)?.name,
            "Microsoft Edge"
        )
        try TestReporter.expectEqual(
            ApplicationCatalog.bestMatch(query: "Edge浏览器", entries: entries)?.name,
            "Microsoft Edge"
        )
        try TestReporter.expectEqual(
            ApplicationCatalog.bestMatch(query: "Microsft Edge", entries: entries)?.name,
            "Microsoft Edge"
        )
        try TestReporter.expectEqual(
            ApplicationCatalog.bestMatch(query: "终端", entries: entries)?.name,
            "Terminal"
        )
        try TestReporter.expect(
            ApplicationCatalog.bestMatch(query: "绝对不会存在的应用", entries: entries) == nil
        )
    }

    await reporter.test("本地意图路由：打开应用/滚动/音量，不拦截复杂多步任务") {
        let openPlan = await LocalFastPathRouter.plan(for: "打开 Edge")
        try TestReporter.expectEqual(openPlan?.actions, [.openApp(name: "Edge")])
        let edgeBrowserPlan = await LocalFastPathRouter.plan(for: "打开Edge浏览器吧")
        try TestReporter.expectEqual(edgeBrowserPlan?.actions, [.openApp(name: "Edge浏览器")])
        let edgePlan = await LocalFastPathRouter.plan(for: "切到微软浏览器")
        try TestReporter.expectEqual(edgePlan?.actions, [.openApp(name: "微软浏览器")])
        let scrollPlan = await LocalFastPathRouter.plan(for: "向下滚动")
        try TestReporter.expectEqual(
            scrollPlan?.actions,
            [.scroll(dx: 0, dy: -520, x: nil, y: nil)]
        )
        let nextPagePlan = await LocalFastPathRouter.plan(for: "下一页")
        try TestReporter.expectEqual(nextPagePlan?.actions, [.hotkey(keys: ["pagedown"])])
        let previousPagePlan = await LocalFastPathRouter.plan(for: "上一页")
        try TestReporter.expectEqual(previousPagePlan?.actions, [.hotkey(keys: ["pageup"])])
        try TestReporter.expect(LocalFastPathRouter.isPotentialLocalCommand("下一页"))
        let volumePlan = await LocalFastPathRouter.plan(for: "音量调大一点")
        try TestReporter.expectEqual(
            volumePlan?.actions,
            [.adjustVolume(operation: .up)]
        )
        let unmutePlan = await LocalFastPathRouter.plan(for: "取消静音")
        try TestReporter.expectEqual(
            unmutePlan?.actions,
            [.adjustVolume(operation: .unmute)]
        )
        let complex = await LocalFastPathRouter.plan(for: "打开 Chrome 搜索 DeepSeek")
        try TestReporter.expect(complex == nil)
        let firstLink = await LocalFastPathRouter.plan(for: "打开第一个链接")
        try TestReporter.expect(firstLink == nil)
        try TestReporter.expect(!LocalFastPathRouter.isPotentialLocalCommand("打开第一个链接"))
        let urlPlan = await LocalFastPathRouter.plan(for: "打开 https://www.deepseek.com")
        try TestReporter.expectEqual(
            urlPlan?.actions,
            [.openUrl(url: "https://www.deepseek.com")]
        )
    }

    await reporter.test("应用索引扫描本机应用并解析 Terminal/终端") {
        let entries = await ApplicationCatalog.shared.allEntries()
        try TestReporter.expect(!entries.isEmpty, "本机应用索引为空")
        var resolved = await ApplicationCatalog.shared.resolve(name: "终端")
        if resolved == nil {
            resolved = await ApplicationCatalog.shared.resolve(name: "Terminal")
        }
        try TestReporter.expect(resolved != nil, "未能解析 Terminal/终端")
        try TestReporter.expect(
            resolved?.name.localizedCaseInsensitiveContains("Terminal") == true
                || resolved?.bundleIdentifier == "com.apple.Terminal"
        )
    }

    await reporter.test("本地快通道向下滚动：跳过云端大脑直接执行") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let perception = MockPerceptionEngine(payloads: [perceptionPayload()])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 5) { _, _, _ in
            _ = recorder.record("tick")
            return [.finish]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("向下滚动"))
        try await waitUntil("本地快通道执行滚动") {
            poster.scrolls.count == 1
                && overlay.stopSummaries.last?.reason == .localFastPath
                && overlay.lastHUD?.state == .listening
        }
        try TestReporter.expectEqual(recorder.callCount, 0)
        try TestReporter.expectEqual(poster.scrolls.first?.dy, -520)
        await orchestrator.stop()
    }

    await reporter.test("spotlight_launch 作为单条原子宏动作完成聚焦搜索") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "原剪贴板")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let outcome = try await executor.execute(
            .spotlightLaunch(query: "季度报告"),
            context: ExecutionContext(mode: .drive)
        )
        try TestReporter.expect(outcome.isSuccess)
        try TestReporter.expectEqual(poster.hotkeys.first, ["cmd", "space"])
        try TestReporter.expectEqual(poster.pasteCount, 1)
        try TestReporter.expectEqual(poster.returnCount, 1)
        try TestReporter.expectEqual(clipboard.text, "原剪贴板")
        try TestReporter.expectEqual(clipboard.restoreCount, 1)
        // Order: Spotlight hotkey → paste → return, all inside one action.
        let firstHotkey = try TestReporter.require(poster.events.firstIndex(of: "hotkey"))
        let paste = try TestReporter.require(poster.events.firstIndex(of: "paste"))
        let ret = try TestReporter.require(poster.events.firstIndex(of: "return"))
        try TestReporter.expect(firstHotkey < paste && paste < ret)
    }

    await reporter.test("open_app 未命中时不会自动启动聚焦搜索") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "原剪贴板")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        var threw = false
        do {
            _ = try await executor.execute(
                .openApp(name: "完全不存在的测试应用XYZ"),
                context: ExecutionContext(mode: .drive)
            )
        } catch {
            threw = true
        }
        try TestReporter.expect(threw)
        try TestReporter.expect(poster.hotkeys.isEmpty, "open_app 不应偷偷发 Cmd+Space")
        try TestReporter.expectEqual(clipboard.writeCount, 0)
    }

    await reporter.test("TTS 播报期间接受明确指令，同时过滤助手自身回声") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let perception = MockPerceptionEngine(payloads: [perceptionPayload()])
        let recorder = IntentRecorder()
        let answer = "可以，我能看到这个界面。"
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 5) { _, _, _ in
            _ = recorder.record("tick")
            return [.speak(text: answer), .finish]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("你能看到这个界面吗"))
        try await waitUntil("首轮回答结束") {
            overlay.captions.contains(answer)
                && overlay.lastHUD?.state == .listening
        }
        try TestReporter.expectEqual(recorder.callCount, 1)

        // TTS is still playing. The assistant's own answer may be transcribed
        // back; it must be ignored rather than turned into a new task.
        voice.setSpeaking(true)
        voice.emit(.finalTranscript(answer))
        try? await Task.sleep(for: .milliseconds(350))
        try TestReporter.expectEqual(recorder.callCount, 1)
        try TestReporter.expectEqual(overlay.lastHUD?.finalTranscript, "你能看到这个界面吗")
        try TestReporter.expect(poster.scrolls.isEmpty)

        // A deliberate command during TTS must still be accepted and execute
        // through the local fast path without a cloud round trip.
        voice.emit(.finalTranscript("向下滚动"))
        try await waitUntil("TTS 期间指令被本地快通道执行") {
            poster.scrolls.count == 1
                && overlay.stopSummaries.last?.reason == .localFastPath
        }
        try TestReporter.expectEqual(recorder.callCount, 1)
        try TestReporter.expect(voice.stopSpeakingCount > 0)
        voice.setSpeaking(false)
        await orchestrator.stop()
    }

    await reporter.test("字幕与 HUD 窗口是不可激活、常驻的 NSPanel") {
        let caption = AssistantCaptionController()
        let capsule = FloatingCapsuleController(store: OverlayHUDStore())
        let captionPanel = try TestReporter.require(
            Mirror(reflecting: caption).children.first(where: { $0.label == "panel" })?.value as? NSPanel
        )
        let capsulePanel = try TestReporter.require(
            Mirror(reflecting: capsule).children.first(where: { $0.label == "panel" })?.value as? NSPanel
        )
        let captionModel = try TestReporter.require(
            Mirror(reflecting: caption).children.first(where: { $0.label == "model" })?.value as? AssistantCaptionModel
        )
        for panel in [captionPanel, capsulePanel] {
            try TestReporter.expect(panel.styleMask.contains(.borderless))
            try TestReporter.expect(panel.styleMask.contains(.nonactivatingPanel))
            try TestReporter.expect(!panel.canBecomeKey)
            try TestReporter.expect(!panel.canBecomeMain)
            try TestReporter.expect(panel.isFloatingPanel)
            try TestReporter.expect(!panel.hidesOnDeactivate)
            try TestReporter.expect(panel.ignoresMouseEvents)
            try TestReporter.expectEqual(panel.level, .statusBar)
            try TestReporter.expect(panel.collectionBehavior.contains(.stationary))
            try TestReporter.expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
            try TestReporter.expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
            try TestReporter.expect(panel.collectionBehavior.contains(.ignoresCycle))
        }
        let captionFrame = captionPanel.frame
        caption.show(text: "测试回答", duration: 5)
        try TestReporter.expectEqual(captionModel.position, .belowIsland)
        caption.hide()
        try TestReporter.expectEqual(captionPanel.frame, captionFrame)
        try TestReporter.expectEqual(captionPanel.frame.height, NSScreen.main?.frame.height ?? captionPanel.frame.height)
        caption.close()
        capsule.close()
    }

    await reporter.test("无刘海/有刘海屏幕的灵动岛几何与自动降级") {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let notch = CGRect(x: 663, y: 945, width: 186, height: 37)
        let notched = IslandScreenGeometry(screenFrame: screen, notchFrame: notch)
        let idle = notched.layout(for: .idle)
        try TestReporter.expectEqual(idle.islandSize, CGSize(width: 198, height: 37))
        try TestReporter.expectEqual(idle.islandTopInset, 0)
        try TestReporter.expectEqual(idle.visibleGlobalRect.maxY, screen.maxY)
        let compact = notched.layout(for: .compact)
        try TestReporter.expectEqual(compact.islandSize, CGSize(width: 298, height: 37))
        try TestReporter.expectEqual(compact.visibleGlobalRect.maxY, screen.maxY)
        let expanded = notched.layout(for: .expanded)
        try TestReporter.expectEqual(expanded.islandSize, CGSize(width: 436, height: 171))
        try TestReporter.expectEqual(expanded.visibleGlobalRect.maxY, screen.maxY)
        try TestReporter.expectEqual(expanded.notchWidth, 186)
        try TestReporter.expectEqual(expanded.notchHeight, 37)
        try TestReporter.expect(expanded.hoverGlobalRect.contains(expanded.visibleGlobalRect.origin))

        let external = IslandScreenGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), notchFrame: nil)
        let idleExternal = external.layout(for: .idle)
        try TestReporter.expectEqual(idleExternal.islandSize, CGSize(width: 96, height: 8))
        try TestReporter.expectEqual(idleExternal.islandTopInset, 6)
        let compactExternal = external.layout(for: .compact)
        try TestReporter.expectEqual(compactExternal.islandSize, CGSize(width: 224, height: 36))
        try TestReporter.expectEqual(compactExternal.islandTopInset, 10)
        let expandedExternal = external.layout(for: .expanded)
        try TestReporter.expectEqual(expandedExternal.islandSize, CGSize(width: 428, height: 168))
        try TestReporter.expectEqual(expandedExternal.islandTopInset, 10)
        try TestReporter.expectEqual(expandedExternal.visibleGlobalRect.maxY, external.screenFrame.maxY - 10)
    }

    await reporter.test("灵动岛三态：活动/确认触发展开并在延迟后自动折叠") {
        let store = OverlayHUDStore()
        let controller = FloatingCapsuleController(store: store)
        let model = try TestReporter.require(
            Mirror(reflecting: controller).children.first(where: { $0.label == "model" })?.value as? IslandPresentationModel
        )
        try TestReporter.expectEqual(model.presentation, .idle)

        store.hud.state = .executing
        try await waitUntil("执行态进入 Active Compact") {
            model.presentation == .compact
        }
        store.hud.state = .idle
        store.hud.partialTranscript = ""
        try? await Task.sleep(for: .milliseconds(1_650))
        try TestReporter.expectEqual(model.presentation, .idle)

        store.confirmation = ConfirmationRequest(message: "删除文件？", source: .safetyGuard)
        store.hud.pendingConfirmation = store.confirmation
        try await waitUntil("确认需求立即展开") {
            model.presentation == .expanded
        }
        store.confirmation = nil
        store.hud.pendingConfirmation = nil
        try? await Task.sleep(for: .milliseconds(1_650))
        try TestReporter.expectEqual(model.presentation, .idle)

        store.hud.mode = .dryRun
        try await waitUntil("模式切换临时展开") {
            model.presentation == .expanded
        }
        try? await Task.sleep(for: .milliseconds(1_650))
        try TestReporter.expectEqual(model.presentation, .idle)
        controller.close()
    }

    await reporter.test("inspect_screen 会带强制截图标记发起下一轮推理并继续执行") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(id: 1, title: "确认", frame: CGRect(x: 100, y: 100, width: 80, height: 30))
        let perception = MockPerceptionEngine(payloads: [
            perceptionPayload(nodes: [node]),
            perceptionPayload(nodes: [node]),
        ])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 10) { intent, _, _ in
            let call = recorder.record(intent)
            if call == 1 {
                return [.inspectScreen(reason: "确认按钮文字")]
            }
            return [.click(id: 1, x: nil, y: nil), .finish]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("点确认按钮"))

        try await waitUntil("检查屏幕后的动作完成") {
            poster.clicks.count == 1 && overlay.lastHUD?.state == .listening
        }
        try TestReporter.expectEqual(recorder.callCount, 2)
        let requests = perception.requests
        try TestReporter.expect(requests.count >= 2)
        try TestReporter.expect(requests[1].forceScreenshot)
        await orchestrator.stop()
    }

    await reporter.test("隐私屏蔽状态下不调用云端大脑，仅通过本地 TTS 提示且不产生桌面动作") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let perception = MockPerceptionEngine(payloads: [.blocked(.privacyBlocked)])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 10) { intent, _, _ in
            _ = recorder.record(intent)
            return [.click(id: 1, x: nil, y: nil), .finish]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("读一下这个窗口"))

        try await waitUntil("隐私屏蔽处理完成") {
            overlay.lastHUD?.state == .paused
                && overlay.lastHUD?.statusMessage.contains("隐私保护") == true
        }
        try TestReporter.expectEqual(recorder.callCount, 0)
        try TestReporter.expectEqual(poster.clicks.count, 0)
        try TestReporter.expect(voice.speaks.contains("当前窗口受隐私保护"))
        await orchestrator.stop()
    }

    await reporter.test("启停编排器与语音：overlay/perception/emergency 生命周期正确") {
        let poster = RecordingInputPoster()
        let executor = ActionExecutor(poster: poster, clipboard: InMemoryClipboardAccess(text: ""))
        let perception = MockPerceptionEngine(payloads: [perceptionPayload()])
        let brain = ScriptedStreamBrain(actions: [.finish], chunkDelayMilliseconds: 5)
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let emergency = MockEmergencyMonitor()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            emergency: emergency,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try TestReporter.expectEqual(overlay.startedCount, 1)
        try TestReporter.expectEqual(emergency.startedCount, 1)
        try await orchestrator.setVoiceEnabled(true)
        try TestReporter.expectEqual(voice.startCount, 1)
        await orchestrator.setMode(.background)
        try TestReporter.expectEqual(emergency.modes.last, .background)
        try await orchestrator.setVoiceEnabled(false)
        try TestReporter.expectEqual(voice.stopCount, 1)
        await orchestrator.stop()
        try TestReporter.expectEqual(overlay.stoppedCount, 1)
    }

    await reporter.test("默认关闭语音播报且可区分附和词与打断指令") {
        try TestReporter.expectEqual(TTSPreferences.default.enabled, false)
        try TestReporter.expectEqual(OverlayHUDStore().voiceReplyEnabled, false)
        try TestReporter.expect(VoiceBackchannelMatcher.isBackchannel("嗯"))
        try TestReporter.expect(VoiceBackchannelMatcher.isBackchannel("好"))
        try TestReporter.expect(VoiceBackchannelMatcher.isBackchannel("ok"))
        try TestReporter.expect(!VoiceBackchannelMatcher.isBackchannel("停"))
        try TestReporter.expect(!VoiceBackchannelMatcher.isBackchannel("打开设置"))
    }

    await reporter.test("坐标统一：归一化 click 与 draw_hint 严格绑定副屏 captureFrame") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let secondaryWindow = CGRect(x: 1512, y: -120, width: 1000, height: 800)
        let payload = PerceptionPayload(
            status: .ok,
            appName: "Finder",
            bundleID: "com.apple.finder",
            windowTitle: "Secondary",
            viewportSize: secondaryWindow.size,
            windowFrame: secondaryWindow,
            captureFrame: secondaryWindow,
            diffText: "[Perception: empty]",
            nodeMap: [:],
            nodeCount: 0,
            capturedAt: Date(),
            isFullSnapshot: true
        )
        let perception = MockPerceptionEngine(payloads: [payload])
        let brain = ScriptedStreamBrain(
            actions: [
                .drawHint(id: nil, x: 0.25, y: 0.5, label: "这里"),
                .click(id: nil, x: 0.5, y: 0.25),
                .finish,
            ],
            chunkDelayMilliseconds: 5
        )
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.finalTranscript("标注并点击副屏目标"))
        try await waitUntil("副屏归一化标注与点击完成") {
            poster.clicks.count == 1 && overlay.hints.count == 1
        }
        try TestReporter.expectEqual(poster.clicks.first?.point, CGPoint(x: 2012, y: 80))
        let hintFrame = try TestReporter.require(overlay.hints.first?.frame)
        try TestReporter.expectEqual(hintFrame.midX, 1762)
        try TestReporter.expectEqual(hintFrame.midY, 280)
        await orchestrator.stop()
    }

    await reporter.test("Voice-Light 私有抢跑提交门：final 到达前零副作用，final 匹配立即提交") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let node = elementNode(id: 1, title: "保存", frame: CGRect(x: 100, y: 100, width: 80, height: 30))
        let perception = MockPerceptionEngine(payloads: [perceptionPayload(nodes: [node])])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 10) { intent, _, _ in
            _ = recorder.record(intent)
            return [.click(id: 1, x: nil, y: nil), .speak(text: "已保存"), .finish]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)
        voice.emit(.partialTranscript("点击保存按钮"))
        try await waitUntil("私有抢跑已发起推理") {
            recorder.callCount == 1 && overlay.lastHUD?.state == .speculating
        }
        try? await Task.sleep(for: .milliseconds(120))
        try TestReporter.expectEqual(poster.clicks.count, 0, "final 到达前不应产生真实点击")
        try TestReporter.expectEqual(voice.speaks.count, 0, "final 到达前不应提前播报")

        voice.emit(.finalTranscript("点击保存按钮"))
        try await waitUntil("final 匹配后立即放行提交") {
            poster.clicks.count == 1
                && voice.speaks == ["已保存"]
                && overlay.lastHUD?.state == .listening
        }
        try TestReporter.expectEqual(recorder.callCount, 1, "匹配 final 应直接复用私有分支不重发")
        await orchestrator.stop()
    }

    await reporter.test("可逆 Ducking 打断：附和词恢复音量，真实指令打断并执行") {
        let poster = RecordingInputPoster()
        let clipboard = InMemoryClipboardAccess(text: "")
        let executor = ActionExecutor(poster: poster, clipboard: clipboard)
        let perception = MockPerceptionEngine(payloads: [perceptionPayload()])
        let recorder = IntentRecorder()
        let brain = ScriptedStreamBrain(chunkDelayMilliseconds: 5) { intent, _, _ in
            _ = recorder.record(intent)
            return [.finish]
        }
        let overlay = RecordingOverlayManager()
        let voice = MockVoiceReflex()
        let orchestrator = makeOrchestrator(
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            telemetry: TelemetryTracker()
        )
        await orchestrator.start()
        try await orchestrator.setVoiceEnabled(true)

        voice.setSpeaking(true)
        voice.emit(.bargeInDetected)
        try await waitUntil("播报中检测到人声时先压低音量") {
            voice.duckingStates.last == true
        }
        try TestReporter.expectEqual(voice.stopSpeakingCount, 0, "Ducking 阶段不应直接硬中断播报")

        voice.emit(.finalTranscript("嗯"))
        try await waitUntil("附和词恢复原音量") {
            voice.duckingStates.last == false
        }
        try TestReporter.expectEqual(voice.stopSpeakingCount, 0)
        try TestReporter.expectEqual(recorder.callCount, 0)

        voice.emit(.finalTranscript("向下滚动"))
        try await waitUntil("真实指令立刻中断播报并执行") {
            poster.scrolls.count == 1 && voice.stopSpeakingCount >= 1
        }
        voice.setSpeaking(false)
        await orchestrator.stop()
    }
}
