import AVFoundation
import Foundation

/// Cloud live-session brain used by Gemini Live. It
/// owns the WebSocket transport, AVAudioEngine pipeline, tool execution and
/// HUD/caption integration while reusing the existing OpenDive executor and
/// Set-of-Mark perception.
@MainActor
public final class LiveVoiceSessionController {
    public let transport: any LiveSessionTransportProtocol
    public let audio: any LiveAudioPipelineProtocol
    public let executor: any ActionExecutorProtocol
    public let perception: any PerceptionProtocol
    public let overlay: any OverlayManagerProtocol
    public let safetyGuard: any SafetyGuardProtocol
    public let emergencyMonitor: (any EmergencyMonitorProtocol)?
    public let telemetry: TelemetryTracker?
    public let onHUD: @Sendable (HUDState) async -> Void
    public let onLog: @Sendable (String, AppLogEntry.Level) async -> Void

    /// Invoked when the live session has been idle for `idleTimeoutSeconds`.
    public var idleHandler: (@MainActor () async -> Void)?

    public private(set) var idleTimeoutSeconds: TimeInterval?

    private var mode: ExecutionMode
    private var hud: HUDState
    private var started = false
    private var suspended = false
    private var stopping = false
    private var audioStarted = false
    private var inputSampleRate = 16_000
    private var outputSampleRate = 24_000

    private var eventTask: Task<Void, Never>?
    private var inputTask: Task<Void, Never>?
    private var frameTask: Task<Void, Never>?
    private var emergencyTask: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var toolTasks: [String: Task<Void, Never>] = [:]
    private var cancelledToolIDs = Set<String>()
    private var assistantBuffer = ""
    private var userBuffer = ""
    private var lastVisualFingerprint = ""
    private var lastFrameSentAt = Date.distantPast
    private var lastActivityAt = Date()
    private var reconnectAttempts = 0
    private var allowReconnect = true
    private var audioStartError: String?

    public init(
        transport: any LiveSessionTransportProtocol,
        audio: any LiveAudioPipelineProtocol,
        executor: any ActionExecutorProtocol,
        perception: any PerceptionProtocol,
        overlay: any OverlayManagerProtocol,
        safetyGuard: any SafetyGuardProtocol,
        emergencyMonitor: (any EmergencyMonitorProtocol)? = nil,
        telemetry: TelemetryTracker? = nil,
        mode: ExecutionMode = .drive,
        idleTimeoutSeconds: TimeInterval? = nil,
        onHUD: @escaping @Sendable (HUDState) async -> Void = { _ in },
        onLog: @escaping @Sendable (String, AppLogEntry.Level) async -> Void = { _, _ in }
    ) {
        self.transport = transport
        self.audio = audio
        self.executor = executor
        self.perception = perception
        self.overlay = overlay
        self.safetyGuard = safetyGuard
        self.emergencyMonitor = emergencyMonitor
        self.telemetry = telemetry
        self.mode = mode
        self.idleTimeoutSeconds = idleTimeoutSeconds
        self.onHUD = onHUD
        self.onLog = onLog
        self.hud = HUDState(
            state: .idle,
            mode: mode,
            statusMessage: "实时语音会话空闲",
            isListening: false
        )
    }

    public var currentHUD: HUDState { hud }
    public var isSuspended: Bool { suspended }
    public var isRunning: Bool { started && !stopping }

    // MARK: - Lifecycle

    public func start() async {
        guard !started else { return }
        started = true
        stopping = false
        suspended = false
        allowReconnect = true
        reconnectAttempts = 0
        lastActivityAt = Date()
        assistantBuffer = ""
        userBuffer = ""
        lastVisualFingerprint = ""
        lastFrameSentAt = .distantPast

        await overlay.start()
        await perception.startBackgroundMonitoring()

        if let emergencyMonitor {
            let stream = emergencyMonitor.events()
            do {
                try await emergencyMonitor.start()
                emergencyTask = Task { [weak self] in
                    for await signal in stream {
                        if Task.isCancelled { break }
                        await self?.handleEmergency(signal)
                    }
                }
            } catch {
                await log("实时语音急停监听未启动：\(error.localizedDescription)", .warning)
            }
        }

        eventTask = Task { [weak self] in
            guard let self else { return }
            for await event in self.transport.events {
                if Task.isCancelled { break }
                await self.handle(event)
            }
        }

        do {
            try await transport.connect()
            hud.state = .speculating
            hud.statusMessage = "正在连接实时语音服务…"
            await publishHUD()
        } catch {
            await failSession("实时语音连接失败：\(error.localizedDescription)")
        }
    }

    public func stop() async {
        guard started || eventTask != nil else { return }
        stopping = true
        started = false
        allowReconnect = false
        reconnectTask?.cancel()
        reconnectTask = nil
        idleTask?.cancel()
        idleTask = nil
        frameTask?.cancel()
        frameTask = nil
        eventTask?.cancel()
        eventTask = nil
        emergencyTask?.cancel()
        emergencyTask = nil
        inputTask?.cancel()
        inputTask = nil
        for task in toolTasks.values { task.cancel() }
        toolTasks.removeAll()
        await audio.stop()
        audioStarted = false
        await transport.disconnect()
        await executor.cancelAll()
        await executor.releaseAllModifiers()
        await emergencyMonitor?.stop()
        await perception.stopBackgroundMonitoring()
        await overlay.stop()
        await overlay.updateAudioLevel(0)
        hud.state = .idle
        hud.isListening = false
        hud.isSpeaking = false
        hud.statusMessage = "实时语音会话已停止"
        await publishHUD()
        stopping = false
    }

    public func setMode(_ mode: ExecutionMode) async {
        self.mode = mode
        hud.mode = mode
        await publishHUD()
    }

    /// Pauses the session and releases audio/WebSocket while keeping the HUD
    /// overlay alive so the user can see the reason and wake it again.
    public func suspendForIdle(reason: StopReason, message: String) async {
        guard started, !suspended else { return }
        suspended = true
        allowReconnect = false
        reconnectTask?.cancel()
        reconnectTask = nil
        idleTask?.cancel()
        idleTask = nil
        inputTask?.cancel()
        inputTask = nil
        frameTask?.cancel()
        frameTask = nil
        for task in toolTasks.values { task.cancel() }
        toolTasks.removeAll()
        await audio.stop()
        audioStarted = false
        await transport.disconnect()
        await executor.cancelAll()
        await executor.releaseAllModifiers()
        await overlay.updateAudioLevel(0)
        hud.state = .paused
        hud.isListening = false
        hud.isSpeaking = false
        hud.statusMessage = message
        let summary = StopSummary(
            reason: reason,
            message: message,
            steps: 0,
            lastStepDurationMs: nil,
            consecutiveNoChange: 0,
            consecutiveFailures: 0
        )
        hud.stopSummary = summary
        await publishHUD()
        await overlay.showStopSummary(summary)
    }

    public func resumeFromIdle() async throws {
        guard started, suspended else { return }
        suspended = false
        allowReconnect = true
        reconnectAttempts = 0
        lastActivityAt = Date()
        hud.stopSummary = nil
        hud.state = .speculating
        hud.statusMessage = "正在唤醒实时语音会话…"
        await publishHUD()
        try await transport.connect()
    }

    public func hardStop(reason: StopReason = .userStopButton, message: String = "已急停实时语音会话") async {
        for task in toolTasks.values { task.cancel() }
        toolTasks.removeAll()
        await executor.cancelAll()
        await executor.releaseAllModifiers()
        await audio.flushPlayback()
        if started {
            await suspendForIdle(reason: reason, message: message)
        } else {
            hud.state = .paused
            hud.isSpeaking = false
            hud.statusMessage = message
            await publishHUD()
        }
    }

    // MARK: - Events

    private func handle(_ event: LiveSessionEvent) async {
        switch event {
        case .ready(let inputRate, let outputRate):
            let wasReconnect = reconnectAttempts > 0
            inputSampleRate = inputRate
            outputSampleRate = outputRate
            reconnectAttempts = 0
            await startAudioIfNeeded()
            if let audioStartError {
                hud.state = .paused
                hud.isListening = false
                hud.isSpeaking = false
                hud.lastError = audioStartError
                hud.statusMessage = "麦克风不可用：\(audioStartError)"
                let summary = StopSummary(
                    reason: .liveSessionError,
                    message: "麦克风启动失败：\(audioStartError)",
                    steps: 0,
                    lastStepDurationMs: nil,
                    consecutiveNoChange: 0,
                    consecutiveFailures: 0
                )
                hud.stopSummary = summary
                await publishHUD()
                await overlay.showStopSummary(summary)
                await log("实时音频管线启动失败：\(audioStartError)", .error)
                return
            }
            hud.state = .listening
            hud.isListening = true
            hud.lastError = nil
            hud.statusMessage = "实时语音已连接，请说话…"
            lastActivityAt = Date()
            await publishHUD()
            await sendCurrentFrame(force: true)
            startFrameLoopIfNeeded()
            startIdleLoopIfNeeded()
            await log("实时语音会话就绪（输入 \(inputRate)Hz / 输出 \(outputRate)Hz）", .info)
            await OpenDiveDiagnosticsLog.shared.record(
                "session.ready",
                [
                    "input_rate": String(inputRate),
                    "output_rate": String(outputRate),
                    "reconnect": wasReconnect ? "1" : "0",
                ]
            )

        case .outputAudio(let data):
            lastActivityAt = Date()
            await audio.enqueuePCM16(data, sampleRate: Double(outputSampleRate))
            await overlay.updateAudioLevel(Self.rmsPCM16(data))
            if !hud.isSpeaking {
                hud.isSpeaking = true
                hud.statusMessage = "正在说话…"
                await publishHUD()
            }

        case .assistantTextDelta(let text):
            lastActivityAt = Date()
            assistantBuffer += text
            hud.isSpeaking = true
            let visible = Self.captionText(from: assistantBuffer)
            if !visible.isEmpty {
                await overlay.showAssistantCaptionPersistent(visible)
            }
            await publishHUD()

        case .assistantTextFinal(let text):
            if !text.isEmpty { assistantBuffer = text }
            hud.isSpeaking = false
            let visible = Self.captionText(from: assistantBuffer)
            if !visible.isEmpty {
                await overlay.holdAssistantCaption(for: visible)
            }
            await publishHUD()

        case .userTextDelta(let text):
            lastActivityAt = Date()
            mergeUserText(text)
            hud.partialTranscript = userBuffer
            hud.state = .listening
            hud.statusMessage = "正在聆听…"
            await publishHUD()
            if VoiceStopWordMatcher.matches(userBuffer) {
                await interruptForStopWord()
            }

        case .userTextFinal(let text):
            lastActivityAt = Date()
            if !text.isEmpty { userBuffer = text }
            hud.partialTranscript = ""
            hud.finalTranscript = userBuffer
            await publishHUD()
            if VoiceStopWordMatcher.matches(userBuffer) {
                await interruptForStopWord()
            }
            userBuffer = ""

        case .turnComplete:
            lastActivityAt = Date()
            if !userBuffer.isEmpty {
                hud.finalTranscript = userBuffer
            }
            hud.partialTranscript = ""
            userBuffer = ""
            hud.isSpeaking = false
            if hud.state != .paused {
                hud.state = .listening
                hud.statusMessage = "实时语音已连接，请说话…"
            }
            let visible = Self.captionText(from: assistantBuffer)
            if !visible.isEmpty {
                await overlay.holdAssistantCaption(for: visible)
            }
            assistantBuffer = ""
            await overlay.updateAudioLevel(0)
            await publishHUD()

        case .interrupted:
            await OpenDiveDiagnosticsLog.shared.record("session.interrupted", ["source": "server_or_audio"])
            await audio.flushPlayback()
            assistantBuffer = ""
            await overlay.updateAudioLevel(0)
            hud.isSpeaking = false
            if hud.state != .paused {
                hud.statusMessage = "已打断，正在聆听…"
            }
            await publishHUD()

        case .toolCall(let id, let name, let arguments):
            lastActivityAt = Date()
            await OpenDiveDiagnosticsLog.shared.record(
                "tool_call.received",
                ["name": name, "arguments": Self.jsonString(arguments)]
            )
            hud.state = .executing
            hud.isSpeaking = false
            hud.statusMessage = "正在执行工具：\(name)"
            hud.lastActionDescription = name
            await publishHUD()
            cancelledToolIDs.remove(id)
            toolTasks[id] = Task { @MainActor [weak self] in
                guard let self else { return }
                let result = await self.executeTool(name: name, arguments: arguments)
                guard !Task.isCancelled else { return }
                self.toolTasks[id] = nil
                if self.cancelledToolIDs.remove(id) != nil { return }
                do {
                    try await self.transport.sendToolResponse(callID: id, name: name, response: result)
                } catch {
                    await self.log("回传工具结果失败：\(error.localizedDescription)", .warning)
                }
            }

        case .toolCallCancellation(let ids):
            for id in ids {
                cancelledToolIDs.insert(id)
                toolTasks[id]?.cancel()
                toolTasks[id] = nil
            }
            await executor.cancelAll()
            await executor.releaseAllModifiers()
            hud.state = .listening
            hud.statusMessage = "已取消未执行的工具"
            await publishHUD()

        case .sessionResumption:
            // Transport keeps the handle for setup on reconnect.
            break

        case .goAway:
            await log("实时语音服务即将结束当前会话，准备续接", .warning)
            await OpenDiveDiagnosticsLog.shared.record("session.goAway")
            if allowReconnect, !suspended, !stopping {
                scheduleReconnect(reason: "goAway")
            }

        case .disconnected(let detail):
            await OpenDiveDiagnosticsLog.shared.record("session.disconnected", ["reason": detail ?? "unknown"])
            if allowReconnect, !suspended, !stopping {
                if let detail {
                    await log("实时语音连接中断：\(detail)，正在重连", .warning)
                }
                scheduleReconnect(reason: detail ?? "disconnected")
            } else if !stopping {
                hud.state = .paused
                hud.isListening = false
                hud.statusMessage = detail ?? "实时语音会话已断开"
                await publishHUD()
            }

        case .failure(let message):
            await failSession(message)
        }
    }

    private static func jsonString(_ value: JSONValue) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let string = String(data: data, encoding: .utf8)
        else { return "" }
        return string
    }

    private func mergeUserText(_ text: String) {
        if text.hasPrefix(userBuffer), text.count >= userBuffer.count {
            userBuffer = text
        } else if userBuffer.hasSuffix(text) {
            // Some servers repeat the last delta; ignore it.
            return
        } else {
            userBuffer += text
        }
    }

    private func interruptForStopWord() async {
        await audio.flushPlayback()
        assistantBuffer = ""
        for task in toolTasks.values { task.cancel() }
        toolTasks.removeAll()
        await executor.cancelAll()
        await executor.releaseAllModifiers()
        hud.isSpeaking = false
        hud.statusMessage = "已收到停止词，当前播报与工具已停止"
        await publishHUD()
    }

    private func startAudioIfNeeded() async {
        guard !audioStarted else { return }
        audioStartError = nil
        do {
            try await audio.start(outputSampleRate: Double(outputSampleRate))
            audioStarted = true
            inputTask = Task { [weak self] in
                guard let self else { return }
                for await chunk in self.audio.inputPCM {
                    if Task.isCancelled { break }
                    let level = Self.rmsPCM16(chunk)
                    await self.overlay.updateAudioLevel(level)
                    if level >= 0.012 {
                        self.lastActivityAt = Date()
                    }
                    do {
                        try await self.transport.sendAudio(chunk)
                    } catch {
                        await self.log("音频上行失败：\(error.localizedDescription)", .warning)
                    }
                }
            }
        } catch {
            audioStartError = error.localizedDescription
            await log("实时音频管线启动失败：\(error.localizedDescription)", .error)
            hud.lastError = error.localizedDescription
        }
    }

    private func startFrameLoopIfNeeded() {
        guard transport.supportsVideoFrames, frameTask == nil else { return }
        frameTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1_000))
                guard !Task.isCancelled else { break }
                await self?.sendCurrentFrame(force: false)
            }
        }
    }

    private func startIdleLoopIfNeeded() {
        guard idleTimeoutSeconds != nil, idleTask == nil else { return }
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1_000))
                guard let self, !Task.isCancelled else { break }
                await self.checkIdle()
            }
        }
    }

    private func checkIdle() async {
        guard started, !suspended, idleTimeoutSeconds != nil else { return }
        guard let timeout = idleTimeoutSeconds else { return }
        if Date().timeIntervalSince(lastActivityAt) >= timeout {
            if let idleHandler {
                await idleHandler()
            } else {
                await suspendForIdle(
                    reason: .liveSessionIdle,
                    message: "实时语音会话因空闲已暂停"
                )
            }
            idleTask?.cancel()
            idleTask = nil
        }
    }

    private func sendCurrentFrame(force: Bool) async {
        guard transport.supportsVideoFrames, started, !suspended, !stopping else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastFrameSentAt) < 0.95 { return }
        do {
            let payload = try await perception.capture(
                PerceptionRequest(forceScreenshot: true, consecutiveNoChange: 0)
            )
            guard let jpeg = payload.screenshotJPEG, !jpeg.isEmpty else { return }
            let fingerprint = payload.visualFingerprint ?? "\(jpeg.count)"
            if !force, fingerprint == lastVisualFingerprint { return }
            lastVisualFingerprint = fingerprint
            lastFrameSentAt = now
            try await transport.sendVideoFrame(jpeg)
        } catch {
            // Screen permission/availability can change; keep the voice loop
            // alive and retry on the next frame tick.
        }
    }

    private func scheduleReconnect(reason: String = "disconnected") {
        guard reconnectTask == nil, allowReconnect, started, !suspended, !stopping else { return }
        Task { await OpenDiveDiagnosticsLog.shared.record("reconnect.scheduled", ["reason": reason]) }
        reconnectTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.allowReconnect, !self.suspended, !self.stopping {
                try? await Task.sleep(for: .milliseconds(1_200))
                guard !Task.isCancelled else { break }
                self.reconnectAttempts += 1
                if self.reconnectAttempts > 6 { break }
                do {
                    self.hud.state = .speculating
                    self.hud.statusMessage = "实时语音连接中断，正在自动续接（\(self.reconnectAttempts)/6）…"
                    await self.publishHUD()
                    await OpenDiveDiagnosticsLog.shared.record("reconnect.connect", ["attempt": String(self.reconnectAttempts)])
                    try await self.transport.connect()
                    self.reconnectTask = nil
                    return
                } catch {
                    await self.log("实时语音自动重连失败：\(error.localizedDescription)", .warning)
                }
            }
            self?.reconnectTask = nil
        }
    }

    private func failSession(_ message: String) async {
        hud.lastError = message
        if started, !suspended {
            await suspendForIdle(reason: .liveSessionError, message: message)
        } else {
            hud.lastError = message
            hud.state = .paused
            hud.isListening = false
            hud.isSpeaking = false
            hud.statusMessage = message
            await publishHUD()
        }
        await log(message, .error)
    }

    // MARK: - Tools

    private func executeTool(name: String, arguments: JSONValue) async -> JSONValue {
        let args = arguments.objectValue ?? [:]
        let lower = name.lowercased()

        if lower == "get_screen_elements" {
            do {
                let payload = try await perception.capture(
                    PerceptionRequest(forceScreenshot: true, consecutiveNoChange: 0)
                )
                if let jpeg = payload.screenshotJPEG, !jpeg.isEmpty {
                    lastFrameSentAt = Date()
                    lastVisualFingerprint = payload.visualFingerprint ?? "\(jpeg.count)"
                    try? await transport.sendVideoFrame(jpeg)
                }
                return .object([
                    "ok": .bool(payload.status == .ok),
                    "elements": .string(Self.elementsSummary(payload)),
                    "app": .string(payload.appName),
                    "window_title": .string(payload.windowTitle),
                ])
            } catch {
                return .object(["ok": .bool(false), "error": .string(error.localizedDescription)])
            }
        }

        guard let action = actionForTool(name: lower, args: args) else {
            return .object(["ok": .bool(false), "error": .string("未知工具：\(name)")])
        }

        do {
            let payload = try await perception.capture(
                PerceptionRequest(forceScreenshot: true, consecutiveNoChange: 0)
            )
            let context = ExecutionContext(
                mode: mode,
                nodeMap: payload.nodeMap,
                frontmostBundleID: payload.bundleID.isEmpty ? nil : payload.bundleID,
                frontmostAppName: payload.appName,
                windowFrame: payload.windowFrame,
                allowBackgroundAX: true,
                bypassSafetyGuard: false
            )
            let outcome = try await executor.execute(action, context: context)
            if case .confirmationRequired(let reason) = outcome {
                return .object([
                    "ok": .bool(false),
                    "requires_confirmation": .bool(true),
                    "reason": .string(reason),
                ])
            }
            try? await Task.sleep(for: .milliseconds(250))
            let after = try await perception.capture(
                PerceptionRequest(forceScreenshot: true, consecutiveNoChange: 0)
            )
            if let jpeg = after.screenshotJPEG, !jpeg.isEmpty {
                lastFrameSentAt = Date()
                lastVisualFingerprint = after.visualFingerprint ?? "\(jpeg.count)"
                try? await transport.sendVideoFrame(jpeg)
            }
            var response: [String: JSONValue] = [
                "ok": .bool(outcome.isSuccess),
                "summary": .string(outcome.summary),
                "elements": .string(Self.elementsSummary(after)),
                "app": .string(after.appName),
                "window_title": .string(after.windowTitle),
            ]
            if !outcome.isSuccess {
                response["error"] = .string(outcome.summary)
            }
            return .object(response)
        } catch {
            return .object([
                "ok": .bool(false),
                "error": .string(error.localizedDescription),
            ])
        }
    }

    private func actionForTool(name: String, args: [String: JSONValue]) -> AgentAction? {
        switch name {
        case "open_app":
            guard let app = args["name"]?.stringValue, !app.isEmpty else { return nil }
            return .openApp(name: app)
        case "open_url":
            guard let url = args["url"]?.stringValue, !url.isEmpty else { return nil }
            return .openUrl(url: url)
        case "spotlight_launch":
            guard let query = args["query"]?.stringValue, !query.isEmpty else { return nil }
            return .spotlightLaunch(query: query)
        case "list_windows":
            return .listWindows
        case "focus_app":
            return .focusApp(
                bundleID: args["bundle_id"]?.stringValue,
                appName: args["app_name"]?.stringValue,
                windowTitle: args["window_title"]?.stringValue
            )
        case "click_element":
            guard let id = args["id"]?.intValue else { return nil }
            return .click(id: id, x: nil, y: nil)
        case "click_point":
            guard let x = args["x"]?.doubleValue, let y = args["y"]?.doubleValue else { return nil }
            if x >= 0, x <= 1, y >= 0, y <= 1 {
                return .visualClick(x: x, y: y)
            }
            return .click(id: nil, x: x, y: y)
        case "type_text":
            guard let text = args["text"]?.stringValue, !text.isEmpty else { return nil }
            return .type(text: text, submit: args["submit"]?.boolValue ?? false)
        case "press_key":
            guard let keys = args["keys"]?.arrayValue?.compactMap(\.stringValue), !keys.isEmpty else {
                return nil
            }
            return .hotkey(keys: keys)
        case "scroll":
            return .scroll(
                dx: args["dx"]?.doubleValue ?? 0,
                dy: args["dy"]?.doubleValue ?? 0,
                x: args["x"]?.doubleValue,
                y: args["y"]?.doubleValue
            )
        default:
            return nil
        }
    }

    private static func elementsSummary(_ payload: PerceptionPayload) -> String {
        let nodes = payload.interactiveNodes
        guard !nodes.isEmpty else {
            return "(no interactive AX/OCR targets; use click_point on pure canvas)"
        }
        return nodes.prefix(40).map { $0.promptLine() }.joined(separator: "\n")
    }

    private static func captionText(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 180 else { return trimmed }
        // Keep the most recent visible sentences; never show reasoning text.
        let sentences = trimmed
            .split(whereSeparator: { "。！？.!?\n".contains($0) })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let tail = sentences.suffix(2).joined(separator: "。")
        let result = sentences.count > 2 ? tail + "。" : trimmed
        return result.count > 240 ? String(result.suffix(240)) : result
    }

    private static func rmsPCM16(_ data: Data) -> Float {
        let count = data.count / MemoryLayout<Int16>.size
        guard count > 0 else { return 0 }
        let values = data.withUnsafeBytes { raw -> Float in
            let samples = raw.bindMemory(to: Int16.self)
            var sum: Double = 0
            for index in 0..<min(count, samples.count) {
                let value = Double(samples[index]) / 32_768.0
                sum += value * value
            }
            return Float((sum / Double(count)).squareRoot())
        }
        return min(1, max(0, values * 4))
    }

    // MARK: - Emergency / HUD

    private func handleEmergency(_ signal: EmergencySignal) async {
        switch signal {
        case .emergencyStop:
            await hardStop(reason: .emergencyStop, message: "已全局急停实时语音会话")
        case .humanTakeover:
            guard mode == .drive else { return }
            let active = hud.state == .executing || hud.isSpeaking || !toolTasks.isEmpty
            guard active else { return }
            await hardStop(reason: .physicalMouseTakeover, message: "物理鼠标接管，实时语音会话已暂停")
        }
    }

    private func publishHUD() async {
        hud.mode = mode
        hud.isListening = started && !suspended && !stopping && hud.state != .paused && hud.state != .idle
        let snapshot = hud
        await overlay.updateHUD(snapshot)
        await onHUD(snapshot)
    }

    private func log(_ message: String, _ level: AppLogEntry.Level = .info) async {
        await onLog(message, level)
    }
}
