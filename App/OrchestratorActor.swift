import AppKit
import CoreGraphics
import Foundation

/// Mutable in-flight task state. It survives across model rounds and is updated
/// by the voice steering channel while the task loop is running.
private struct ActiveTaskState: Sendable {
    let id: UUID
    var goal: String
    var mode: TaskExecutionMode
    var stopCondition: String?
    var speculativeStart: Bool
    var stepCount: Int = 0
    var consecutiveNoChange: Int = 0
    var consecutiveFailures: Int = 0
    var pendingOneShotAutoFinish = false
    var milestones: [String] = []
    var steering: [String] = []
    var lastVerification: String?
    var lastStepDurationMs: Double?
    let startedAt: Date
    let maxSteps: Int
    let maxDurationSeconds: TimeInterval

    init(
        id: UUID,
        goal: String,
        mode: TaskExecutionMode,
        stopCondition: String?,
        speculativeStart: Bool,
        startedAt: Date = Date()
    ) {
        self.id = id
        self.goal = goal
        self.mode = mode
        self.stopCondition = stopCondition
        self.speculativeStart = speculativeStart
        self.startedAt = startedAt
        self.maxSteps = mode == .continuous ? 300 : 40
        self.maxDurationSeconds = mode == .continuous ? 3_600 : 300
    }

    var promptContext: TaskPromptContext {
        let hint: String?
        if consecutiveNoChange >= 2 {
            hint = "连续 \(consecutiveNoChange) 次操作没有引起界面变化。禁止重复上一次失败动作；改用不同的 id、更具体的 find、inspect_screen 或纯画布 visual_click。"
        } else if consecutiveFailures >= 1 {
            hint = "已有动作失败，先核对目标是否存在、当前窗口是否仍是目标窗口；不要重复失败动作。"
        } else {
            hint = nil
        }
        return TaskPromptContext(
            goal: goal,
            mode: mode,
            step: stepCount + 1,
            stopCondition: stopCondition,
            steering: steering.isEmpty ? nil : steering.joined(separator: "\n"),
            milestones: Array(milestones.suffix(8)),
            lastVerification: lastVerification,
            consecutiveNoChange: consecutiveNoChange,
            consecutiveFailures: consecutiveFailures,
            strategyHint: hint,
            reasoningModeOverride: Self.shouldEscalateReasoning(
                goal: goal,
                mode: mode,
                stepCount: stepCount,
                consecutiveNoChange: consecutiveNoChange,
                consecutiveFailures: consecutiveFailures
            ) ? .standard : nil
        )
    }

    private static func shouldEscalateReasoning(
        goal: String,
        mode: TaskExecutionMode,
        stepCount: Int,
        consecutiveNoChange: Int,
        consecutiveFailures: Int
    ) -> Bool {
        if consecutiveNoChange >= 2 || consecutiveFailures >= 2 { return true }
        // Continuous loops (e.g. games, repetitive tasks) stay in fast mode
        // unless genuinely stalled.
        if mode == .continuous { return false }
        // Layer 3: for a complex multi-step instruction, spend low-effort
        // thinking on the first planning round only.
        return stepCount <= 1 && TaskComplexityPolicy.requiresReasoning(goal)
    }
}

/// Central full-duplex state machine: speculative start, streaming action
/// dispatch, barge-in / emergency arbitration and safety confirmation.
public actor OrchestratorActor {
    private let perceptionEngine: any PerceptionProtocol
    private let brain: any AgentBrainProtocol
    private let voice: any VoiceReflexProtocol
    private let executor: any ActionExecutorProtocol
    private let overlay: any OverlayManagerProtocol
    private let safetyGuard: any SafetyGuardProtocol
    private let emergencyMonitor: (any EmergencyMonitorProtocol)?
    private let telemetry: TelemetryTracker
    private let brainMetadataProvider: @Sendable () async -> BrainMetadata
    private let onHUD: @Sendable (HUDState) async -> Void
    private let onLog: @Sendable (String, AppLogEntry.Level) async -> Void
    private let voiceSteeringModeProvider: @Sendable () async -> VoiceSteeringMode

    private var mode: ExecutionMode
    private var state: OrchestratorState = .idle
    private var hud: HUDState
    private var started = false
    private var voiceEnabled = false
    private var voiceSleeping = false
    private var bargeInArmed = false
    private var voiceIdleMonitorTask: Task<Void, Never>?
    private var lastVoiceActivityAt = Date()
    private let voiceIdleSleepSeconds: TimeInterval

    private var voiceEventsTask: Task<Void, Never>?
    private var emergencyEventsTask: Task<Void, Never>?
    private var emergencyRetryTask: Task<Void, Never>?
    private var generationTask: Task<Void, Never>?
    private var generationID = UUID()
    private var activeIntentText: String?
    private var activeIntentNormalized: String?
    private var activeIntentIsSpeculative = false
    private var activeTelemetryRecordID: UUID?
    private var lastRoundActionSignatures: Set<String> = []
    private var lastRoundPreFrameHash: String?
    private var actionsExecutedThisTurn = 0
    private var history: [ActionRecord] = []
    private var latestPartialText = ""
    private var lastVadSilenceAt: ContinuousClock.Instant?
    private var consecutiveNoChangeActions = 0
    private var activeTask: ActiveTaskState?
    private var conversationMemory: [ConversationTurn] = []
    private var currentSpokenText: String?
    private var softPausedForSpeech = false
    private var softPauseWaiters: [CheckedContinuation<Void, Never>] = []
    private var softPauseAutoResumeTask: Task<Void, Never>?
    private var duckingRestoreTask: Task<Void, Never>?
    /// Voice-Light private speculative execution gate: side effects and TTS
    /// pause here until Smart Turn confirms the final transcript.
    private var speculativeCommitWaiters: [UUID: [CheckedContinuation<Bool, Never>]] = [:]
    private var speculativeCommittedIDs: Set<UUID> = []
    /// Short-lived pre-captured perception snapshot so a rejected speculative
    /// turn can immediately reuse the fresh screen state (< 1.2s).
    private var recentSpeculativePerception: (capturedAt: Date, payload: PerceptionPayload)?

    private var pendingConfirmationRequest: ConfirmationRequest?
    private var confirmationContinuation: CheckedContinuation<Bool, Never>?

    public init(
        mode: ExecutionMode = .drive,
        perception: any PerceptionProtocol,
        brain: any AgentBrainProtocol,
        voice: any VoiceReflexProtocol,
        executor: any ActionExecutorProtocol,
        overlay: any OverlayManagerProtocol,
        safetyGuard: any SafetyGuardProtocol = LocalSafetyGuard(),
        emergencyMonitor: (any EmergencyMonitorProtocol)? = nil,
        telemetry: TelemetryTracker,
        brainMetadataProvider: @escaping @Sendable () async -> BrainMetadata = {
            BrainMetadata(provider: "unknown", model: "unknown")
        },
        voiceSteeringModeProvider: @escaping @Sendable () async -> VoiceSteeringMode = {
            .continuous
        },
        voiceIdleSleepSeconds: TimeInterval = 300,
        onHUD: @escaping @Sendable (HUDState) async -> Void = { _ in },
        onLog: @escaping @Sendable (String, AppLogEntry.Level) async -> Void = { _, _ in }
    ) {
        self.mode = mode
        self.perceptionEngine = perception
        self.brain = brain
        self.voice = voice
        self.executor = executor
        self.overlay = overlay
        self.safetyGuard = safetyGuard
        self.emergencyMonitor = emergencyMonitor
        self.telemetry = telemetry
        self.brainMetadataProvider = brainMetadataProvider
        self.voiceSteeringModeProvider = voiceSteeringModeProvider
        self.voiceIdleSleepSeconds = voiceIdleSleepSeconds
        self.onHUD = onHUD
        self.onLog = onLog
        self.hud = HUDState(mode: mode, statusMessage: "空闲")
    }

    // MARK: - Lifecycle

    public func start() async {
        guard !started else { return }
        started = true
        await overlay.start()
        await perceptionEngine.startBackgroundMonitoring()

        if let emergencyMonitor {
            let stream = emergencyMonitor.events()
            do {
                try await emergencyMonitor.start()
            } catch {
                await log("全局急停监听未启动：\(error.localizedDescription)", .warning)
                emergencyRetryTask = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(2))
                        do {
                            try await emergencyMonitor.start()
                            await self?.log("全局急停监听已就绪", .info)
                            return
                        } catch {
                            continue
                        }
                    }
                }
            }
            await emergencyMonitor.setMode(mode)
            emergencyEventsTask = Task { [weak self] in
                for await signal in stream {
                    if Task.isCancelled { break }
                    await self?.handleEmergencySignal(signal)
                }
            }
        }

        voiceEventsTask = Task { [weak self] in
            guard let self else { return }
            for await event in self.voice.events {
                if Task.isCancelled { break }
                await self.handleVoiceEvent(event)
            }
        }
        await log("编排器已启动", .info)
        await publishHUD()
    }

    public func stop() async {
        started = false
        generationID = UUID()
        generationTask?.cancel()
        generationTask = nil
        voiceEventsTask?.cancel()
        voiceEventsTask = nil
        emergencyEventsTask?.cancel()
        emergencyEventsTask = nil
        emergencyRetryTask?.cancel()
        emergencyRetryTask = nil
        await resolveConfirmation(false)
        await setBargeInArmed(false)
        await executor.cancelAll()
        await executor.releaseAllModifiers()
        await voice.stopSpeaking()
        voiceIdleMonitorTask?.cancel()
        voiceIdleMonitorTask = nil
        if voiceEnabled {
            await voice.stop()
            voiceEnabled = false
        }
        voiceSleeping = false
        if let recordID = activeTelemetryRecordID {
            await telemetry.complete(id: recordID, outcome: "应用退出")
        }
        activeTelemetryRecordID = nil
        await perceptionEngine.stopBackgroundMonitoring()
        await emergencyMonitor?.stop()
        await overlay.stop()
        state = .idle
        hud.isListening = false
        hud.statusMessage = "已停止"
        await publishHUD()
    }

    public func setMode(_ newMode: ExecutionMode) async {
        guard mode != newMode else { return }
        mode = newMode
        hud.mode = newMode
        await emergencyMonitor?.setMode(newMode)
        await log("运行模式切换为 \(newMode.title)", .info)
        await publishHUD()
    }

    public func setVoiceEnabled(_ enabled: Bool) async throws {
        if enabled {
            if voiceEnabled {
                guard voiceSleeping else { return }
                do {
                    try await voice.resumeCapture()
                    await perceptionEngine.startBackgroundMonitoring()
                    voiceSleeping = false
                    state = .listening
                    hud.isListening = true
                    hud.lastError = nil
                    hud.state = .listening
                    hud.statusMessage = "正在监听，请说话…"
                    lastVoiceActivityAt = Date()
                    await publishHUD()
                    await log("语音监听已从 5 分钟休眠唤醒", .info)
                } catch {
                    voiceSleeping = true
                    hud.statusMessage = "语音监听唤醒失败"
                    hud.lastError = error.localizedDescription
                    await publishHUD()
                    await log("语音监听唤醒失败：\(error.localizedDescription)", .error)
                    throw error
                }
                return
            }
            do {
                try await voice.start()
                voiceEnabled = true
                voiceSleeping = false
                if state == .idle || state == .paused {
                    state = .listening
                }
                hud.isListening = true
                hud.lastError = nil
                hud.statusMessage = "正在监听，请说话…"
                lastVoiceActivityAt = Date()
                startVoiceIdleMonitor()
                await publishHUD()
                await log("语音监听已开启", .info)
            } catch {
                voiceEnabled = false
                hud.isListening = false
                hud.lastError = error.localizedDescription
                hud.statusMessage = "语音监听无法启动"
                await publishHUD()
                await log("语音监听启动失败：\(error.localizedDescription)", .error)
                throw error
            }
        } else {
            guard voiceEnabled else { return }
            let hadActiveTask = activeTask != nil
            voiceIdleMonitorTask?.cancel()
            voiceIdleMonitorTask = nil
            await abortCurrentTask(
                nextState: .idle,
                statusMessage: "语音监听已暂停",
                clearTranscripts: true,
                stopReason: hadActiveTask ? .userStopButton : nil
            )
            await voice.stop()
            voiceEnabled = false
            voiceSleeping = false
            hud.isListening = false
            state = .idle
            await publishHUD()
            await log("语音监听已暂停", .info)
        }
    }

    private func startVoiceIdleMonitor() {
        voiceIdleMonitorTask?.cancel()
        voiceIdleMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1_000))
                guard let self, !Task.isCancelled else { break }
                await self.checkVoiceIdle()
            }
        }
    }

    private func checkVoiceIdle() async {
        guard voiceEnabled, !voiceSleeping, started else { return }
        if activeTask != nil
            || state == .executing
            || state == .speculating
            || state == .waitingConfirm
        {
            lastVoiceActivityAt = Date()
            return
        }
        guard Date().timeIntervalSince(lastVoiceActivityAt) >= voiceIdleSleepSeconds else { return }
        await sleepVoiceForIdle()
    }

    private func sleepVoiceForIdle() async {
        guard voiceEnabled, !voiceSleeping else { return }
        await voice.stopSpeaking()
        await voice.pauseCapture()
        await perceptionEngine.stopBackgroundMonitoring()
        voiceSleeping = true
        state = .idle
        hud.isListening = false
        hud.state = .idle
        hud.statusMessage = "语音监听已休眠（5 分钟无语音）；点击刘海或按唤醒快捷键恢复"
        await overlay.updateAudioLevel(0)
        await publishHUD()
        await log("语音监听 5 分钟无语音，已释放麦克风并折叠灵动岛（模型保持热态）", .info)
        await OpenDiveDiagnosticsLog.shared.record(
            "voice.idle_sleep",
            ["idle_seconds": String(format: "%.0f", voiceIdleSleepSeconds)]
        )
    }

    public func requestStop() async {
        let resumeHint = voiceEnabled
            ? "已停止当前任务；继续说指令可继续"
            : "已停止当前任务；请先开启语音监听"
        let hadActiveTask = activeTask != nil
        await abortCurrentTask(
            nextState: .paused,
            statusMessage: resumeHint,
            clearTranscripts: false,
            stopReason: hadActiveTask ? .userStopButton : nil
        )
        await log("用户触发了停止", .warning)
    }

    /// Toggles fullscreen interactive screen annotation mode (`⌥D`).
    /// If Drive mode is actively running a task, softly pauses it first so
    /// drawing with the mouse never fights with AI cursor control.
    public func toggleAnnotationMode() async -> Bool {
        let currentlyEnabled = await overlay.isAnnotationModeEnabled()
        let next = !currentlyEnabled
        await setAnnotationMode(next)
        return next
    }

    public func setAnnotationMode(_ enabled: Bool) async {
        if enabled {
            if activeTask != nil || generationTask != nil {
                await abortCurrentTask(
                    nextState: voiceEnabled ? .listening : .paused,
                    statusMessage: "已暂停任务，进入屏幕批注模式（画圈后直接说话）",
                    clearTranscripts: false,
                    stopReason: nil
                )
            }
            await emergencyMonitor?.setAnnotating(true)
            await overlay.setAnnotationMode(true)
            await log("进入屏幕批注模式（⌥D / Esc 退出）", .info)
        } else {
            await overlay.setAnnotationMode(false)
            await emergencyMonitor?.setAnnotating(false)
            await log("退出屏幕批注模式", .info)
        }
    }

    public func respondToConfirmation(_ confirmed: Bool) async {
        await resolveConfirmation(confirmed)
    }

    /// Displays a sample answer through the same caption path used by the
    /// cloud model. Exposed for the settings preview button.
    public func previewAssistantCaption(_ text: String) async {
        await overlay.showAssistantCaption(text)
    }

    /// Submits a typed command from the Dynamic Island text input bar. Works
    /// whether or not voice listening is currently enabled.
    public func submitTextCommand(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lastVoiceActivityAt = Date()
        hud.partialTranscript = ""
        latestPartialText = ""
        hud.finalTranscript = trimmed

        if state == .waitingConfirm {
            switch VoiceConfirmationMatcher.evaluate(trimmed) {
            case .confirm:
                await resolveConfirmation(true)
            case .cancel:
                await resolveConfirmation(false)
            case .unknown:
                hud.statusMessage = "请输入“确认”或“取消”，或点击按钮"
                await publishHUD()
            }
            return
        }

        if VoiceStopWordMatcher.matches(trimmed) {
            if activeTask != nil {
                await stopActiveTaskByVoice()
            } else {
                await voice.stopSpeaking()
                await publishHUD()
            }
            return
        }

        if await voice.isSpeaking() {
            await voice.stopSpeaking()
            hud.isSpeaking = false
        }

        var localPlan: LocalFastPlan?
        if mode != .dryRun,
           TaskIntentPolicy.mode(for: trimmed) == .single,
           activeTask == nil || activeTask?.mode == .single
        {
            localPlan = await LocalFastPathRouter.plan(for: trimmed)
        }
        if let localPlan {
            if activeTask != nil {
                await abortCurrentTask(
                    nextState: .paused,
                    statusMessage: "",
                    clearTranscripts: false,
                    stopReason: nil
                )
            }
            rememberUserTurn(trimmed)
            await executeLocalFastPlan(intent: trimmed, plan: localPlan, t1Ms: nil)
            return
        }

        if let task = activeTask, task.mode == .continuous {
            rememberUserTurn(trimmed)
            if var updated = activeTask, updated.id == task.id {
                updated.steering.append(trimmed)
                activeTask = updated
            }
            hud.statusMessage = "已收到文字改向指令，下一轮生效：\(String(trimmed.prefix(36)))"
            await log("文字改向指令：\(trimmed)", .info)
            await publishHUD()
            return
        }

        rememberUserTurn(trimmed)
        await startGeneration(intent: trimmed, speculative: false, t1Ms: nil)
    }

    // MARK: - Voice events

    private func handleVoiceEvent(_ event: VoiceEvent) async {
        guard voiceEnabled, !voiceSleeping else { return }
        switch event {
        case .partialTranscript, .finalTranscript, .vadSilence, .bargeInDetected,
             .smartTurnDecision:
            lastVoiceActivityAt = Date()
        case .audioLevel:
            break
        }
        let speakingNow = await voice.isSpeaking()
        switch event {
        case .bargeInDetected:
            // Confirmation is resolved by the explicit final transcript
            // ("确认"/"取消") and the confirmation buttons.
            if state == .waitingConfirm { return }
            // Voice-Light reversible ducking while speaking: volume was already
            // lowered to 15% by the voice engine; schedule auto-restore in case
            // it was just ambient noise or a short backchannel.
            if speakingNow {
                await voice.setPlaybackDucking(true)
                scheduleDuckingAutoRestore(afterMilliseconds: 1_600)
                return
            }
            guard let task = activeTask else { return }
            // Dynamic smart interruption:
            // - Single tasks OR continuous tasks that are struggling/retrying
            //   (failures or no-change loops) abort immediately when you speak.
            // - Healthy continuous loops (e.g. playing 2048) soft-pause action
            //   dispatch immediately while listening, then either stop, steer,
            //   or switch to a new command once your sentence finishes.
            if task.mode == .single || task.consecutiveFailures >= 1 || task.consecutiveNoChange >= 1 {
                await log("检测到人声打断（立即中止当前执行）", .warning)
                await abortCurrentTask(
                    nextState: .listening,
                    statusMessage: "已打断，请继续说…",
                    clearTranscripts: true,
                    stopReason: .voiceInterruption
                )
            } else if !softPausedForSpeech {
                softPausedForSpeech = true
                scheduleSoftPauseAutoResume(afterMilliseconds: 4_000)
                hud.statusMessage = "正在听你说话（已暂停操作）…"
                await log("检测到人声，持续任务已软暂停等待指令", .info)
                await publishHUD()
            }

        case .vadSilence:
            lastVadSilenceAt = ContinuousClock.now
            if softPausedForSpeech {
                scheduleSoftPauseAutoResume(afterMilliseconds: 1_800)
            }

        case .audioLevel(let level):
            await overlay.updateAudioLevel(level)

        case .smartTurnDecision(let probability, let latencyMS, let finished, let reason):
            await log(
                String(
                    format: "Smart Turn %@：p=%.3f，%.1fms（%@）",
                    finished ? "放行" : "继续听",
                    probability,
                    latencyMS,
                    reason
                ),
                .info
            )

        case .partialTranscript(let text):
            latestPartialText = text
            hud.partialTranscript = text
            if state == .waitingConfirm {
                await publishHUD()
                return
            }
            if speakingNow {
                if VoiceBackchannelMatcher.isBackchannel(text) {
                    cancelDuckingAutoRestore()
                    await voice.setPlaybackDucking(false)
                    await publishHUD()
                    return
                }
                if VoiceStopWordMatcher.matches(text) {
                    cancelDuckingAutoRestore()
                    await voice.stopSpeaking()
                    hud.isSpeaking = false
                    if activeTask != nil {
                        await stopActiveTaskByVoice()
                    } else {
                        await publishHUD()
                    }
                    return
                }
            }
            if activeTask == nil, state == .paused || state == .idle {
                state = .listening
            }
            if let task = activeTask {
                if task.mode == .continuous {
                    await publishHUD()
                    return
                }
                // Preserve low-latency speculative start only for the first
                // (still unconfirmed) partial transcript of a single task.
                if task.speculativeStart,
                   state == .speculating,
                   !speakingNow,
                   !LocalFastPathRouter.isPotentialLocalCommand(text),
                   SpeculationPolicy.isSignificantChange(from: task.goal, to: text)
                {
                    hud.finalTranscript = ""
                    await startGeneration(intent: text, speculative: true, t1Ms: nil)
                }
                await publishHUD()
                return
            }
            if generationTask == nil, !speakingNow,
               !LocalFastPathRouter.isPotentialLocalCommand(text),
               SpeculationPolicy.isActionable(text)
            {
                hud.finalTranscript = ""
                await startGeneration(intent: text, speculative: true, t1Ms: nil)
            }
            await publishHUD()

        case .finalTranscript(let text):
            softPauseAutoResumeTask?.cancel()
            softPauseAutoResumeTask = nil
            cancelDuckingAutoRestore()
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let t1Ms = consumeT1Latency()
            hud.partialTranscript = ""
            latestPartialText = ""
            guard !trimmed.isEmpty else {
                if speakingNow { await voice.setPlaybackDucking(false) }
                resumeSoftPause()
                await publishHUD()
                return
            }
            let previousFinalTranscript = hud.finalTranscript
            hud.finalTranscript = trimmed

            if state == .waitingConfirm {
                switch VoiceConfirmationMatcher.evaluate(trimmed) {
                case .confirm:
                    await resolveConfirmation(true)
                case .cancel:
                    await resolveConfirmation(false)
                case .unknown:
                    hud.statusMessage = "请说“确认”或“取消”，或点击确认气泡"
                    await publishHUD()
                }
                return
            }

            let isStop = VoiceStopWordMatcher.matches(trimmed)

            if isStop {
                if activeTask != nil {
                    await stopActiveTaskByVoice()
                    return
                }
                await voice.stopSpeaking()
                await publishHUD()
                return
            }

            if speakingNow {
                if VoiceBackchannelMatcher.isBackchannel(trimmed) {
                    hud.finalTranscript = previousFinalTranscript
                    await voice.setPlaybackDucking(false)
                    await publishHUD()
                    return
                }
                let steeringMode = await voiceSteeringModeProvider()
                let looksLikeCommand = LocalFastPathRouter.isPotentialLocalCommand(trimmed)
                    || SpeculationPolicy.isActionable(trimmed)
                    || VoiceSteeringPolicy.cleanedSteering(from: trimmed, mode: steeringMode) != nil
                let echo = isLikelyAssistantEcho(trimmed)
                if !looksLikeCommand || echo {
                    if echo { hud.finalTranscript = previousFinalTranscript }
                    await voice.setPlaybackDucking(false)
                    await publishHUD()
                    return
                }
                await voice.stopSpeaking()
                hud.isSpeaking = false
            }

            var localPlan: LocalFastPlan?
            if mode != .dryRun,
               TaskIntentPolicy.mode(for: trimmed) == .single,
               activeTask == nil || activeTask?.mode == .single
            {
                localPlan = await LocalFastPathRouter.plan(for: trimmed)
            }
            if let localPlan {
                if activeTask != nil {
                    await abortCurrentTask(
                        nextState: .paused,
                        statusMessage: "",
                        clearTranscripts: false,
                        stopReason: nil
                    )
                }
                rememberUserTurn(trimmed)
                await executeLocalFastPlan(intent: trimmed, plan: localPlan, t1Ms: t1Ms)
                return
            }

            if let task = activeTask {
                if task.mode == .continuous {
                    // If the continuous task is already failing/stalled, any
                    // new user utterance immediately replaces it.
                    if task.consecutiveFailures >= 1 || task.consecutiveNoChange >= 1 {
                        resumeSoftPause()
                        rememberUserTurn(trimmed)
                        await startGeneration(intent: trimmed, speculative: false, t1Ms: t1Ms)
                        return
                    }
                    let steeringMode = await voiceSteeringModeProvider()
                    if let steering = VoiceSteeringPolicy.cleanedSteering(from: trimmed, mode: steeringMode),
                       steering.count <= 12
                    {
                        rememberUserTurn(steering)
                        if var updated = activeTask, updated.id == task.id {
                            updated.steering.append(steering)
                            activeTask = updated
                        }
                        resumeSoftPause()
                        hud.statusMessage = "已收到改向指令，下一轮生效：\(String(steering.prefix(36)))"
                        await log("持续任务改向：\(steering)", .info)
                        await publishHUD()
                        return
                    }
                    // Substantive new command overrides the running continuous task.
                    if SpeculationPolicy.isActionable(trimmed) || LocalFastPathRouter.isPotentialLocalCommand(trimmed) {
                        resumeSoftPause()
                        rememberUserTurn(trimmed)
                        await startGeneration(intent: trimmed, speculative: false, t1Ms: t1Ms)
                        return
                    }
                    // Ambient chatter / non-command: resume the soft-paused loop.
                    resumeSoftPause()
                    await publishHUD()
                    return
                }

                if task.speculativeStart {
                    let normalized = SpeculationPolicy.normalize(trimmed)
                    if SpeculationPolicy.normalize(task.goal) == normalized {
                        let detectedMode = TaskIntentPolicy.mode(for: trimmed)
                        activeTask?.goal = trimmed
                        activeTask?.speculativeStart = false
                        activeTask?.mode = detectedMode
                        activeTask?.stopCondition = TaskIntentPolicy.stopCondition(for: detectedMode)
                        activeIntentText = trimmed
                        activeIntentNormalized = normalized
                        activeIntentIsSpeculative = false
                        if let t1Ms, let recordID = activeTelemetryRecordID {
                            await telemetry.markT1(t1Ms, for: recordID)
                        }
                        rememberUserTurn(trimmed)
                        commitSpeculativeTask(id: task.id)
                        await setBargeInArmed(true)
                        await publishHUD()
                        return
                    }
                    rememberUserTurn(trimmed)
                    await startGeneration(intent: trimmed, speculative: false, t1Ms: t1Ms)
                    return
                }

                rememberUserTurn(trimmed)
                await startGeneration(intent: trimmed, speculative: false, t1Ms: t1Ms)
                return
            }

            rememberUserTurn(trimmed)
            await startGeneration(intent: trimmed, speculative: false, t1Ms: t1Ms)
        }
    }

    private func stopActiveTaskByVoice() async {
        guard activeTask != nil else { return }
        await abortCurrentTask(
            nextState: .paused,
            statusMessage: "已按语音停止词终止任务",
            clearTranscripts: false,
            stopReason: .userStopWord
        )
        await log("语音停止词命中，持续任务已终止", .warning)
    }

    /// Executes a deterministic local command without contacting the cloud
    /// model. Failures fall back to the normal task loop.
    private func executeLocalFastPlan(
        intent: String,
        plan: LocalFastPlan,
        t1Ms: Double?
    ) async {
        let recordID = await telemetry.begin(
            intent: intent,
            model: "local-fast",
            provider: "local"
        )
        activeTelemetryRecordID = recordID
        if let t1Ms { await telemetry.markT1(t1Ms, for: recordID) }
        actionsExecutedThisTurn = 0
        state = .executing
        hud.stopSummary = nil
        hud.taskMode = .single
        hud.taskGoal = intent
        hud.taskStep = 1
        hud.lastError = nil
        hud.statusMessage = "本地快速执行…"
        await overlay.clearTransient()
        await publishHUD()

        let start = ContinuousClock.now
        let context = ExecutionContext(
            mode: mode,
            nodeMap: [:],
            bypassSafetyGuard: true
        )
        var outcomes: [String] = []
        var allSucceeded = true
        for action in plan.actions {
            do {
                let result = try await executor.execute(action, context: context)
                let success = result.isSuccess
                if !success { allSucceeded = false }
                history.append(
                    ActionRecord(
                        intent: intent,
                        action: action,
                        outcome: result.summary,
                        success: success
                    )
                )
                if history.count > 40 {
                    history.removeFirst(history.count - 40)
                }
                actionsExecutedThisTurn += 1
                outcomes.append(result.summary)
                hud.lastActionDescription = "\(action.shortDescription) → \(result.summary)"
                await telemetry.incrementAction(for: recordID)
            } catch {
                allSucceeded = false
                let message = "执行失败：\(error.localizedDescription)"
                outcomes.append(message)
                history.append(
                    ActionRecord(
                        intent: intent,
                        action: action,
                        outcome: message,
                        success: false
                    )
                )
                await log("本地快速通道动作失败：\(message)", .warning)
            }
        }
        let elapsed = elapsedMilliseconds(since: start)
        hud.lastStepDurationMs = elapsed
        hud.actionsThisTurn = actionsExecutedThisTurn
        activeTelemetryRecordID = nil

        guard allSucceeded else {
            await telemetry.complete(
                id: recordID,
                outcome: "本地快速通道失败，改用模型",
                error: outcomes.joined(separator: "；")
            )
            await log("本地快速通道失败，回退云端任务循环：\(outcomes.joined(separator: "；"))", .warning)
            await OpenDiveDiagnosticsLog.shared.record(
                "fast_path.miss",
                ["goal": intent, "elapsed_ms": String(format: "%.1f", elapsed), "error": outcomes.joined(separator: "；")]
            )
            await startGeneration(intent: intent, speculative: false, t1Ms: nil)
            return
        }

        let fallbackMessage = outcomes.joined(separator: "；")
        let message = plan.reply.isEmpty ? fallbackMessage : plan.reply
        updateLastAssistantReply(message)
        await telemetry.complete(id: recordID, outcome: "本地快速通道")
        await OpenDiveDiagnosticsLog.shared.record(
            "fast_path.hit",
            [
                "goal": intent,
                "elapsed_ms": String(format: "%.1f", elapsed),
                "actions": String(plan.actions.count),
                "reply": message,
            ]
        )
        let summary = StopSummary(
            reason: .localFastPath,
            message: message,
            steps: 1,
            lastStepDurationMs: elapsed,
            consecutiveNoChange: 0,
            consecutiveFailures: 0
        )
        hud.stopSummary = summary
        hud.taskMode = nil
        hud.taskGoal = nil
        hud.taskStep = 1
        hud.statusMessage = message
        state = voiceEnabled ? .listening : .idle
        if activeTelemetryRecordID == recordID {
            activeTelemetryRecordID = nil
        }
        await publishHUD()
        if !message.isEmpty {
            await overlay.showAssistantCaption(message)
        }
        await overlay.showStopSummary(summary)
        await log("本地快速通道完成：\(intent)", .info)
    }

    private func rememberUserTurn(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let last = conversationMemory.last, last.user == trimmed, last.assistant.isEmpty {
            return
        }
        conversationMemory.append(ConversationTurn(user: trimmed))
        if conversationMemory.count > 6 {
            conversationMemory.removeFirst(conversationMemory.count - 6)
        }
    }

    private func updateLastAssistantReply(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if conversationMemory.isEmpty {
            conversationMemory.append(ConversationTurn(user: "", assistant: trimmed))
        } else {
            conversationMemory[conversationMemory.count - 1].assistant = trimmed
        }
    }

    /// While TTS is speaking, ASR can occasionally transcribe the assistant's
    /// own answer. Only suppress a transcript that is nearly identical to the
    /// answer being spoken; a deliberate short command contained in a longer
    /// spoken question must still be accepted.
    private func isLikelyAssistantEcho(_ transcript: String) -> Bool {
        let assistant = currentSpokenText ?? conversationMemory.last(where: {
            !$0.assistant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })?.assistant
        guard let assistant else { return false }
        let a = SpeculationPolicy.normalize(assistant)
        let t = SpeculationPolicy.normalize(transcript)
        guard t.count >= 3, !a.isEmpty else { return false }
        if a == t { return true }
        let ratio = Double(min(a.count, t.count)) / Double(max(a.count, t.count))
        guard ratio >= 0.55 else { return false }
        return Self.editSimilarity(a, t) >= 0.82
    }

    private static func editSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(lhs)
        let b = Array(rhs)
        guard !a.isEmpty || !b.isEmpty else { return 1 }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                current[j] = min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                )
            }
            swap(&previous, &current)
        }
        let longest = max(a.count, b.count)
        return 1.0 - Double(previous[b.count]) / Double(max(1, longest))
    }

    private func consumeT1Latency() -> Double? {
        guard let start = lastVadSilenceAt else { return nil }
        lastVadSilenceAt = nil
        return elapsedMilliseconds(since: start)
    }

    // MARK: - Generation lifecycle

    private func startGeneration(intent: String, speculative: Bool, t1Ms: Double?) async {
        let newID = UUID()
        generationID = newID
        rejectAllSpeculativeWaiters()
        generationTask?.cancel()
        generationTask = nil
        if let deepSeek = brain as? DeepSeekStreamBrain {
            deepSeek.cancelAll()
        }
        if let recordID = activeTelemetryRecordID {
            await telemetry.complete(id: recordID, outcome: "已取消（新指令）")
        }
        activeTelemetryRecordID = nil
        activeTask = nil
        lastRoundActionSignatures = []
        lastRoundPreFrameHash = nil
        await resolveConfirmation(false)
        await executor.cancelAll()
        await setBargeInArmed(!speculative)
        let userStrokes = await overlay.userInkSnapshot()
        if await overlay.isAnnotationModeEnabled() {
            await overlay.setAnnotationMode(false)
            await emergencyMonitor?.setAnnotating(false)
        }
        await overlay.clearTransient()

        let mode = speculative ? .single : TaskIntentPolicy.mode(for: intent)
        activeTask = ActiveTaskState(
            id: newID,
            goal: intent,
            mode: mode,
            stopCondition: TaskIntentPolicy.stopCondition(for: speculative ? .single : mode),
            speculativeStart: speculative
        )
        activeIntentText = intent
        activeIntentNormalized = SpeculationPolicy.normalize(intent)
        activeIntentIsSpeculative = speculative
        actionsExecutedThisTurn = 0
        consecutiveNoChangeActions = 0
        hud.actionsThisTurn = 0
        hud.lastActionDescription = nil
        hud.lastError = nil
        hud.isSpeaking = false
        hud.stopSummary = nil
        hud.taskMode = speculative ? .single : mode
        hud.taskGoal = intent
        hud.taskStep = 0
        hud.lastStepDurationMs = nil
        hud.consecutiveNoChange = 0
        if !speculative {
            hud.finalTranscript = intent
        }
        state = .speculating
        hud.statusMessage = speculative ? "抢跑预推理…" : "思考中…"
        await publishHUD()
        let modeLabel = TaskIntentPolicy.mode(for: intent) == .continuous ? "持续任务" : "单次任务"
        await log(speculative ? "抢跑推理：\(intent)" : "开始处理（\(modeLabel)）：\(intent)", .info)

        generationTask = Task { [weak self] in
            await self?.runTask(
                intent: intent,
                id: newID,
                t1Ms: t1Ms,
                initialUserAnnotations: userStrokes
            )
        }
    }

    private func abortCurrentTask(
        nextState: OrchestratorState,
        statusMessage: String,
        clearTranscripts: Bool,
        stopReason: StopReason? = nil
    ) async {
        let task = activeTask
        generationID = UUID()
        rejectAllSpeculativeWaiters()
        cancelDuckingAutoRestore()
        resumeSoftPause()
        generationTask?.cancel()
        generationTask = nil
        if let deepSeek = brain as? DeepSeekStreamBrain {
            deepSeek.cancelAll()
        }
        await resolveConfirmation(false)
        if let recordID = activeTelemetryRecordID {
            await telemetry.complete(id: recordID, outcome: "已停止")
        }
        activeTelemetryRecordID = nil
        await executor.cancelAll()
        await executor.releaseAllModifiers()
        await voice.stopSpeaking()
        await setBargeInArmed(false)
        await overlay.clearTransient()

        activeIntentText = nil
        activeIntentNormalized = nil
        activeIntentIsSpeculative = false
        activeTask = nil
        actionsExecutedThisTurn = 0
        hud.actionsThisTurn = 0
        hud.lastActionDescription = nil
        hud.lastError = nil
        hud.isSpeaking = false
        hud.pendingConfirmation = nil
        if let stopReason {
            let summary = StopSummary(
                reason: stopReason,
                message: statusMessage,
                steps: task?.stepCount ?? 0,
                lastStepDurationMs: task?.lastStepDurationMs,
                consecutiveNoChange: task?.consecutiveNoChange ?? 0,
                consecutiveFailures: task?.consecutiveFailures ?? 0
            )
            hud.stopSummary = summary
            hud.taskStep = task?.stepCount ?? 0
            hud.lastStepDurationMs = task?.lastStepDurationMs
            hud.consecutiveNoChange = task?.consecutiveNoChange ?? 0
        }
        hud.taskMode = nil
        hud.taskGoal = nil
        if clearTranscripts {
            latestPartialText = ""
            hud.partialTranscript = ""
            hud.finalTranscript = ""
        }
        state = nextState
        hud.statusMessage = statusMessage
        await publishHUD()
        if let stopReason {
            let summary = StopSummary(
                reason: stopReason,
                message: statusMessage,
                steps: task?.stepCount ?? 0,
                lastStepDurationMs: task?.lastStepDurationMs,
                consecutiveNoChange: task?.consecutiveNoChange ?? 0,
                consecutiveFailures: task?.consecutiveFailures ?? 0
            )
            await overlay.showStopSummary(summary)
        }
    }

    private func runTask(
        intent: String,
        id: UUID,
        t1Ms: Double?,
        initialUserAnnotations: [OverlayInkStroke] = []
    ) async {
        guard var task = activeTask, task.id == id else { return }
        let metadata = await brainMetadataProvider()
        let recordID = await telemetry.begin(
            intent: intent,
            model: metadata.model,
            provider: metadata.provider
        )
        guard generationID == id, !Task.isCancelled else {
            await telemetry.complete(id: recordID, outcome: "已取消")
            return
        }
        activeTelemetryRecordID = recordID
        if let t1Ms {
            await telemetry.markT1(t1Ms, for: recordID)
        }

        var finalReason: StopReason?
        var finalMessage = ""
        var failureMessage: String?
        var previousPerception: PerceptionPayload?
        var forceScreenshot = !initialUserAnnotations.isEmpty
        var pendingUserAnnotations = initialUserAnnotations
        var firstActionAt: ContinuousClock.Instant?

        while true {
            await waitIfSoftPaused(taskID: id)
            if Task.isCancelled || generationID != id {
                await telemetry.complete(id: recordID, outcome: "已取消")
                return
            }
            if let shared = activeTask, shared.id == id {
                task = shared
            }
            if task.stepCount >= task.maxSteps {
                finalReason = .stepLimit
                finalMessage = "达到步数上限（\(task.maxSteps) 步），任务已暂停"
                break
            }
            if Date().timeIntervalSince(task.startedAt) >= task.maxDurationSeconds {
                finalReason = .timeLimit
                finalMessage = "达到运行时间上限，任务已暂停"
                break
            }

            task.stepCount += 1
            let stepStart = ContinuousClock.now

            // 1. Perception: complete controls, diff highlight, and (for visual
            // contexts or user ink annotations) a marked screenshot.
            let captureStart = ContinuousClock.now
            let currentUserAnnotations = pendingUserAnnotations
            pendingUserAnnotations = []
            let perception: PerceptionPayload
            if task.stepCount == 1,
               !task.speculativeStart,
               currentUserAnnotations.isEmpty,
               !forceScreenshot,
               let cached = recentSpeculativePerception,
               Date().timeIntervalSince(cached.capturedAt) < 1.2
            {
                perception = cached.payload
                recentSpeculativePerception = nil
            } else {
                do {
                    perception = try await perceptionEngine.capture(
                        PerceptionRequest(
                            forceScreenshot: forceScreenshot || !currentUserAnnotations.isEmpty,
                            consecutiveNoChange: task.consecutiveNoChange,
                            userAnnotationStrokes: currentUserAnnotations
                        )
                    )
                    if task.speculativeStart, task.stepCount == 1, perception.status == .ok {
                        recentSpeculativePerception = (Date(), perception)
                    }
                    if !currentUserAnnotations.isEmpty {
                        await overlay.clearInk(userOnly: true)
                    }
                } catch is CancellationError {
                    if generationID == id {
                        finalReason = .visionError
                        finalMessage = "感知被中断"
                    }
                    break
                } catch {
                    finalReason = .visionError
                    finalMessage = "视觉/感知失败：\(error.localizedDescription)"
                    failureMessage = error.localizedDescription
                    break
                }
            }
            forceScreenshot = false
            if Task.isCancelled || generationID != id {
                await telemetry.complete(id: recordID, outcome: "已取消")
                return
            }
            await telemetry.markT2(elapsedMilliseconds(since: captureStart), for: recordID)
            if let timings = perception.timings {
                await telemetry.markPerceptionBreakdown(timings, for: recordID)
            }

            // 2. Verify the previous batch after animation stabilization.
            var verifiedChanged = false
            if let previousPerception {
                let screenState = await perceptionEngine.currentScreenState()
                let changed = Self.perceptionDidChange(
                    previous: previousPerception,
                    current: perception,
                    screenState: screenState
                )
                verifiedChanged = changed
                if changed {
                    task.consecutiveNoChange = 0
                    task.lastVerification = "界面已变化"
                } else {
                    task.consecutiveNoChange += 1
                    task.lastVerification = "界面无变化（连续 \(task.consecutiveNoChange) 次）"
                }
            }

            if task.pendingOneShotAutoFinish, previousPerception != nil {
                task.pendingOneShotAutoFinish = false
                if verifiedChanged {
                    await OpenDiveDiagnosticsLog.shared.record(
                        "guardrail.one_shot_finish",
                        ["goal": task.goal, "step": String(task.stepCount)]
                    )
                    finalReason = .modelFinish
                    finalMessage = "单步任务已完成"
                    break
                }
            }

            if perception.status != .ok {
                switch perception.status {
                case .privacyBlocked:
                    finalReason = .privacyBlocked
                    finalMessage = "当前窗口受隐私保护，未读取内容"
                    await speakStatusQuietly("当前窗口受隐私保护")
                case .accessibilityDenied:
                    finalReason = .permissionDenied
                    finalMessage = "需要辅助功能权限，请在权限引导中授权。"
                case .noFocusedWindow:
                    finalReason = .noFocusedWindow
                    finalMessage = "没有找到当前活跃窗口，请先把目标应用窗口切到前台"
                    failureMessage = finalMessage
                    await overlay.showAssistantCaptionPersistent("没有找到当前窗口，请先把目标应用窗口切到前台")
                    await speakStatusQuietly("没有找到当前窗口")
                    await OpenDiveDiagnosticsLog.shared.record("perception.no_focused_window", ["goal": task.goal])
                default:
                    finalReason = .visionError
                    finalMessage = "感知不可用：\(perception.status.rawValue)"
                    failureMessage = finalMessage
                }
                break
            }

            state = .speculating
            hud.taskMode = task.mode
            hud.taskGoal = task.goal
            hud.taskStep = task.stepCount
            hud.lastStepDurationMs = task.lastStepDurationMs
            hud.consecutiveNoChange = task.consecutiveNoChange
            hud.stopSummary = nil
            hud.statusMessage = task.stepCount == 1
                ? (task.speculativeStart ? "抢跑预推理…" : "思考中…")
                : "继续执行 · 第 \(task.stepCount) 步"
            activeTask = task
            await publishHUD()

            // Steering received while idle/between rounds is sent exactly once.
            let steeringConsumed = task.steering
            task.steering.removeAll()
            var promptTask = task
            promptTask.steering = steeringConsumed
            let taskContext = promptTask.promptContext
            let conversationSnapshot = conversationMemory
            activeTask = task

            if taskContext.reasoningModeOverride == .standard {
                let reason = (task.stepCount <= 1 && TaskComplexityPolicy.requiresReasoning(task.goal))
                    ? "complex_planning"
                    : "stalled_retry"
                await OpenDiveDiagnosticsLog.shared.record(
                    "reasoning.escalated",
                    [
                        "reason": reason,
                        "step": String(task.stepCount),
                        "goal": task.goal,
                        "no_change": String(task.consecutiveNoChange),
                        "failures": String(task.consecutiveFailures),
                    ]
                )
                await log("Layer 3 思考升档：\(reason)（第 \(task.stepCount) 步）", .info)
                await overlay.showAssistantCaptionPersistent("这里有点复杂，我想一下…")
                if voiceEnabled {
                    Task { [weak self] in
                        await self?.speakStatusQuietly("这里有点复杂，我想一下")
                    }
                }
            }

            let roundPreFrameHash = Self.frameHash(for: perception)
            var roundSignatures: Set<String> = []
            var roundHadSuccessfulSideEffect = false

            let stream: AsyncThrowingStream<AgentAction, Error>
            if let taskBrain = brain as? any TaskAwareAgentBrain {
                stream = taskBrain.streamActions(
                    intent: task.goal,
                    perception: perception,
                    history: history,
                    telemetryRecordID: recordID,
                    taskContext: taskContext,
                    conversation: conversationSnapshot
                )
            } else if let telemetryBrain = brain as? any TelemetryAwareAgentBrain {
                stream = telemetryBrain.streamActions(
                    intent: task.goal,
                    perception: perception,
                    history: history,
                    telemetryRecordID: recordID
                )
            } else {
                stream = brain.streamActions(
                    intent: task.goal,
                    perception: perception,
                    history: history
                )
            }

            var terminalWasFinish = false
            var terminalSeen = false
            var burstFailure = false

            do {
                actionLoop: for try await action in stream {
                    if Task.isCancelled || generationID != id {
                        throw CancellationError()
                    }
                    if firstActionAt == nil {
                        firstActionAt = ContinuousClock.now
                        let record = await telemetry.record(for: recordID)
                        if record?.t3ms == nil {
                            let ttft = elapsedMilliseconds(since: stepStart)
                            await telemetry.markT3(ttft, for: recordID)
                            await OpenDiveDiagnosticsLog.shared.record(
                                "deepseek.ttft",
                                ["ms": String(format: "%.1f", ttft), "step": String(task.stepCount)]
                            )
                        }
                    }

                    switch action {
                    case .yield:
                        terminalSeen = true
                        break actionLoop
                    case .finish:
                        terminalSeen = true
                        terminalWasFinish = true
                        await log("模型输出 finish，整个任务完成", .info)
                        break actionLoop
                    case .inspectScreen(let reason):
                        terminalSeen = true
                        forceScreenshot = true
                        await log("模型请求视觉刷新：\(reason ?? "(无说明)")，下一轮继续", .info)
                        break actionLoop
                    default:
                        if state == .speculating { state = .executing }
                        let signature = Self.actionDedupSignature(for: action)
                        let duplicate: Bool
                        if let signature {
                            duplicate = (lastRoundActionSignatures.contains(signature)
                                && lastRoundPreFrameHash == roundPreFrameHash)
                                || roundSignatures.contains(signature)
                            roundSignatures.insert(signature)
                        } else {
                            duplicate = false
                        }
                        let result: ActionHandlingResult
                        var staleInvalidated = false
                        if duplicate {
                            let detail = "幂等锁拦截：\(action.shortDescription) 在相同画面上已执行过，未再次执行；请换目标/策略或结束。"
                            result = ActionHandlingResult(outcome: detail, success: false)
                            await log(detail, .warning)
                            await OpenDiveDiagnosticsLog.shared.record(
                                "guardrail.dedup",
                                ["action": action.shortDescription, "goal": task.goal]
                            )
                        } else {
                            let requiresCommitGate: Bool
                            if case .speak = action {
                                requiresCommitGate = true
                            } else {
                                requiresCommitGate = action.isSideEffecting
                            }
                            if requiresCommitGate {
                                let committed = await waitForSpeculativeCommitIfNeeded(taskID: id)
                                guard committed, !Task.isCancelled, generationID == id else {
                                    throw CancellationError()
                                }
                            }
                            if action.isSideEffecting {
                                await waitIfSoftPaused(taskID: id)
                                if Task.isCancelled || generationID != id {
                                    throw CancellationError()
                                }
                            }
                            let identityBefore = action.isSideEffecting ? await currentDesktopIdentity() : nil
                            do {
                                result = try await handleAction(
                                    action,
                                    intent: task.goal,
                                    perception: perception,
                                    recordID: recordID
                                )
                            } catch is CancellationError {
                                throw CancellationError()
                            } catch {
                                result = ActionHandlingResult(
                                    outcome: "执行失败：\(error.localizedDescription)",
                                    success: false
                                )
                            }
                            if Task.isCancelled || generationID != id {
                                throw CancellationError()
                            }
                            if action.isSideEffecting {
                                // Guardrail 2: let animations settle after every
                                // mutating action before any queued action or
                                // the next perception round.
                                try? await Task.sleep(for: .milliseconds(200))
                                await telemetry.addSleepTime(200, for: recordID)
                                if Task.isCancelled || generationID != id {
                                    throw CancellationError()
                                }
                                if let identityBefore {
                                    let identityAfter = await currentDesktopIdentity()
                                    if identityAfter != identityBefore {
                                        // Guardrail 3: window switch / popup.
                                        staleInvalidated = true
                                        terminalSeen = true
                                        forceScreenshot = true
                                        await log("窗口或弹窗发生变化，作废本轮剩余动作并重新感知", .info)
                                        await OpenDiveDiagnosticsLog.shared.record(
                                            "guardrail.stale_invalidated",
                                            ["goal": task.goal, "action": action.shortDescription]
                                        )
                                    }
                                }
                            }
                        }
                        actionsExecutedThisTurn += 1
                        history.append(
                            ActionRecord(
                                intent: task.goal,
                                action: action,
                                outcome: result.outcome,
                                success: result.success
                            )
                        )
                        if history.count > 40 {
                            history.removeFirst(history.count - 40)
                        }
                        let actionSummary = "\(action.shortDescription) → \(result.outcome)"
                        task.milestones.append(actionSummary)
                        if task.milestones.count > 8 {
                            task.milestones.removeFirst(task.milestones.count - 8)
                        }
                        if case .speak(let text) = action {
                            updateLastAssistantReply(text)
                        }
                        if result.success {
                            task.consecutiveFailures = 0
                        } else {
                            task.consecutiveFailures += 1
                        }
                        if action.isSideEffecting, result.success {
                            roundHadSuccessfulSideEffect = true
                        }
                        hud.actionsThisTurn = actionsExecutedThisTurn
                        hud.lastActionDescription = actionSummary
                        await telemetry.incrementAction(for: recordID)
                        if firstActionAt != nil {
                            let record = await telemetry.record(for: recordID)
                            if record?.t4ms == nil {
                                await telemetry.markT4(
                                    elapsedMilliseconds(since: stepStart),
                                    for: recordID
                                )
                            }
                        }
                        await publishHUD()
                        if task.consecutiveFailures >= 3 {
                            finalReason = .consecutiveFailures
                            finalMessage = "连续 3 次动作失败，任务已暂停"
                            failureMessage = result.outcome
                            burstFailure = true
                            break actionLoop
                        }
                        if staleInvalidated { break actionLoop }
                    }
                }
            } catch is CancellationError {
                if generationID == id {
                    finalReason = .userStopButton
                    finalMessage = "操作已取消，任务已暂停"
                }
                break
            } catch {
                finalReason = .apiError
                failureMessage = error.localizedDescription
                finalMessage = "模型请求失败：\(error.localizedDescription)"
                break
            }

            if burstFailure {
                break
            }
            lastRoundActionSignatures = roundSignatures
            lastRoundPreFrameHash = roundPreFrameHash
            if task.mode == .single, roundHadSuccessfulSideEffect {
                task.pendingOneShotAutoFinish = true
                await OpenDiveDiagnosticsLog.shared.record(
                    "guardrail.one_shot_pending",
                    ["goal": task.goal, "step": String(task.stepCount)]
                )
            }
            // Preserve any steering that arrived while the model was running.
            if let shared = activeTask, shared.id == id {
                task.steering = shared.steering
            }

            if terminalWasFinish {
                task.lastStepDurationMs = elapsedMilliseconds(since: stepStart)
                finalReason = .modelFinish
                finalMessage = "任务完成"
                break
            }
            if !terminalSeen {
                await log("模型未输出 yield/finish，按 yield 继续（仍受步数上限约束）", .warning)
            }

            // 3. Animation stabilization, then verification at the top of the
            // next loop iteration.
            try? await Task.sleep(for: .milliseconds(250))
            await telemetry.addSleepTime(250, for: recordID)
            if Task.isCancelled || generationID != id {
                await telemetry.complete(id: recordID, outcome: "已取消")
                return
            }
            task.lastStepDurationMs = elapsedMilliseconds(since: stepStart)
            previousPerception = perception
            if let shared = activeTask, shared.id == id {
                let pendingSteering = shared.steering
                var merged = task
                merged.steering = pendingSteering
                activeTask = merged
                task = merged
            } else {
                activeTask = task
            }
            hud.taskStep = task.stepCount
            hud.lastStepDurationMs = task.lastStepDurationMs
            hud.consecutiveNoChange = task.consecutiveNoChange
            await publishHUD()
        }

        await finishTask(
            task: task,
            taskID: id,
            recordID: recordID,
            reason: finalReason ?? .unknown,
            message: finalMessage,
            failureMessage: failureMessage
        )
    }

    private func finishTask(
        task: ActiveTaskState,
        taskID: UUID,
        recordID: UUID,
        reason: StopReason,
        message: String,
        failureMessage: String?
    ) async {
        guard generationID == taskID else {
            await telemetry.complete(id: recordID, outcome: "已取消")
            return
        }
        await OpenDiveDiagnosticsLog.shared.record(
            "task.finished",
            [
                "goal": task.goal,
                "reason": reason.rawValue,
                "steps": String(task.stepCount),
                "no_change": String(task.consecutiveNoChange),
                "failures": String(task.consecutiveFailures),
                "message": message,
            ]
        )
        generationTask = nil
        await setBargeInArmed(false)
        hud.isSpeaking = false
        await telemetry.complete(
            id: recordID,
            outcome: reason == .modelFinish ? "完成" : reason.title,
            error: failureMessage
        )
        let summary = StopSummary(
            reason: reason,
            message: message.isEmpty ? reason.title : message,
            steps: task.stepCount,
            lastStepDurationMs: task.lastStepDurationMs,
            consecutiveNoChange: task.consecutiveNoChange,
            consecutiveFailures: task.consecutiveFailures
        )
        hud.stopSummary = summary
        hud.taskMode = nil
        hud.taskGoal = nil
        hud.taskStep = task.stepCount
        hud.lastStepDurationMs = task.lastStepDurationMs
        hud.consecutiveNoChange = task.consecutiveNoChange
        hud.lastError = failureMessage
        actionsExecutedThisTurn = 0
        activeTask = nil
        activeIntentText = nil
        activeIntentNormalized = nil
        activeIntentIsSpeculative = false
        activeTelemetryRecordID = nil
        if reason == .modelFinish {
            state = voiceEnabled ? .listening : .idle
            hud.statusMessage = "已完成，等待下一条指令"
        } else {
            state = .paused
            hud.statusMessage = summary.message
            await voice.stopSpeaking()
        }
        if reason != .modelFinish {
            await overlay.clearTransient()
        }
        await publishHUD()
        await overlay.showStopSummary(summary)
        await log(
            "任务结束：\(reason.title)（\(task.stepCount) 步，连续无变化 \(task.consecutiveNoChange)）",
            reason == .modelFinish ? .info : .warning
        )
    }

    private static func perceptionDidChange(
        previous: PerceptionPayload,
        current: PerceptionPayload,
        screenState: ScreenCaptureState?
    ) -> Bool {
        let noAXChange = current.diffText.contains("(no interactive changes)")
        let scrollNoise = current.diffText.contains("scroll: uniform vertical shift")
        if !noAXChange || scrollNoise { return true }
        if let old = previous.visualFingerprint, let new = current.visualFingerprint {
            return old != new
        }
        if let screenState, screenState.lastSampleAt != nil, screenState.isChanged {
            return true
        }
        return false
    }

    // MARK: - Action handling

    private struct ActionHandlingResult {
        let outcome: String
        let success: Bool
    }

    private static func actionDedupSignature(for action: AgentAction) -> String? {
        guard action.isSideEffecting else { return nil }
        return "\(action.operation.rawValue)|\(action.shortDescription)"
    }

    private static func frameHash(for perception: PerceptionPayload) -> String {
        if let fingerprint = perception.visualFingerprint, !fingerprint.isEmpty {
            return "visual:\(fingerprint)"
        }
        var hasher = Hasher()
        hasher.combine(perception.bundleID)
        hasher.combine(perception.windowTitle)
        hasher.combine(perception.nodeMap.count)
        for node in perception.nodeMap.values.sorted(by: { $0.id < $1.id }).prefix(400) {
            hasher.combine(node.id)
            hasher.combine(node.role)
            hasher.combine(node.title)
            hasher.combine(node.value)
            hasher.combine(node.identifier)
            hasher.combine(Int(node.frame.origin.x.rounded()))
            hasher.combine(Int(node.frame.origin.y.rounded()))
        }
        return "ax:\(hasher.finalize())"
    }

    /// Cheap pre/post-action identity for detecting app switches and popup
    /// windows. It intentionally ignores OpenDive's own non-activating panels.
    private func currentDesktopIdentity() async -> String {
        await MainActor.run {
            let app = NSWorkspace.shared.frontmostApplication
            var parts = ["front=\(app?.bundleIdentifier ?? ""):\(app?.localizedName ?? "")"]
            guard let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
            ) as? [[String: Any]] else {
                return parts.joined(separator: "|")
            }
            let own = ProcessInfo.processInfo.processIdentifier
            var added = 0
            for window in windows {
                guard added < 2 else { break }
                let pid = window[kCGWindowOwnerPID as String] as? pid_t ?? 0
                if pid == own { continue }
                let layer = window[kCGWindowLayer as String] as? Int ?? 0
                // Ignore status bar / dock / desktop layers, but keep normal
                // windows and higher-level popup panels/menus.
                if layer != 0 && layer < 100 { continue }
                let owner = window[kCGWindowOwnerName as String] as? String ?? ""
                if owner == "Dock" || owner == "Window Server" || owner == "SystemUIServer"
                    || owner == "控制中心"
                {
                    continue
                }
                let title = window[kCGWindowName as String] as? String ?? ""
                parts.append("\(layer):\(owner):\(title)")
                added += 1
            }
            return parts.joined(separator: "|")
        }
    }

    private func handleAction(
        _ action: AgentAction,
        intent: String,
        perception: PerceptionPayload,
        recordID: UUID
    ) async throws -> ActionHandlingResult {
        switch action {
        case .yield, .finish, .inspectScreen:
            return ActionHandlingResult(outcome: "由编排层处理", success: true)

        case .drawHint(let id, let x, let y, let label):
            let frame = resolveTargetFrame(
                id: id,
                x: x,
                y: y,
                perception: perception,
                fallbackToWindow: true
            ) ?? windowRect(perception)
            await overlay.showHint(at: frame, label: label, persistent: false)
            return ActionHandlingResult(outcome: "已在屏幕标注「\(label)」", success: true)

        case .drawCircle(let id, let x, let y, let width, let height, let color, let label):
            let targetRect: CGRect
            if let id, let node = perception.nodeMap[id],
               node.frame.width > 0, node.frame.height > 0
            {
                targetRect = node.frame
            } else if let x, let y {
                let center = resolveOverlayPoint(x: x, y: y, perception: perception)
                let w = CGFloat(width ?? 88)
                let h = CGFloat(height ?? 48)
                targetRect = CGRect(x: center.x - w * 0.5, y: center.y - h * 0.5, width: w, height: h)
            } else {
                targetRect = windowRect(perception)
            }
            let pts = OverlayInkEngine.handDrawnCirclePoints(around: targetRect, padding: 8)
            let stroke = OverlayInkStroke(
                points: pts,
                color: OverlayInkColor.parse(color),
                lineWidth: 4.0,
                style: .pen,
                label: label,
                labelAnchor: CGPoint(x: targetRect.midX, y: max(22, targetRect.minY - 22)),
                duration: 5.5,
                isUserAuthored: false
            )
            await overlay.addInkStrokes([stroke])
            return ActionHandlingResult(outcome: "已在屏幕圈出目标", success: true)

        case .drawArrow(let fx, let fy, let tx, let ty, let color, let label):
            let start = resolveOverlayPoint(x: fx, y: fy, perception: perception)
            let end = resolveOverlayPoint(x: tx, y: ty, perception: perception)
            let inkColor = OverlayInkColor.parse(color)
            let sets = OverlayInkEngine.arrowStrokePointSets(from: start, to: end)
            let strokes = sets.enumerated().map { index, pts in
                OverlayInkStroke(
                    points: pts,
                    color: inkColor,
                    lineWidth: 4.0,
                    style: .pen,
                    label: index == 0 ? label : nil,
                    labelAnchor: index == 0 ? CGPoint(x: start.x, y: max(22, start.y - 20)) : nil,
                    duration: 5.5,
                    isUserAuthored: false
                )
            }
            await overlay.addInkStrokes(strokes)
            return ActionHandlingResult(outcome: "已在屏幕绘制指示箭头", success: true)

        case .drawShape(let shape, let x, let y, let size, let color, let label):
            let center = resolveOverlayPoint(x: x, y: y, perception: perception)
            let dim = CGFloat(max(36, min(420, size ?? 120)))
            let inkColor = OverlayInkColor.parse(color)
            let sets = OverlayInkEngine.shapeStrokePointSets(
                shape: shape,
                center: center,
                size: CGSize(width: dim, height: dim)
            )
            let strokes = sets.enumerated().map { index, pts in
                OverlayInkStroke(
                    points: pts,
                    color: inkColor,
                    lineWidth: 4.5,
                    style: .pen,
                    label: index == 0 ? label : nil,
                    labelAnchor: index == 0 ? CGPoint(x: center.x, y: max(22, center.y - dim * 0.5 - 20)) : nil,
                    duration: 5.5,
                    isUserAuthored: false
                )
            }
            await overlay.addInkStrokes(strokes)
            return ActionHandlingResult(outcome: "已在屏幕绘制图形「\(shape)」", success: true)

        case .drawStroke(let points, let color, let width, let label):
            let resolved = resolveOverlayPoints(points, perception: perception)
            guard resolved.count >= 2 else {
                return ActionHandlingResult(outcome: "笔迹点数不足", success: false)
            }
            let stroke = OverlayInkStroke(
                points: resolved,
                color: OverlayInkColor.parse(color),
                lineWidth: CGFloat(max(2.0, min(18.0, width ?? 4.0))),
                style: .pen,
                label: label,
                duration: 5.5,
                isUserAuthored: false
            )
            await overlay.addInkStrokes([stroke])
            return ActionHandlingResult(outcome: "已在屏幕绘制笔迹（\(resolved.count) 点）", success: true)

        case .clearInk:
            await overlay.clearInk(userOnly: false)
            return ActionHandlingResult(outcome: "已清空屏幕标注笔迹", success: true)

        case .askConfirm(let message):
            let confirmed = await requestUserConfirmation(
                ConfirmationRequest(message: message, source: .model)
            )
            guard confirmed else { throw CancellationError() }
            return ActionHandlingResult(outcome: "用户已确认", success: true)

        case .speak(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return ActionHandlingResult(outcome: "空回答已忽略", success: false)
            }
            currentSpokenText = trimmed
            defer { currentSpokenText = nil }
            await overlay.showAssistantCaptionPersistent(trimmed)
            var outcome = "已显示回答"
            if voiceEnabled {
                do {
                    try await voice.speak(trimmed)
                } catch {
                    await log("语音反馈失败：\(error.localizedDescription)", .warning)
                    outcome = "已显示回答（语音播报失败）"
                }
            }
            await overlay.holdAssistantCaption(for: trimmed)
            return ActionHandlingResult(outcome: outcome, success: true)

        case .find(let query):
            guard let target = Self.resolveFindTarget(query: query, perception: perception) else {
                return ActionHandlingResult(
                    outcome: "未找到「\(query)」（AX 与 OCR 均无匹配）；请换更具体的关键词、使用当前编号，或在纯画布用 visual_click",
                    success: false
                )
            }
            let click = AgentAction.click(id: target.id, x: nil, y: nil)
            if mode == .dryRun {
                let annotated = await annotateDryRun(click, perception: perception)
                return ActionHandlingResult(
                    outcome: "find「\(query)」→ #\(target.id) [\(target.role)]「\(target.displayText)」；\(annotated.outcome)",
                    success: true
                )
            }
            let result = try await executeReal(click, intent: intent, perception: perception)
            return ActionHandlingResult(
                outcome: "find「\(query)」→ #\(target.id) [\(target.role)]「\(target.displayText)」；\(result.outcome)",
                success: result.success
            )

        case .click, .doubleClick, .rightClick, .type, .hotkey, .scroll,
             .dragPath, .focusApp, .visualClick, .openApp, .openUrl,
             .spotlightLaunch, .adjustVolume:
            if mode == .dryRun {
                return await annotateDryRun(action, perception: perception)
            }
            return try await executeReal(
                action,
                intent: intent,
                perception: perception
            )

        case .listWindows:
            return try await executeReal(action, intent: intent, perception: perception)
        }
    }

    /// Resolves a semantic target: AX nodes first, then Vision OCR synthetic
    /// targets. This is the host-side implementation of the `find` action.
    private static func resolveFindTarget(
        query: String,
        perception: PerceptionPayload
    ) -> AXElementSnapshot? {
        let needle = query
            .lowercased()
            .replacingOccurrences(of: "“", with: "")
            .replacingOccurrences(of: "”", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        let tokens = needle.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let all = perception.nodeMap.values.filter { $0.isInteractable || $0.role == "OCR" }
        let ax = all.filter { $0.role != "OCR" }
        let ocr = all.filter { $0.role == "OCR" }

        func bestMatch(in nodes: [AXElementSnapshot]) -> AXElementSnapshot? {
            var best: (AXElementSnapshot, Int)?
            for node in nodes {
                let haystack = [node.title, node.value, node.identifier, node.role, node.displayText]
                    .joined(separator: " ")
                    .lowercased()
                var score = 0
                if haystack == needle { score += 100 }
                if !node.displayText.isEmpty,
                   node.displayText.lowercased() == needle
                {
                    score += 80
                }
                if haystack.contains(needle) { score += 40 }
                if !tokens.isEmpty,
                   tokens.allSatisfy({ haystack.contains($0) })
                {
                    score += 20
                }
                if node.isEnabled { score += 2 }
                if node.frame.width * node.frame.height < 160_000 { score += 1 }
                guard score > 0 else { continue }
                if best == nil || score > best!.1 {
                    best = (node, score)
                }
            }
            return best?.0
        }

        return bestMatch(in: ax) ?? bestMatch(in: ocr)
    }

    private func executeReal(
        _ action: AgentAction,
        intent: String,
        perception: PerceptionPayload
    ) async throws -> ActionHandlingResult {
        var context = ExecutionContext(
            mode: mode,
            nodeMap: perception.nodeMap,
            frontmostBundleID: perception.bundleID.isEmpty ? nil : perception.bundleID,
            frontmostAppName: perception.appName,
            windowFrame: perception.resolvedCaptureFrame,
            allowBackgroundAX: true,
            bypassSafetyGuard: false
        )

        let safety = safetyGuard.evaluate(action: action, context: context)
        if case .requireConfirmation(let reason) = safety {
            let confirmed = await requestUserConfirmation(
                ConfirmationRequest(message: reason, source: .safetyGuard)
            )
            guard confirmed else { throw CancellationError() }
            context.bypassSafetyGuard = true
        }

        // Speed-first Drive/Background execution: fire immediately with zero
        // pre-click box or artificial sleep, then show a brief Apple-style ripple.
        let rippleFrame = clickAimFrame(for: action, perception: perception)
        try Task.checkCancellation()
        var outcome = try await executor.execute(action, context: context)
        if case .confirmationRequired(let reason) = outcome {
            let confirmed = await requestUserConfirmation(
                ConfirmationRequest(message: reason, source: .safetyGuard)
            )
            guard confirmed else { throw CancellationError() }
            context.bypassSafetyGuard = true
            outcome = try await executor.execute(action, context: context)
        }
        try Task.checkCancellation()

        if let rippleFrame {
            await overlay.showRipple(at: rippleFrame)
        }

        switch outcome {
        case .executed(let detail):
            await log("执行 \(action.shortDescription)：\(detail)", .action)
            return ActionHandlingResult(outcome: detail, success: true)
        case .skipped(let detail):
            await log("跳过 \(action.shortDescription)：\(detail)", .warning)
            return ActionHandlingResult(outcome: detail, success: false)
        case .confirmationRequired(let reason):
            throw OrchestratorError.confirmationUnavailable(reason)
        }
    }

    private func annotateDryRun(
        _ action: AgentAction,
        perception: PerceptionPayload
    ) async -> ActionHandlingResult {
        let frame: CGRect
        let label: String
        switch action {
        case .click(let id, let x, let y):
            frame = resolveTargetFrame(id: id, x: x, y: y, perception: perception, fallbackToWindow: true)
                ?? windowRect(perception)
            label = "仅标注：点击这里"
        case .doubleClick(let id, let x, let y):
            frame = resolveTargetFrame(id: id, x: x, y: y, perception: perception, fallbackToWindow: true)
                ?? windowRect(perception)
            label = "仅标注：双击这里"
        case .rightClick(let id, let x, let y):
            frame = resolveTargetFrame(id: id, x: x, y: y, perception: perception, fallbackToWindow: true)
                ?? windowRect(perception)
            label = "仅标注：右键点击这里"
        case .type(let text, _):
            frame = windowRect(perception)
            let preview = text.count > 18 ? String(text.prefix(18)) + "…" : text
            label = "仅标注：输入「\(preview)」"
        case .hotkey(let keys):
            frame = windowRect(perception)
            label = "仅标注：快捷键 \(keys.joined(separator: "+"))"
        case .scroll:
            frame = windowRect(perception)
            label = "仅标注：滚动页面"
        case .dragPath(let points, _):
            let resolved = resolveOverlayPoints(points, perception: perception)
            if resolved.count >= 2 {
                let preview = OverlayInkStroke(
                    points: resolved,
                    color: .red,
                    lineWidth: 4.0,
                    style: .pen,
                    label: "仅标注：拖拽路径",
                    duration: 5.0,
                    isUserAuthored: false
                )
                await overlay.addInkStrokes([preview])
            }
            await log("Dry-run 标注 \(action.shortDescription)", .info)
            return ActionHandlingResult(outcome: "Dry-run 仅标注拖拽路径", success: true)
        default:
            frame = windowRect(perception)
            label = "仅标注：\(action.shortDescription)"
        }
        let circlePts = OverlayInkEngine.handDrawnCirclePoints(around: frame, padding: 8)
        await overlay.addInkStrokes([
            OverlayInkStroke(
                points: circlePts,
                color: .red,
                lineWidth: 3.6,
                style: .pen,
                duration: 4.5,
                isUserAuthored: false
            ),
        ])
        await overlay.showHint(at: frame, label: label, persistent: true)
        await log("Dry-run 标注 \(action.shortDescription)", .info)
        return ActionHandlingResult(outcome: "Dry-run 仅标注", success: true)
    }

    private func resolveOverlayPoint(
        x: Double,
        y: Double,
        perception: PerceptionPayload
    ) -> CGPoint {
        let frame = windowRect(perception)
        if (0...1).contains(x), (0...1).contains(y), frame.width > 0, frame.height > 0 {
            return CGPoint(
                x: frame.minX + CGFloat(x) * frame.width,
                y: frame.minY + CGFloat(y) * frame.height
            )
        }
        return CGPoint(x: x, y: y)
    }

    private func resolveOverlayPoints(
        _ points: [ActionPoint],
        perception: PerceptionPayload
    ) -> [CGPoint] {
        let allNormalized = points.allSatisfy {
            $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y)
        }
        let frame = windowRect(perception)
        if allNormalized, frame.width > 0, frame.height > 0 {
            return points.map {
                CGPoint(
                    x: frame.minX + CGFloat($0.x) * frame.width,
                    y: frame.minY + CGFloat($0.y) * frame.height
                )
            }
        }
        return points
            .filter { $0.x.isFinite && $0.y.isFinite }
            .map { CGPoint(x: $0.x, y: $0.y) }
    }

    private func clickAimFrame(
        for action: AgentAction,
        perception: PerceptionPayload
    ) -> CGRect? {
        switch action {
        case .click(let id, let x, let y),
             .doubleClick(let id, let x, let y),
             .rightClick(let id, let x, let y):
            return resolveTargetFrame(
                id: id,
                x: x,
                y: y,
                perception: perception,
                fallbackToWindow: false
            )
        case .scroll(_, _, let x, let y):
            guard let x, let y else { return nil }
            return CGRect(x: x - 22, y: y - 22, width: 44, height: 44)
        case .visualClick(let x, let y):
            let frame = perception.resolvedCaptureFrame
            guard frame.width > 0, frame.height > 0 else { return nil }
            let point = CGPoint(
                x: frame.minX + CGFloat(x) * frame.width,
                y: frame.minY + CGFloat(y) * frame.height
            )
            return CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44)
        default:
            return nil
        }
    }

    private func resolveTargetFrame(
        id: Int?,
        x: Double?,
        y: Double?,
        perception: PerceptionPayload,
        fallbackToWindow: Bool
    ) -> CGRect? {
        if let id, let node = perception.nodeMap[id],
           node.frame.width > 0, node.frame.height > 0
        {
            return node.frame
        }
        if let x, let y, x.isFinite, y.isFinite {
            let point = resolveOverlayPoint(x: x, y: y, perception: perception)
            return CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44)
        }
        if fallbackToWindow {
            return windowRect(perception)
        }
        return nil
    }

    private func windowRect(_ perception: PerceptionPayload) -> CGRect {
        let frame = perception.resolvedCaptureFrame
        if frame.width > 0, frame.height > 0 {
            return frame
        }
        let union = perception.nodeMap.values.reduce(CGRect.null) { $0.union($1.frame) }
        if !union.isNull, union.width > 0, union.height > 0 {
            return union.insetBy(dx: -8, dy: -8)
        }
        return CGRect(x: 120, y: 120, width: 480, height: 320)
    }

    // MARK: - Confirmation gate

    private func requestUserConfirmation(_ request: ConfirmationRequest) async -> Bool {
        if confirmationContinuation != nil {
            return false
        }
        await setBargeInArmed(false)
        guard !Task.isCancelled else { return false }

        pendingConfirmationRequest = request
        hud.pendingConfirmation = request
        state = .waitingConfirm

        let allowed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            if Task.isCancelled {
                continuation.resume(returning: false)
                return
            }
            confirmationContinuation = continuation
            Task { await self.presentConfirmation(request) }
        }

        if allowed {
            if state == .waitingConfirm {
                state = .executing
            }
            await setBargeInArmed(true)
        }
        return allowed
    }

    private func presentConfirmation(_ request: ConfirmationRequest) async {
        guard pendingConfirmationRequest?.id == request.id, state == .waitingConfirm else {
            return
        }
        await overlay.showConfirmation(request)
        await publishHUD()
    }

    private func resolveConfirmation(_ confirmed: Bool) async {
        guard let continuation = confirmationContinuation else { return }
        confirmationContinuation = nil
        pendingConfirmationRequest = nil
        hud.pendingConfirmation = nil
        await overlay.hideConfirmation()
        await log(confirmed ? "用户确认继续" : "用户取消操作", .info)
        continuation.resume(returning: confirmed)
        await publishHUD()
    }

    // MARK: - Emergency signals

    private func handleEmergencySignal(_ signal: EmergencySignal) async {
        switch signal {
        case .emergencyStop:
            await log("全局急停：双击 Esc", .warning)
            let hadTask = activeTask != nil
            let resumeHint = voiceEnabled
                ? "已急停，修饰键已释放；继续说指令可继续"
                : "已急停，修饰键已释放；请先开启语音监听"
            await abortCurrentTask(
                nextState: .paused,
                statusMessage: resumeHint,
                clearTranscripts: false,
                stopReason: hadTask ? .emergencyStop : nil
            )
        case .humanTakeover:
            // Moving the pointer while OpenDive is idle, only listening, or
            // already paused is normal user activity and must not keep forcing
            // the session back into the paused state. Only an active inference
            // turn can be taken over from the user.
            let hasActiveTurn = state == .speculating
                || state == .executing
                || state == .waitingConfirm
                || generationTask != nil
            guard mode == .drive, hasActiveTurn else { return }
            await log("检测到物理鼠标抢占，AI 执行已暂停", .warning)
            let resumeHint = voiceEnabled
                ? "已交还控制权给用户；继续说指令可继续"
                : "已交还控制权给用户；请先开启语音监听"
            await abortCurrentTask(
                nextState: .paused,
                statusMessage: resumeHint,
                clearTranscripts: false,
                stopReason: .physicalMouseTakeover
            )
        }
    }

    // MARK: - Helpers

    private func setBargeInArmed(_ armed: Bool) async {
        guard bargeInArmed != armed else { return }
        bargeInArmed = armed
        await voice.setBargeInArmed(armed)
    }

    private func speakStatusQuietly(_ text: String) async {
        guard voiceEnabled else { return }
        // System notices are TTS, not user turns. Mark them while speaking so
        // any ASR echo is filtered instead of being remembered as a command.
        currentSpokenText = text
        defer { currentSpokenText = nil }
        do {
            try await voice.speak(text)
        } catch {
            await log("语音反馈失败：\(error.localizedDescription)", .warning)
        }
    }

    private func updateNoChangeStreak(after perception: PerceptionPayload) async {
        guard let screenState = await perceptionEngine.currentScreenState(),
              screenState.lastSampleAt != nil
        else {
            return
        }
        if screenState.isChanged {
            consecutiveNoChangeActions = 0
        } else {
            consecutiveNoChangeActions = min(consecutiveNoChangeActions + 1, 2)
        }
    }

    private func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
        let duration = start.duration(to: ContinuousClock.now)
        let seconds = Double(duration.components.seconds)
        let attoseconds = Double(duration.components.attoseconds) / 1_000_000_000_000_000_000
        return (seconds + attoseconds) * 1000
    }

    private func waitIfSoftPaused(taskID: UUID) async {
        while softPausedForSpeech && generationID == taskID && !Task.isCancelled {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if !softPausedForSpeech || generationID != taskID || Task.isCancelled {
                    continuation.resume()
                    return
                }
                softPauseWaiters.append(continuation)
            }
        }
    }

    private func resumeSoftPause() {
        softPauseAutoResumeTask?.cancel()
        softPauseAutoResumeTask = nil
        softPausedForSpeech = false
        let waiters = softPauseWaiters
        softPauseWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func scheduleSoftPauseAutoResume(afterMilliseconds ms: Int) {
        softPauseAutoResumeTask?.cancel()
        softPauseAutoResumeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(ms))
            guard !Task.isCancelled else { return }
            await self?.resumeSoftPause()
        }
    }

    private func scheduleDuckingAutoRestore(afterMilliseconds ms: Int) {
        duckingRestoreTask?.cancel()
        duckingRestoreTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(ms))
            guard !Task.isCancelled, let self else { return }
            await self.voice.setPlaybackDucking(false)
        }
    }

    private func cancelDuckingAutoRestore() {
        duckingRestoreTask?.cancel()
        duckingRestoreTask = nil
    }

    private func waitForSpeculativeCommitIfNeeded(taskID: UUID) async -> Bool {
        guard let task = activeTask, task.id == taskID else { return false }
        if !task.speculativeStart || speculativeCommittedIDs.contains(taskID) {
            return true
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            guard let latest = activeTask, latest.id == taskID, !Task.isCancelled else {
                continuation.resume(returning: false)
                return
            }
            if !latest.speculativeStart || speculativeCommittedIDs.contains(taskID) {
                continuation.resume(returning: true)
                return
            }
            speculativeCommitWaiters[taskID, default: []].append(continuation)
        }
    }

    private func commitSpeculativeTask(id: UUID) {
        speculativeCommittedIDs.insert(id)
        if let waiters = speculativeCommitWaiters.removeValue(forKey: id) {
            for waiter in waiters {
                waiter.resume(returning: true)
            }
        }
    }

    private func rejectAllSpeculativeWaiters() {
        let all = speculativeCommitWaiters
        speculativeCommitWaiters.removeAll()
        speculativeCommittedIDs.removeAll()
        for (_, waiters) in all {
            for waiter in waiters {
                waiter.resume(returning: false)
            }
        }
    }

    private func publishHUD() async {
        hud.mode = mode
        hud.state = state
        hud.isListening = voiceEnabled && !voiceSleeping
        hud.pendingConfirmation = pendingConfirmationRequest
        let snapshot = hud
        await overlay.updateHUD(snapshot)
        await onHUD(snapshot)
    }

    private func log(_ message: String, _ level: AppLogEntry.Level) async {
        await onLog(message, level)
    }
}

public enum OrchestratorError: Error, LocalizedError, Equatable, Sendable {
    case confirmationUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .confirmationUnavailable(let reason):
            return "确认流程不可用：\(reason)"
        }
    }
}
