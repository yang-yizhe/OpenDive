import AppKit
import Combine
import Foundation

/// UI-facing application model. It owns non-UI infrastructure and publishes
/// orchestrator state for the menu bar, onboarding, overlay and diagnostics.
@MainActor
public final class AppModel: ObservableObject {
    public static let shared = AppModel()

    public let settings: SettingsStore
    public let keychain: KeychainManager
    public let permissions: PermissionManager
    public let telemetry: TelemetryTracker
    public let connectionTester: ConnectionTester
    public let voiceModelDownloader: VoiceModelDownloader

    @Published public private(set) var hud: HUDState
    @Published public private(set) var telemetrySnapshot: TelemetrySnapshot
    @Published public private(set) var logs: [AppLogEntry] = []
    @Published public private(set) var isBootstrapped = false
    @Published public private(set) var listeningEnabled = false
    @Published public private(set) var lastConnectionResult: ConnectionTestResult?
    @Published public private(set) var voiceModelsReady = false
    @Published public private(set) var isPreviewingVoice = false
    @Published public private(set) var voicePreviewStatus: String?
    public private(set) var orchestrator: OrchestratorActor?

    private var telemetryRefreshTask: Task<Void, Never>?
    private var liveRuntime: LiveRuntimeBox?
    private var orchestratorOverlay: DesktopOverlayManager?
    private var orchestratorVoice: FluidAudioReflexEngine?
    private let systemSpeechPreview = SystemSpeechPlaybackService()
    private var wakeShortcutMonitor: GlobalWakeShortcutMonitor?
    private var annotationShortcutMonitor: GlobalWakeShortcutMonitor?
    private var runtimeSwitchTask: Task<Void, Never>?
    private var runtimeRestartPending = false
    private var isWakingLiveRuntime = false
    private var settingsCancellables = Set<AnyCancellable>()

    public init(
        settings: SettingsStore = .shared,
        keychain: KeychainManager = .shared,
        permissions: PermissionManager? = nil,
        telemetry: TelemetryTracker? = nil,
        connectionTester: ConnectionTester = ConnectionTester(),
        voiceModelDownloader: VoiceModelDownloader = VoiceModelDownloader()
    ) {
        self.settings = settings
        self.keychain = keychain
        self.permissions = permissions ?? PermissionManager()
        self.telemetry = telemetry ?? TelemetryTracker(pricing: settings.pricing)
        self.connectionTester = connectionTester
        self.voiceModelDownloader = voiceModelDownloader
        self.hud = HUDState(mode: settings.executionMode, statusMessage: "等待开始")
        self.telemetrySnapshot = TelemetrySnapshot(records: [])
        settings.$wakeShortcut
            .dropFirst()
            .sink { [weak self] shortcut in
                Task { @MainActor [weak self] in
                    self?.wakeShortcutMonitor?.update(shortcut: shortcut)
                }
            }
            .store(in: &settingsCancellables)
        settings.$brainProvider
            .dropFirst()
            .sink { [weak self] _ in
                self?.scheduleRuntimeRestart()
            }
            .store(in: &settingsCancellables)
        settings.$voiceReplyEnabled
            .sink { [weak self] enabled in
                Task { @MainActor [weak self] in
                    self?.orchestratorOverlay?.setVoiceReplyEnabled(enabled)
                    (self?.liveRuntime?.overlay as? DesktopOverlayManager)?.setVoiceReplyEnabled(enabled)
                }
            }
            .store(in: &settingsCancellables)
    }

    public var menuBarSymbol: String {
        switch hud.state {
        case .executing, .speculating: return "sparkles"
        case .listening: return "waveform"
        case .waitingConfirm: return "exclamationmark.bubble.fill"
        case .idle, .paused: return "waveform.slash"
        }
    }

    public func bootstrap() async {
        guard !isBootstrapped else { return }
        ActiveApplicationHistory.shared.start()
        isBootstrapped = true
        permissions.refresh()
        await telemetry.updatePricing(settings.pricing)
        await refreshVoiceModelStatus()
        // Smart Turn is small and can be prefetched in the background; voice
        // start also calls ensureDownloaded so the cascade never depends on
        // this task having finished.
        Task.detached(priority: .utility) {
            try? await SmartTurnModel.ensureDownloaded()
        }
        hud.mode = settings.executionMode
        await refreshTelemetry()
        log("OpenDive 已启动，当前模式：\(settings.executionMode.title)", level: .info)
        log("权限状态：麦克风 \(permissions.microphoneGranted ? "✓" : "✗")，辅助功能 \(permissions.accessibilityGranted ? "✓" : "✗")，录屏 \(permissions.screenRecordingGranted ? "✓" : "✗")")
        startTelemetryPolling()
        let wake = GlobalWakeShortcutMonitor()
        wake.onTrigger = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.toggleListeningFromShortcut()
            }
        }
        wake.start(shortcut: settings.wakeShortcut)
        wakeShortcutMonitor = wake
        let annotate = GlobalWakeShortcutMonitor()
        annotate.onTrigger = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.toggleAnnotationMode()
            }
        }
        annotate.start(shortcut: "option+d")
        annotationShortcutMonitor = annotate
        await startSelectedRuntime()
    }

    public func setMode(_ mode: ExecutionMode) {
        guard settings.executionMode != mode else { return }
        settings.setExecutionMode(mode)
        hud.mode = mode
        if mode != .drive && hud.state == .executing {
            hud.statusMessage = "已切换到 \(mode.title) 模式"
        }
        log("运行模式切换为 \(mode.title)（\(mode.chineseTitle)）", level: .info)
        Task {
            if let liveRuntime = self.liveRuntime {
                await liveRuntime.setMode(mode)
            } else {
                await orchestrator?.setMode(mode)
            }
        }
    }

    public func setBrainProvider(_ provider: BrainProvider) {
        guard settings.brainProvider != provider else { return }
        settings.brainProvider = provider
    }

    public func applyHUD(_ newHUD: HUDState) {
        hud = newHUD
        listeningEnabled = newHUD.isListening
    }

    public func toggleListening() {
        if listeningEnabled {
            listeningEnabled = false
            hud.isListening = false
            hud.statusMessage = "正在暂停语音监听…"
            Task {
                if let liveRuntime = self.liveRuntime {
                    await liveRuntime.stop()
                    self.liveRuntime = nil
                } else {
                    try? await orchestrator?.setVoiceEnabled(false)
                }
            }
            return
        }

        permissions.refresh()
        guard permissions.allGranted else {
            log("需要完成三项系统授权后才能开启语音监听", level: .warning)
            AppWindowManager.shared.showOnboarding(model: self)
            return
        }
        if !wantsLiveRuntime, !voiceModelsReady {
            log("语音模型尚未下载完成", level: .warning)
            AppWindowManager.shared.showVoiceModels(model: self)
            return
        }

        if !wantsLiveRuntime {
            listeningEnabled = true
            hud.isListening = true
            hud.statusMessage = "正在启动语音监听…"
        }
        Task {
            do {
                if wantsLiveRuntime {
                    if let liveRuntime = self.liveRuntime {
                        try await liveRuntime.wake()
                    } else {
                        await self.startSelectedRuntime()
                    }
                    if self.liveRuntime == nil, self.settings.brainProvider == .geminiLive {
                        self.listeningEnabled = false
                        self.hud.isListening = false
                    }
                } else {
                    if orchestrator == nil {
                        await bootstrapOrchestrator()
                    }
                    try await orchestrator?.setVoiceEnabled(true)
                }
            } catch {
                listeningEnabled = false
                hud.isListening = false
                hud.lastError = error.localizedDescription
                hud.statusMessage = "语音监听启动失败"
                log("语音监听启动失败：\(error.localizedDescription)", level: .error)
            }
        }
    }

    public func stopEverything() {
        hud.statusMessage = "正在停止当前任务…"
        Task {
            if let liveRuntime = self.liveRuntime {
                await liveRuntime.hardStopAll(message: "已停止当前实时任务")
            } else {
                await orchestrator?.requestStop()
            }
        }
    }

    /// Confirmation controls live in both the expanded Dynamic Island and the
    /// menu bar panel.
    public func respondToConfirmation(_ confirmed: Bool) {
        Task {
            await orchestrator?.respondToConfirmation(confirmed)
        }
    }

    /// Submits a typed command from the expanded Dynamic Island input field.
    public func submitTextCommand(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task {
            if orchestrator == nil && !wantsLiveRuntime {
                await bootstrapOrchestrator()
            }
            await orchestrator?.submitTextCommand(trimmed)
        }
    }

    /// Toggles AI spoken voice replies (captions always stay visible).
    public func toggleVoiceReply() {
        settings.voiceReplyEnabled.toggle()
        log(settings.voiceReplyEnabled ? "已开启 AI 语音回复" : "已静音 AI 语音回复（仅保留文字字幕）", level: .info)
    }

    /// Toggles fullscreen interactive screen annotation mode (`⌥D`).
    public func toggleAnnotationMode() async {
        if let orchestrator {
            let enabled = await orchestrator.toggleAnnotationMode()
            log(enabled ? "已进入屏幕批注模式（⌥D / Esc 退出，画圈后直接说话）" : "已退出屏幕批注模式", level: .info)
            return
        }
        if let overlay = liveRuntime?.overlay {
            let current = await overlay.isAnnotationModeEnabled()
            await overlay.setAnnotationMode(!current)
            log(!current ? "已进入屏幕批注模式（⌥D / Esc 退出）" : "已退出屏幕批注模式", level: .info)
        }
    }

    /// Auditions the currently selected TTS engine and voice pack.
    public func previewVoiceReply() {
        let sample: String
        switch settings.replyLanguage {
        case .english:
            sample = "Hi, I am OpenDive. Tell me what you would like to do next."
        case .chinese, .automatic:
            sample = "你好，我是 OpenDive。随时告诉我你需要处理什么。"
        }
        let prefs = TTSPreferences(
            enabled: true,
            engine: settings.ttsEngine,
            kokoroVoiceID: settings.kokoroVoiceID,
            systemVoiceIdentifier: settings.systemVoiceIdentifier,
            speechRate: settings.ttsSpeechRate
        )
        isPreviewingVoice = true
        voicePreviewStatus = prefs.engine == .kokoro ? "正在加载音色并合成…" : "正在播放系统语音…"
        Task { [weak self] in
            guard let self else { return }
            switch prefs.engine {
            case .system:
                self.systemSpeechPreview.stop()
                self.systemSpeechPreview.speak(
                    text: sample,
                    voiceIdentifier: prefs.systemVoiceIdentifier,
                    speedMultiplier: prefs.speechRate
                ) { [weak self] in
                    Task { @MainActor in
                        self?.isPreviewingVoice = false
                        self?.voicePreviewStatus = nil
                    }
                }
            case .kokoro:
                let engine = self.orchestratorVoice ?? FluidAudioReflexEngine()
                do {
                    try await engine.previewSpeak(sample, preferences: prefs)
                    self.isPreviewingVoice = false
                    self.voicePreviewStatus = nil
                } catch {
                    self.isPreviewingVoice = false
                    self.voicePreviewStatus = "试听失败：\(error.localizedDescription)"
                    self.log("试听 Kokoro 语音失败：\(error.localizedDescription)", level: .warning)
                }
            }
        }
    }

    /// Bidirectional global shortcut handler: toggles voice listening ON or OFF.
    public func toggleListeningFromShortcut() async {
        if wantsLiveRuntime {
            if let liveRuntime, liveRuntime.session.isRunning, !liveRuntime.session.isSuspended {
                toggleListening()
                log("快捷键已暂停实时语音监听", level: .info)
            } else {
                toggleListening()
                log("快捷键已开启实时语音监听", level: .info)
            }
            return
        }
        let wasListening = listeningEnabled
        toggleListening()
        log(wasListening ? "快捷键已暂停语音监听" : "快捷键已开启语音监听", level: .info)
    }

    /// Shows a sample answer in the same caption surface used by the model.
    public func previewAssistantCaption() {
        let sample: String
        switch settings.replyLanguage {
        case .english:
            sample = "I can see your screen. What would you like me to do?"
        case .chinese, .automatic:
            sample = "可以，我能看到当前窗口。"
        }
        Task {
            if let liveRuntime = self.liveRuntime {
                await liveRuntime.previewCaption(sample)
            } else {
                await orchestrator?.previewAssistantCaption(sample)
            }
        }
    }

    public func completeOnboarding() {
        settings.hasCompletedOnboarding = true
        log("权限引导已完成", level: .info)
    }

    public func refreshVoiceModelStatus() async {
        let statuses = await voiceModelDownloader.statuses()
        voiceModelsReady = !statuses.isEmpty && statuses.allSatisfy(\.isCached)
    }

    public func currentBrainConfiguration() throws -> BrainConfiguration {
        let key = try keychain.loadAPIKey(for: settings.providerPreset.rawValue)
        return try settings.makeBrainConfiguration(apiKey: key).validated()
    }

    public func testConnection() async -> ConnectionTestResult {
        let result: ConnectionTestResult
        do {
            let configuration = try currentBrainConfiguration()
            result = await connectionTester.test(configuration: configuration)
        } catch {
            result = ConnectionTestResult(
                success: false,
                ttftMs: nil,
                message: error.localizedDescription,
                model: settings.modelID,
                provider: settings.providerPreset
            )
        }
        lastConnectionResult = result
        log(result.message, level: result.success ? .info : .error)
        return result
    }

    public func refreshTelemetry() async {
        let snapshot = await telemetry.snapshot()
        telemetrySnapshot = snapshot
    }

    public func startTelemetryPolling() {
        guard telemetryRefreshTask == nil else { return }
        telemetryRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshTelemetry()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    public func stopTelemetryPolling() {
        telemetryRefreshTask?.cancel()
        telemetryRefreshTask = nil
    }

    public func log(_ message: String, level: AppLogEntry.Level = .info) {
        let entry = AppLogEntry(level: level, message: message)
        logs.insert(entry, at: 0)
        if logs.count > 300 {
            logs.removeLast(logs.count - 300)
        }
    }

    public func shutdown() {
        shutdownForTermination()
    }

    /// AppKit calls these paths synchronously from `applicationShouldTerminate`
    /// (while the main actor is blocked inside a nested terminate loop), so no
    /// MainActor Task can complete here; perform the synchronous shutdown via
    /// the nonisolated PID registry; the OS closes sockets and microphones.
    public func shutdownForTermination() {
        stopTelemetryPolling()
        wakeShortcutMonitor?.stop()
        wakeShortcutMonitor = nil
        annotationShortcutMonitor?.stop()
        annotationShortcutMonitor = nil
        runtimeSwitchTask?.cancel()
        runtimeSwitchTask = nil
        orchestrator = nil
        orchestratorOverlay = nil
        orchestratorVoice = nil
        liveRuntime = nil
    }

    /// Gracefully releases microphones, WebSockets, overlay windows and the
    /// audio/network resources before AppKit replies to termination.
    public func shutdownAsync() async {
        stopTelemetryPolling()
        wakeShortcutMonitor?.stop()
        wakeShortcutMonitor = nil
        annotationShortcutMonitor?.stop()
        annotationShortcutMonitor = nil
        runtimeSwitchTask?.cancel()
        runtimeSwitchTask = nil
        let orchestrator = self.orchestrator
        let liveRuntime = self.liveRuntime
        self.orchestrator = nil
        self.orchestratorOverlay = nil
        self.orchestratorVoice = nil
        self.liveRuntime = nil
        systemSpeechPreview.stop()
        await orchestrator?.stop()
        await liveRuntime?.stop()
    }

    private var wantsLiveRuntime: Bool {
        settings.brainProvider == .geminiLive
    }

    private func scheduleRuntimeRestart() {
        guard isBootstrapped else { return }
        if isSwitchingRuntime {
            runtimeRestartPending = true
            return
        }
        runtimeSwitchTask?.cancel()
        runtimeSwitchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            await self?.restartRuntimeForEngineChange()
        }
    }

    private var isSwitchingRuntime = false

    private func restartRuntimeForEngineChange() async {
        guard !isSwitchingRuntime else { return }
        isSwitchingRuntime = true
        let shouldContinueListening = listeningEnabled || liveRuntime != nil
        if let orchestrator {
            await orchestrator.stop()
            self.orchestrator = nil
        }
        if let liveRuntime {
            await liveRuntime.stop()
            self.liveRuntime = nil
        }
        listeningEnabled = false
        hud.isListening = false
        await startSelectedRuntime()
        if !wantsLiveRuntime, shouldContinueListening, voiceModelsReady {
            try? await orchestrator?.setVoiceEnabled(true)
        }
        isSwitchingRuntime = false
        if runtimeRestartPending {
            runtimeRestartPending = false
            scheduleRuntimeRestart()
        }
    }

    private func startSelectedRuntime() async {
        if settings.brainProvider == .geminiLive {
            await bootstrapGeminiLive()
            return
        }
        await bootstrapOrchestrator()
    }

    private func makeLivePerception() -> HybridPerceptionEngine {
        let monitor = ScreenCaptureDiffMonitor(
            configuration: .init(
                maxScreenshotDimension: 1_280,
                jpegQuality: 0.65
            )
        )
        return HybridPerceptionEngine(
            extractor: AXTreeExtractor(),
            screenMonitor: monitor,
            privacyPolicyProvider: { [settings] in
                await MainActor.run { settings.privacyPolicy }
            },
            frontmostAppProvider: {
                await MainActor.run { ActiveApplicationHistory.shared.targetForPerception() }
            }
        )
    }

    private func makeLiveOverlay() -> DesktopOverlayManager {
        DesktopOverlayManager(
            captionPositionProvider: { [settings] in settings.captionPosition },
            islandDisplayModeProvider: { [settings] in settings.islandDisplayMode },
            pinnedScreenDisplayIDProvider: { [settings] in settings.pinnedScreenDisplayID },
            onIslandDisplayModeChange: { [settings] mode in
                settings.islandDisplayMode = mode
            },
            onPinnedScreenChange: { [settings] displayID in
                settings.pinnedScreenDisplayID = displayID
            }
        )
    }

    private func bootstrapGeminiLive() async {
        guard liveRuntime == nil else { return }
        let key = loadGeminiAPIKey()
        guard !key.isEmpty else {
            hud.state = .paused
            hud.isListening = false
            hud.statusMessage = "请先在设置中配置 Gemini API Key"
            log("Gemini Live 未启动：缺少 API Key", level: .warning)
            return
        }
        let configuration = GeminiLiveConfiguration(
            apiKey: key,
            modelID: settings.effectiveGeminiModelID,
            baseURL: settings.geminiBaseURL,
            thinkingLevel: settings.geminiThinkingLevel,
            systemInstruction: LivePrompts.geminiSystemInstruction,
            tools: LiveToolCatalog.desktopTools(),
            idleDisconnectMinutes: settings.geminiIdleDisconnectMinutes
        )
        let perception = makeLivePerception()
        let executor = ActionExecutor()
        let overlay = makeLiveOverlay()
        let emergency = EmergencyStopMonitor()
        let onHUD: @Sendable (HUDState) async -> Void = { [weak self] newHUD in
            await MainActor.run { self?.applyHUD(newHUD) }
        }
        let onLog: @Sendable (String, AppLogEntry.Level) async -> Void = { [weak self] message, level in
            await MainActor.run { self?.log(message, level: level) }
        }
        let brain = GeminiLiveBrain(
            configuration: configuration,
            executor: executor,
            perception: perception,
            overlay: overlay,
            safetyGuard: LocalSafetyGuard(),
            emergencyMonitor: emergency,
            telemetry: telemetry,
            mode: settings.executionMode,
            onHUD: onHUD,
            onLog: onLog
        )
        let box = LiveRuntimeBox(gemini: brain, overlay: overlay)
        self.liveRuntime = box
        overlay.setVoiceReplyEnabled(settings.voiceReplyEnabled)
        overlay.setCallbacks(OverlayCallbacks(
            onModeChange: { [weak self] newMode in
                self?.setMode(newMode)
            },
            onStop: { [weak self] in
                Task { await self?.liveRuntime?.hardStopAll(message: "已停止当前实时任务") }
            },
            onConfirm: {},
            onCancel: {},
            onWake: { [weak self] in
                Task { await self?.wakeLiveRuntimeIfSleeping() }
            },
            onToggleVoiceReply: { [weak self] in
                self?.toggleVoiceReply()
            },
            onToggleAnnotation: { [weak self] in
                Task { await self?.toggleAnnotationMode() }
            }
        ))
        await brain.start()
        log("已启动 Gemini Live（模型 \(settings.effectiveGeminiModelID)）", level: .info)
    }

    private func wakeLiveRuntimeIfSleeping() async {
        if let liveRuntime {
            guard !isWakingLiveRuntime else { return }
            if liveRuntime.session.isSuspended || !liveRuntime.session.isRunning {
                isWakingLiveRuntime = true
                defer { isWakingLiveRuntime = false }
                do {
                    try await liveRuntime.wake()
                    log("已唤醒 \(liveRuntime.engineName)", level: .info)
                } catch {
                    log("唤醒 \(liveRuntime.engineName) 失败：\(error.localizedDescription)", level: .error)
                }
            }
            return
        }
        guard let orchestrator, !isWakingLiveRuntime else { return }
        guard permissions.allGranted else {
            log("需要完成三项系统授权后才能唤醒语音监听", level: .warning)
            AppWindowManager.shared.showOnboarding(model: self)
            return
        }
        guard voiceModelsReady else {
            log("语音模型尚未下载完成", level: .warning)
            AppWindowManager.shared.showVoiceModels(model: self)
            return
        }
        isWakingLiveRuntime = true
        defer { isWakingLiveRuntime = false }
        do {
            try await orchestrator.setVoiceEnabled(true)
            log("已唤醒语音监听", level: .info)
        } catch {
            log("唤醒语音监听失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - Gemini BYOK helpers

    public func loadGeminiAPIKey() -> String {
        (try? keychain.loadAPIKey(for: SettingsStore.geminiKeychainAccount)) ?? ""
    }

    public func saveGeminiAPIKey(_ raw: String) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try keychain.deleteAPIKey(for: SettingsStore.geminiKeychainAccount)
        } else {
            try keychain.saveAPIKey(trimmed, for: SettingsStore.geminiKeychainAccount)
        }
    }

    public func testGeminiLiveHandshake() async -> GeminiHandshakeResult {
        let key = loadGeminiAPIKey()
        guard !key.isEmpty else {
            return GeminiHandshakeResult(success: false, latencyMs: nil, message: "请先保存 Gemini API Key")
        }
        let configuration = GeminiLiveConfiguration(
            apiKey: key,
            modelID: settings.effectiveGeminiModelID,
            baseURL: settings.geminiBaseURL,
            thinkingLevel: settings.geminiThinkingLevel,
            systemInstruction: LivePrompts.geminiSystemInstruction,
            tools: LiveToolCatalog.desktopTools(),
            idleDisconnectMinutes: settings.geminiIdleDisconnectMinutes
        )
        do {
            let ms = try await GeminiLiveBrain.testHandshake(configuration: configuration)
            log("Gemini Live WebSocket 握手成功：\(Int(ms.rounded())) ms", level: .info)
            return GeminiHandshakeResult(
                success: true,
                latencyMs: ms,
                message: "握手成功，已收到 setupComplete"
            )
        } catch {
            log("Gemini Live 握手失败：\(error.localizedDescription)", level: .error)
            return GeminiHandshakeResult(
                success: false,
                latencyMs: nil,
                message: error.localizedDescription
            )
        }
    }

    private func bootstrapOrchestrator() async {
        guard orchestrator == nil else { return }
        let settings = self.settings
        let keychain = self.keychain
        let telemetry = self.telemetry

        let brain: DeepSeekStreamBrain
        do {
            brain = try DeepSeekStreamBrain(
                configurationProvider: {
                    let key = try await MainActor.run {
                        try keychain.loadAPIKey(for: settings.providerPreset.rawValue)
                    }
                    return try await MainActor.run {
                        try settings.makeBrainConfiguration(apiKey: key).validated()
                    }
                },
                telemetry: telemetry
            )
        } catch {
            log("推理层初始化失败：\(error.localizedDescription)", level: .error)
            return
        }

        let perception = HybridPerceptionEngine(
            extractor: AXTreeExtractor(),
            privacyPolicyProvider: { [settings] in
                await MainActor.run { settings.privacyPolicy }
            },
            frontmostAppProvider: {
                await MainActor.run { ActiveApplicationHistory.shared.targetForPerception() }
            }
        )
        let voice = FluidAudioReflexEngine(
            ttsPreferencesProvider: { [settings] in
                await MainActor.run { settings.ttsPreferences }
            },
            asrConfigurationProvider: { [settings, keychain] in
                await MainActor.run {
                    let key = try? keychain.loadAPIKey(for: settings.providerPreset.rawValue)
                    return ASRConfiguration(
                        baseURL: settings.baseURL,
                        apiKey: key,
                        preferCloudASR: true
                    )
                }
            }
        )
        let executor = ActionExecutor()
        let overlay = DesktopOverlayManager(
            captionPositionProvider: { [settings] in settings.captionPosition },
            islandDisplayModeProvider: { [settings] in settings.islandDisplayMode },
            pinnedScreenDisplayIDProvider: { [settings] in settings.pinnedScreenDisplayID },
            onIslandDisplayModeChange: { [settings] mode in
                settings.islandDisplayMode = mode
            },
            onPinnedScreenChange: { [settings] displayID in
                settings.pinnedScreenDisplayID = displayID
            }
        )
        overlay.setVoiceReplyEnabled(settings.voiceReplyEnabled)
        self.orchestratorOverlay = overlay
        self.orchestratorVoice = voice
        let emergencyMonitor = EmergencyStopMonitor()
        let metadataProvider: @Sendable () async -> BrainMetadata = { [settings] in
            await MainActor.run {
                BrainMetadata(
                    provider: settings.providerPreset.displayName,
                    model: settings.modelID
                )
            }
        }
        let onHUD: @Sendable (HUDState) async -> Void = { [weak self] newHUD in
            await MainActor.run {
                self?.applyHUD(newHUD)
            }
        }
        let onLog: @Sendable (String, AppLogEntry.Level) async -> Void = { [weak self] message, level in
            await MainActor.run {
                self?.log(message, level: level)
            }
        }

        let orchestrator = OrchestratorActor(
            mode: settings.executionMode,
            perception: perception,
            brain: brain,
            voice: voice,
            executor: executor,
            overlay: overlay,
            safetyGuard: LocalSafetyGuard(),
            emergencyMonitor: emergencyMonitor,
            telemetry: telemetry,
            brainMetadataProvider: metadataProvider,
            voiceSteeringModeProvider: { [settings] in
                await MainActor.run { settings.voiceSteeringMode }
            },
            onHUD: onHUD,
            onLog: onLog
        )
        overlay.setCallbacks(OverlayCallbacks(
            onModeChange: { [weak self] newMode in
                self?.setMode(newMode)
            },
            onStop: { [weak self] in
                Task { await self?.orchestrator?.requestStop() }
            },
            onConfirm: { [weak self] in
                Task { await self?.orchestrator?.respondToConfirmation(true) }
            },
            onCancel: { [weak self] in
                Task { await self?.orchestrator?.respondToConfirmation(false) }
            },
            onWake: { [weak self] in
                Task { await self?.wakeLiveRuntimeIfSleeping() }
            },
            onSubmitText: { [weak self] text in
                self?.submitTextCommand(text)
            },
            onToggleVoiceReply: { [weak self] in
                self?.toggleVoiceReply()
            },
            onToggleAnnotation: { [weak self] in
                Task { await self?.toggleAnnotationMode() }
            }
        ))
        overlay.onAnnotationModeChanged = { [weak emergencyMonitor] enabled in
            Task { await emergencyMonitor?.setAnnotating(enabled) }
        }
        self.orchestrator = orchestrator
        await orchestrator.start()
        await refreshVoiceModelStatus()

        // Preload voice CoreML models (VAD/VQE/SmartTurn/Kokoro), installed
        // app index, and API TLS connection in the background right after
        // launch so the very first command has zero cold-start lag.
        let baseURL = settings.baseURL
        Task.detached(priority: .utility) {
            _ = await ApplicationCatalog.shared.allEntries()
        }
        Task.detached(priority: .utility) {
            guard let url = URL(string: baseURL) else { return }
            var request = URLRequest(url: url)
            request.httpMethod = "HEAD"
            request.timeoutInterval = 3.0
            _ = try? await URLSession.shared.data(for: request)
        }
        Task.detached(priority: .utility) {
            try? await SmartTurnModel.ensureDownloaded()
            await voice.prewarm()
        }
    }
}
