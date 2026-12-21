import AVFoundation
import CoreML
import FluidAudio
import Foundation

/// Full-duplex FluidAudio voice reflex engine on Apple Silicon:
///
/// AVAudioEngine (VoiceProcessingIO hardware AEC) → LocalVQE (software AEC/NS) →
/// 16 ms energy barge-in gate (reversible ducking) + Silero VAD (256 ms chunks) →
/// Paraformer-large-zh (int8 ANE) real-time streaming partial & final ASR →
/// Smart Turn v3.2 causal endpointing → optional Kokoro TTS (OFF by default).
public actor FluidAudioReflexEngine: VoiceReflexProtocol {
    public nonisolated let events: AsyncStream<VoiceEvent>

    private let eventContinuation: AsyncStream<VoiceEvent>.Continuation
    private let configuration: VoicePipelineConfiguration
    private let locator: VoiceModelLocator
    private let audioConverter = AudioConverter(sampleRate: 16_000)
    private let referenceQueue = ReferenceSampleQueue()
    private let playback: TTSPlaybackService
    private let ttsPreferencesProvider: @Sendable () async -> TTSPreferences
    private let asrConfigurationProvider: @Sendable () async -> ASRConfiguration
    private var systemSpeech: SystemSpeechPlaybackService?
    private var vadSegmentation: VadSegmentationConfig
    private var smartTurn: SmartTurnModel?
    private var smartTurnPendingEnd = false
    private var smartTurnSilenceSamples = 0
    private var smartTurnLastCheckSamples = 0
    private let partialMinimumSamples = 8_000

    private var captureEngine: AVAudioEngine?
    private var audioContinuation: AsyncStream<CapturedAudioChunk>.Continuation?
    private var audioTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private var paraformerLoadTask: Task<Void, Never>?
    private var isRunning = false
    private var captureActive = false
    private var hardwareAECEnabled = false

    private var vad: VadManager?
    private var vadState: VadStreamState = .initial()
    private var vqeStream: LocalVqeStream?
    private var aecAvailable = false
    private var paraformer: ParaformerManager?
    private var kokoro: KokoroAneManager?

    private var bargeInArmed = false
    private var bargeInGate: BargeInGate
    private var speaking = false
    private var speechGeneration = 0
    private var speechStreamingTask: Task<Void, Never>?
    private var chunkPlaybackContinuation: CheckedContinuation<Void, Never>?
    private var ttsUsesReference = false

    private var pendingMic16: [Float] = []
    private var pendingReference16: [Float] = []
    private var bargeCarry: [Float] = []
    private var vadBuffer: [Float] = []
    private var preRoll: [Float] = []
    private var utterance: [Float] = []
    private var utteranceActive = false
    private var utteranceGeneration = 0
    private var lastPartialAt: ContinuousClock.Instant?
    private var lastPartialText = ""
    private var partialTask: Task<Void, Never>?

    public init(
        configuration: VoicePipelineConfiguration = VoicePipelineConfiguration(),
        locator: VoiceModelLocator = .live,
        ttsPreferencesProvider: @escaping @Sendable () async -> TTSPreferences = { .default },
        asrConfigurationProvider: @escaping @Sendable () async -> ASRConfiguration = { .disabled }
    ) {
        let (stream, continuation) = AsyncStream<VoiceEvent>.makeStream()
        self.events = stream
        self.eventContinuation = continuation
        self.playback = TTSPlaybackService(onLevel: { level in
            continuation.yield(.audioLevel(level))
        })
        self.ttsPreferencesProvider = ttsPreferencesProvider
        self.asrConfigurationProvider = asrConfigurationProvider
        self.configuration = configuration
        self.locator = locator
        self.vadSegmentation = VadSegmentationConfig(
            minSpeechDuration: 0.15,
            minSilenceDuration: configuration.minSilenceDuration,
            maxSpeechDuration: configuration.maxSpeechDuration,
            speechPadding: 0.1
        )
        self.bargeInGate = BargeInGate(
            frameSamples: configuration.bargeInFrameSamples,
            sustainedDuration: configuration.bargeInSustainedDuration
        )
    }

    // MARK: - Lifecycle

    /// Preloads VAD, VQE, Smart Turn, and local streaming Paraformer ASR right
    /// after app launch (without touching the microphone) so the first voice
    /// command runs with zero cold-start latency. Kokoro TTS is only prewarmed
    /// if the user explicitly enabled voice replies.
    public func prewarm() async {
        if let existing = prewarmTask {
            await existing.value
            return
        }
        guard locator.missingRequiredModels.isEmpty else { return }
        let task = Task {
            await self.performPrewarm()
        }
        prewarmTask = task
        await task.value
        prewarmTask = nil
    }

    private func performPrewarm() async {
        let clock = ContinuousClock()
        let started = clock.now
        let prefs = await ttsPreferencesProvider()

        if vad == nil {
            if let vadManager = try? await VadManager(
                config: VadConfig(
                    defaultThreshold: configuration.vadThreshold,
                    debugMode: false,
                    computeUnits: .cpuAndNeuralEngine
                )
            ) {
                self.vad = vadManager
                self.vadState = await vadManager.makeStreamState()
            }
        }

        if vqeStream == nil {
            if let vqeManager = try? await LocalVqeManager(
                config: LocalVqeConfig(
                    variant: .v13,
                    chunk: .realtime16ms,
                    computeUnits: .cpuOnly
                )
            ),
               let stream = try? await vqeManager.makeStream()
            {
                self.vqeStream = stream
                self.aecAvailable = true
            }
        }

        if configuration.smartTurnEnabled, smartTurn == nil {
            if let model = try? await SmartTurnModel.load() {
                let warmup = [Float](repeating: 0, count: SmartTurnModel.windowSamples)
                _ = try? model.predict(samples: warmup)
                self.smartTurn = model
                self.vadSegmentation.minSilenceDuration = configuration.smartTurnSilenceDuration
            }
        }

        if paraformer == nil {
            if locator.isCached(.paraformerZh) {
                if let manager = try? await ParaformerManager.load(precision: .int8) {
                    let warmup = [Float](repeating: 0, count: 16_000)
                    _ = try? await manager.transcribe(audio: warmup)
                    self.paraformer = manager
                }
            } else {
                ensureParaformerInBackground()
            }
        }

        if prefs.enabled, prefs.engine == .kokoro, kokoro == nil {
            if let manager = try? await loadKokoroIfNeeded() {
                let voice = KokoroVoicePreset.sanitized(prefs.kokoroVoiceID)
                _ = try? await manager.synthesizeDetailed(text: "好", voice: voice, speed: 1.0)
            }
        }

        let elapsed = started.duration(to: clock.now)
        let ms = Double(elapsed.components.seconds) * 1000
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000
        await OpenDiveDiagnosticsLog.shared.record(
            "voice.prewarm_done",
            [
                "elapsed_ms": String(format: "%.1f", ms),
                "vad": vad != nil ? "1" : "0",
                "vqe": vqeStream != nil ? "1" : "0",
                "smart_turn": smartTurn != nil ? "1" : "0",
                "paraformer": paraformer != nil ? "1" : "0",
                "kokoro": kokoro != nil ? "1" : "0",
            ]
        )
    }

    private func ensureParaformerInBackground() {
        guard paraformer == nil, paraformerLoadTask == nil else { return }
        paraformerLoadTask = Task { [weak self] in
            guard let self else { return }
            let clock = ContinuousClock()
            let started = clock.now
            do {
                let manager = try await ParaformerManager.load(precision: .int8)
                let warmup = [Float](repeating: 0, count: 16_000)
                _ = try? await manager.transcribe(audio: warmup)
                await self.finishParaformerLoad(manager: manager, started: started, error: nil)
            } catch {
                await self.finishParaformerLoad(manager: nil, started: started, error: error)
            }
        }
    }

    private func finishParaformerLoad(
        manager: ParaformerManager?,
        started: ContinuousClock.Instant,
        error: Error?
    ) async {
        paraformerLoadTask = nil
        if let manager {
            paraformer = manager
            let elapsed = started.duration(to: ContinuousClock.now)
            let ms = Double(elapsed.components.seconds) * 1000
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000
            await OpenDiveDiagnosticsLog.shared.record(
                "asr.paraformer_ready",
                ["load_ms": String(format: "%.1f", ms)]
            )
        } else if let error {
            await OpenDiveDiagnosticsLog.shared.record(
                "asr.paraformer_load_failed",
                ["error": error.localizedDescription]
            )
        }
    }

    public func start() async throws {
        guard !isRunning else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw VoiceReflexError.microphonePermissionDenied
        }
        let missing = locator.missingRequiredModels
        guard missing.isEmpty else {
            throw VoiceReflexError.modelsNotReady(missing)
        }

        if let pendingPrewarm = prewarmTask {
            await pendingPrewarm.value
        }

        if let existingVad = self.vad {
            self.vadState = await existingVad.makeStreamState()
        } else {
            let vadManager = try await VadManager(
                config: VadConfig(
                    defaultThreshold: configuration.vadThreshold,
                    debugMode: false,
                    computeUnits: .cpuAndNeuralEngine
                )
            )
            self.vad = vadManager
            self.vadState = await vadManager.makeStreamState()
        }

        if self.vqeStream == nil {
            do {
                let vqeManager = try await LocalVqeManager(
                    config: LocalVqeConfig(
                        variant: .v13,
                        chunk: .realtime16ms,
                        computeUnits: .cpuOnly
                    )
                )
                self.vqeStream = try await vqeManager.makeStream()
                self.aecAvailable = true
            } catch {
                self.vqeStream = nil
                self.aecAvailable = false
            }
        }

        if configuration.smartTurnEnabled {
            if smartTurn != nil {
                vadSegmentation.minSilenceDuration = configuration.smartTurnSilenceDuration
            } else {
                do {
                    let clock = ContinuousClock()
                    let start = clock.now
                    let model = try await SmartTurnModel.load()
                    // Prewarm the CoreML model once so the first pause does not
                    // pay lazy graph initialization cost.
                    let warmup = [Float](repeating: 0, count: SmartTurnModel.windowSamples)
                    _ = try? model.predict(samples: warmup)
                    smartTurn = model
                    vadSegmentation.minSilenceDuration = configuration.smartTurnSilenceDuration
                    let elapsed = start.duration(to: clock.now)
                    let ms = Double(elapsed.components.seconds) * 1000
                        + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000
                    await OpenDiveDiagnosticsLog.shared.record(
                        "smart_turn.loaded",
                        ["load_ms": String(format: "%.1f", ms)]
                    )
                } catch {
                    smartTurn = nil
                    vadSegmentation.minSilenceDuration = configuration.minSilenceDuration
                    await OpenDiveDiagnosticsLog.shared.record(
                        "smart_turn.load_failed",
                        ["error": error.localizedDescription]
                    )
                }
            }
        } else {
            smartTurn = nil
            vadSegmentation.minSilenceDuration = configuration.minSilenceDuration
        }

        if paraformer == nil {
            ensureParaformerInBackground()
        }

        resetAudioState()
        referenceQueue.clear()
        bargeInGate.reset()
        isRunning = true
        do {
            try await beginCapture()
        } catch {
            await stop()
            throw error
        }
    }

    private func beginCapture() async throws {
        guard isRunning, !captureActive, captureEngine == nil else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        do {
            try input.setVoiceProcessingEnabled(true)
            hardwareAECEnabled = true
        } catch {
            hardwareAECEnabled = false
        }
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw VoiceReflexError.audioFormatUnavailable
        }
        let (audioStream, continuation) = AsyncStream<CapturedAudioChunk>.makeStream()
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            let samples = VoiceAudioMath.extractMonoSamples(from: buffer)
            guard !samples.isEmpty else { return }
            continuation.yield(
                CapturedAudioChunk(
                    samples: samples,
                    sampleRate: buffer.format.sampleRate
                )
            )
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw VoiceReflexError.audioEngineFailure(error.localizedDescription)
        }
        self.captureEngine = engine
        self.audioContinuation = continuation
        self.captureActive = true
        self.audioTask = Task { [weak self] in
            guard let self else { return }
            for await chunk in audioStream {
                if Task.isCancelled { break }
                await self.handleCapturedChunk(chunk)
            }
        }
    }

    private func endCapture() async {
        captureActive = false
        audioContinuation?.finish()
        audioContinuation = nil
        audioTask?.cancel()
        audioTask = nil
        if let engine = captureEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        captureEngine = nil
    }

    /// Stops microphone capture and TTS but keeps the loaded CoreML models so
    /// a 5-minute idle can be resumed without re-loading SenseVoice/VQE/Smart
    /// Turn. Used by the orchestrator's auto-sleep path.
    public func pauseCapture() async {
        guard isRunning, captureActive else { return }
        await endCapture()
        partialTask?.cancel()
        partialTask = nil
        await playback.stop()
        speaking = false
        ttsUsesReference = false
        referenceQueue.clear()
        resetAudioState()
    }

    public func resumeCapture() async throws {
        guard isRunning else { throw VoiceReflexError.notRunning }
        guard !captureActive else { return }
        resetAudioState()
        referenceQueue.clear()
        bargeInGate.reset()
        try await beginCapture()
    }

    public func stop() async {
        guard isRunning || captureEngine != nil else { return }
        isRunning = false
        await endCapture()
        partialTask?.cancel()
        partialTask = nil
        paraformerLoadTask?.cancel()
        paraformerLoadTask = nil
        await playback.stop()
        speaking = false
        ttsUsesReference = false
        hardwareAECEnabled = false
        referenceQueue.clear()
        if let kokoro {
            await kokoro.cleanup()
        }
        kokoro = nil
        vqeStream = nil
        aecAvailable = false
        vad = nil
        smartTurn = nil
        resetAudioState()
    }

    public func setBargeInArmed(_ armed: Bool) async {
        bargeInArmed = armed
        if !armed {
            bargeInGate.reset()
        }
    }

    public func setPlaybackDucking(_ ducked: Bool) async {
        await playback.setDucking(ducked)
    }

    public func speak(_ text: String) async throws {
        guard isRunning else {
            throw VoiceReflexError.notRunning
        }
        let prefs = await ttsPreferencesProvider()
        guard prefs.enabled else { return }
        try await speakInternal(text, preferences: prefs)
    }

    /// Previews a voice setting immediately, even when microphone listening is paused.
    public func previewSpeak(_ text: String, preferences: TTSPreferences) async throws {
        try await speakInternal(text, preferences: preferences)
    }

    private func speakInternal(_ text: String, preferences: TTSPreferences) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if speaking || speechStreamingTask != nil {
            await stopSpeakingInternal()
        }
        speechGeneration += 1
        let generation = speechGeneration

        if preferences.engine == .system {
            let service: SystemSpeechPlaybackService
            if let existing = systemSpeech {
                service = existing
            } else {
                let created = await MainActor.run { SystemSpeechPlaybackService() }
                systemSpeech = created
                service = created
            }
            speaking = true
            ttsUsesReference = false
            await MainActor.run {
                service.speak(
                    text: trimmed,
                    voiceIdentifier: preferences.systemVoiceIdentifier,
                    speedMultiplier: preferences.speechRate
                ) { [weak self] in
                    Task { await self?.handlePlaybackFinished(generation: generation) }
                }
            }
            return
        }

        let manager = try await loadKokoroIfNeeded()
        let statusText = VoiceSpeechText.mandarinStatusText(for: trimmed)
        let chunks = VoiceSpeechChunker.split(statusText)
        guard let firstChunk = chunks.first else { return }
        let selectedVoice = KokoroVoicePreset.sanitized(preferences.kokoroVoiceID)
        let speed = Float(min(1.5, max(0.7, preferences.speechRate)))
        let firstResult: KokoroAneSynthesisResult
        do {
            firstResult = try await manager.synthesizeDetailed(
                text: firstChunk,
                voice: selectedVoice,
                speed: speed
            )
        } catch {
            throw VoiceReflexError.speechSynthesisFailed(error.localizedDescription)
        }
        guard generation == speechGeneration, !firstResult.samples.isEmpty else { return }

        if chunks.count == 1 {
            let referencePrepared = prepareAECReference(for: firstResult, clearExisting: true)
            speaking = true
            ttsUsesReference = referencePrepared
            await playback.play(
                samples: firstResult.samples,
                sampleRate: Double(firstResult.sampleRate)
            ) { [weak self] in
                Task { await self?.handlePlaybackFinished(generation: generation) }
            }
            return
        }

        speaking = true
        let remainingChunks = Array(chunks.dropFirst())
        speechStreamingTask = Task { [weak self] in
            await self?.runChunkedKokoroPlayback(
                firstResult: firstResult,
                remainingChunks: remainingChunks,
                manager: manager,
                voice: selectedVoice,
                speed: speed,
                generation: generation
            )
        }
    }

    private func prepareAECReference(
        for result: KokoroAneSynthesisResult,
        clearExisting: Bool
    ) -> Bool {
        guard aecAvailable,
              let reference = try? audioConverter.resample(
                  result.samples,
                  from: Double(result.sampleRate)
              )
        else {
            return false
        }
        if clearExisting {
            let lead = max(
                0,
                Int(Double(configuration.referenceLeadMilliseconds) / 1000.0 * 16_000)
            )
            referenceQueue.clear()
            referenceQueue.enqueue([Float](repeating: 0, count: lead))
        }
        referenceQueue.enqueue(reference)
        return true
    }

    private func runChunkedKokoroPlayback(
        firstResult: KokoroAneSynthesisResult,
        remainingChunks: [String],
        manager: KokoroAneManager,
        voice: String,
        speed: Float,
        generation: Int
    ) async {
        var currentResult: KokoroAneSynthesisResult? = firstResult
        var nextIndex = 0
        var nextSynthTask: Task<KokoroAneSynthesisResult?, Never>?

        func launchLookahead(at index: Int) -> Task<KokoroAneSynthesisResult?, Never>? {
            guard index < remainingChunks.count else { return nil }
            let chunk = remainingChunks[index]
            return Task {
                guard !Task.isCancelled else { return nil }
                return try? await manager.synthesizeDetailed(
                    text: chunk,
                    voice: voice,
                    speed: speed
                )
            }
        }

        var isFirst = true
        while let result = currentResult {
            guard generation == speechGeneration, !Task.isCancelled else {
                nextSynthTask?.cancel()
                return
            }
            if nextSynthTask == nil, nextIndex < remainingChunks.count {
                nextSynthTask = launchLookahead(at: nextIndex)
                nextIndex += 1
            }
            if !result.samples.isEmpty {
                let refReady = prepareAECReference(for: result, clearExisting: isFirst)
                ttsUsesReference = refReady
                isFirst = false
                await playSamplesAndWait(result: result, generation: generation)
            }
            guard generation == speechGeneration, !Task.isCancelled else {
                nextSynthTask?.cancel()
                return
            }
            if let pending = nextSynthTask {
                nextSynthTask = nil
                currentResult = await pending.value
            } else {
                currentResult = nil
            }
        }
        await handlePlaybackFinished(generation: generation)
    }

    private func playSamplesAndWait(
        result: KokoroAneSynthesisResult,
        generation: Int
    ) async {
        guard generation == speechGeneration, !Task.isCancelled else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if generation != speechGeneration || Task.isCancelled {
                continuation.resume()
                return
            }
            chunkPlaybackContinuation = continuation
            Task { [weak self] in
                guard let self else { return }
                await self.playback.play(
                    samples: result.samples,
                    sampleRate: Double(result.sampleRate)
                ) { [weak self] in
                    Task { await self?.finishChunkPlayback(generation: generation) }
                }
            }
        }
    }

    private func finishChunkPlayback(generation: Int) {
        guard let continuation = chunkPlaybackContinuation else { return }
        chunkPlaybackContinuation = nil
        continuation.resume()
    }

    public func stopSpeaking() async {
        await stopSpeakingInternal()
    }

    public func isSpeaking() async -> Bool {
        speaking
    }

    // MARK: - Audio processing

    private func handleCapturedChunk(_ chunk: CapturedAudioChunk) async {
        guard isRunning else { return }
        let mic16 = VoiceAudioMath.resampleTo16k(
            chunk.samples,
            from: chunk.sampleRate,
            converter: audioConverter
        )
        guard !mic16.isEmpty else { return }
        eventContinuation.yield(.audioLevel(VoiceAudioMath.rms(mic16)))
        let reference16 = referenceQueue.dequeue(count: mic16.count)
        pendingMic16.append(contentsOf: mic16)
        pendingReference16.append(contentsOf: reference16)

        var enhanced: [Float] = []
        // LocalVQE realtime16ms consumes 256-sample hops.
        while pendingMic16.count >= 256 {
            let micBlock = Array(pendingMic16.prefix(256))
            let referenceBlock = Array(pendingReference16.prefix(256))
            pendingMic16.removeFirst(256)
            pendingReference16.removeFirst(256)
            if let stream = vqeStream {
                do {
                    let output = try await stream.enhance(
                        mic: micBlock,
                        reference: referenceBlock
                    )
                    enhanced.append(contentsOf: output)
                } catch {
                    vqeStream = nil
                    aecAvailable = false
                    ttsUsesReference = false
                    enhanced.append(contentsOf: micBlock)
                }
            } else {
                enhanced.append(contentsOf: micBlock)
            }
        }
        guard !enhanced.isEmpty else { return }
        await consumeEnhanced(enhanced)
    }

    private func consumeEnhanced(_ samples: [Float]) async {
        // 16 ms energy gate for < 100 ms full-duplex barge-in.
        // With hardware VoiceProcessingIO AEC + software LocalVQE active,
        // barge-in stays armed even while TTS is speaking and uses reversible
        // volume ducking so backchannels do not destroy an active reply.
        bargeCarry.append(contentsOf: samples)
        let frameSamples = max(16, configuration.bargeInFrameSamples)
        while bargeCarry.count >= frameSamples {
            let frame = Array(bargeCarry.prefix(frameSamples))
            bargeCarry.removeFirst(frameSamples)
            let gateArmed = bargeInArmed && (!speaking || hardwareAECEnabled || aecAvailable)
            if bargeInGate.process(frame, armed: gateArmed) {
                await handleBargeIn()
            }
        }

        // Silero VAD streaming requires exactly 4096 samples per call.
        vadBuffer.append(contentsOf: samples)
        while vadBuffer.count >= 4_096 {
            let chunk = Array(vadBuffer.prefix(4_096))
            vadBuffer.removeFirst(4_096)
            await processVADChunk(chunk)
        }
    }

    private func processVADChunk(_ chunk: [Float]) async {
        guard let vad else { return }
        do {
            let result = try await vad.processStreamingChunk(
                chunk,
                state: vadState,
                config: vadSegmentation,
                returnSeconds: true
            )
            vadState = result.state

            var startedThisChunk = false
            var appendedThisChunk = false
            if let event = result.event {
                switch event.kind {
                case .speechStart:
                    if utteranceActive {
                        // The user resumed after a tentative Smart Turn
                        // endpoint. Keep the same turn instead of cutting it.
                        smartTurnPendingEnd = false
                        smartTurnSilenceSamples = 0
                        smartTurnLastCheckSamples = 0
                    } else {
                        utteranceGeneration += 1
                        lastPartialText = ""
                        lastPartialAt = nil
                        partialTask?.cancel()
                        partialTask = nil
                        utterance = preRoll + chunk
                        utteranceActive = true
                        smartTurnPendingEnd = false
                        smartTurnSilenceSamples = 0
                        smartTurnLastCheckSamples = 0
                        startedThisChunk = true
                        appendedThisChunk = true
                    }
                case .speechEnd:
                    if utteranceActive {
                        utterance.append(contentsOf: chunk)
                        appendedThisChunk = true
                        if smartTurn != nil {
                            let finish = await evaluateSmartTurn(
                                audio: utterance,
                                reason: "vad_pause",
                                force: false
                            )
                            if finish {
                                await finalizeUtterance()
                            } else {
                                smartTurnPendingEnd = true
                                smartTurnSilenceSamples = 0
                                smartTurnLastCheckSamples = 0
                            }
                        } else {
                            await finalizeUtterance()
                        }
                    }
                }
            }

            if utteranceActive, !startedThisChunk, !appendedThisChunk {
                utterance.append(contentsOf: chunk)
                if smartTurnPendingEnd {
                    smartTurnSilenceSamples += chunk.count
                    // Re-run Smart Turn every 150 ms after the candidate
                    // endpoint. The model's probability often crosses 0.5
                    // with a little more trailing silence; this finalizes as
                    // soon as it does while still allowing "uh..." pauses.
                    let checkInterval = Int(0.15 * 16_000)
                    let maxHold = Int(max(0.5, configuration.smartTurnMaxHoldSeconds) * 16_000)
                    if smartTurnSilenceSamples - smartTurnLastCheckSamples >= checkInterval
                        || smartTurnSilenceSamples >= maxHold
                    {
                        smartTurnLastCheckSamples = smartTurnSilenceSamples
                        let force = smartTurnSilenceSamples >= maxHold
                        let finish = await evaluateSmartTurn(
                            audio: utterance,
                            reason: force ? "max_hold" : "trailing_silence",
                            force: force
                        )
                        if finish {
                            await finalizeUtterance()
                        }
                    }
                }
            }

            preRoll.append(contentsOf: chunk)
            if preRoll.count > 8_000 {
                preRoll.removeFirst(preRoll.count - 8_000)
            }
            if utteranceActive {
                schedulePartialIfNeeded()
            }
        } catch {
            // A VAD failure must not take down capture; reset the stream state.
            vadState = await vad.makeStreamState()
        }
    }

    private func evaluateSmartTurn(
        audio: [Float],
        reason: String,
        force: Bool
    ) async -> Bool {
        guard let smartTurn else { return true }
        let clock = ContinuousClock()
        let started = clock.now
        let probability: Float
        var failed = false
        do {
            probability = try smartTurn.predict(samples: audio)
        } catch {
            probability = 0
            failed = true
        }
        let elapsed = started.duration(to: clock.now)
        let latencyMS = Double(elapsed.components.seconds) * 1000
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000
        let finished = force || (!failed && probability >= configuration.smartTurnThreshold)
        await OpenDiveDiagnosticsLog.shared.record(
            "smart_turn.decision",
            [
                "reason": reason,
                "probability": String(format: "%.4f", probability),
                "latency_ms": String(format: "%.2f", latencyMS),
                "audio_ms": String(format: "%.0f", Double(audio.count) / 16.0),
                "finished": finished ? "1" : "0",
                "forced": force ? "1" : "0",
                "failed": failed ? "1" : "0",
            ]
        )
        eventContinuation.yield(
            .smartTurnDecision(
                probability: probability,
                latencyMS: latencyMS,
                finished: finished,
                reason: reason
            )
        )
        return finished
    }

    private func finalizeUtterance() async {
        guard utteranceActive else { return }
        utteranceActive = false
        smartTurnPendingEnd = false
        smartTurnSilenceSamples = 0
        smartTurnLastCheckSamples = 0
        utteranceGeneration += 1
        partialTask?.cancel()
        partialTask = nil
        let audio = utterance
        utterance = []
        eventContinuation.yield(.vadSilence)
        let finalText = await transcribeFinal(audio: audio)
        if let finalText, !finalText.isEmpty {
            eventContinuation.yield(.finalTranscript(finalText))
        }
        lastPartialAt = nil
        lastPartialText = ""
        vadState = await vad?.makeStreamState() ?? .initial()
    }

    /// True streaming partial transcription on Apple Silicon ANE via local
    /// Paraformer (~30–60 ms per inference). Emits live `.partialTranscript`
    /// every `configuration.partialInterval` while the user is still speaking
    /// so the orchestrator can run private speculative pre-perception and
    /// pre-inference before the utterance even finishes.
    private func schedulePartialIfNeeded() {
        guard utteranceActive,
              utterance.count >= partialMinimumSamples,
              partialTask == nil,
              let paraformer
        else {
            return
        }
        let now = ContinuousClock.now
        if let last = lastPartialAt {
            let elapsed = last.duration(to: now)
            let seconds = Double(elapsed.components.seconds)
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000_000
            if seconds < configuration.partialInterval { return }
        }
        lastPartialAt = now
        let generation = utteranceGeneration
        let maxPartialSamples = 160_000
        let snapshot = utterance.count > maxPartialSamples
            ? Array(utterance.suffix(maxPartialSamples))
            : utterance
        partialTask = Task { [weak self] in
            let text = try? await paraformer.transcribe(audio: snapshot)
            await self?.handlePartialResult(text: text, generation: generation)
        }
    }

    private func handlePartialResult(text: String?, generation: Int) {
        partialTask = nil
        guard generation == utteranceGeneration, utteranceActive else { return }
        let cleaned = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != lastPartialText else { return }
        lastPartialText = cleaned
        eventContinuation.yield(.partialTranscript(cleaned))
    }

    private func transcribeFinal(audio: [Float]) async -> String? {
        guard !audio.isEmpty else { return nil }
        if let paraformer {
            do {
                let text = try await paraformer.transcribe(audio: audio)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    return text
                }
            } catch {
                await OpenDiveDiagnosticsLog.shared.record(
                    "asr.paraformer_error",
                    ["error": error.localizedDescription]
                )
            }
        }
        // Optional cloud fallback only while Paraformer is still downloading
        // on first launch. Never falls back to Apple SFSpeechRecognizer so
        // macOS Speech Recognition TCC popups never appear.
        let asrConfig = await asrConfigurationProvider()
        if asrConfig.deepSeekASRURL != nil {
            do {
                if let text = try await DeepSeekASRService.transcribe(
                    samples: audio,
                    configuration: asrConfig
                ), !text.isEmpty {
                    return text
                }
            } catch {
                await OpenDiveDiagnosticsLog.shared.record(
                    "asr.deepseek_error",
                    ["error": error.localizedDescription]
                )
            }
        }
        return nil
    }

    private func handleBargeIn() async {
        if speaking {
            // Voice-Light reversible ducking: immediately lower volume to 15%
            // without destroying the reply; the orchestrator will either
            // restore volume on a backchannel or cancel on a real command.
            await playback.setDucking(true)
        }
        eventContinuation.yield(.bargeInDetected)
    }

    private func handlePlaybackFinished(generation: Int) async {
        guard generation == speechGeneration, speaking else { return }
        speechStreamingTask = nil
        speaking = false
        ttsUsesReference = false
        referenceQueue.clear()
    }

    private func loadKokoroIfNeeded() async throws -> KokoroAneManager {
        if let kokoro {
            return kokoro
        }
        let manager = KokoroAneManager(variant: .mandarin, version: .legacy)
        do {
            try await manager.initialize()
        } catch {
            throw VoiceReflexError.speechSynthesisFailed(error.localizedDescription)
        }
        kokoro = manager
        return manager
    }

    private func stopSpeakingInternal() async {
        speechGeneration += 1
        speechStreamingTask?.cancel()
        speechStreamingTask = nil
        if let continuation = chunkPlaybackContinuation {
            chunkPlaybackContinuation = nil
            continuation.resume()
        }
        speaking = false
        ttsUsesReference = false
        await playback.stop()
        if let systemSpeech {
            await MainActor.run { systemSpeech.stop() }
        }
        referenceQueue.clear()
    }

    private func resetAudioState() {
        pendingMic16.removeAll(keepingCapacity: false)
        pendingReference16.removeAll(keepingCapacity: false)
        bargeCarry.removeAll(keepingCapacity: false)
        vadBuffer.removeAll(keepingCapacity: false)
        preRoll.removeAll(keepingCapacity: false)
        utterance.removeAll(keepingCapacity: false)
        utteranceActive = false
        smartTurnPendingEnd = false
        smartTurnSilenceSamples = 0
        smartTurnLastCheckSamples = 0
        utteranceGeneration += 1
        partialTask?.cancel()
        partialTask = nil
        lastPartialAt = nil
        lastPartialText = ""
        ttsUsesReference = false
        bargeInGate.reset()
    }
}

/// Splits long TTS responses into short clauses so Kokoro can synthesize and
/// play the first clause immediately while pre-synthesizing the next.
private enum VoiceSpeechChunker {
    private static let hardDelimiters: Set<Character> = ["。", "！", "？", ".", "!", "?", "\n"]
    private static let softDelimiters: Set<Character> = ["，", "；", ",", ";"]

    static func split(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.count <= 24 {
            return [trimmed]
        }

        var chunks: [String] = []
        var buffer = ""
        for ch in trimmed {
            buffer.append(ch)
            let isHard = hardDelimiters.contains(ch)
            let isSoftSplit = softDelimiters.contains(ch) && buffer.count >= 22
            if isHard || isSoftSplit {
                let piece = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    chunks.append(piece)
                }
                buffer = ""
            }
        }
        let tail = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            if tail.count <= 4, let last = chunks.popLast() {
                chunks.append(last + tail)
            } else {
                chunks.append(tail)
            }
        }
        return chunks.isEmpty ? [trimmed] : chunks
    }
}
