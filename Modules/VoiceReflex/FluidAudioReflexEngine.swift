import AVFoundation
import CoreML
import FluidAudio
import Foundation

/// All-in FluidAudio voice reflex engine on Apple Silicon:
///
/// AVAudioEngine mic capture → LocalVQE (AEC/NS with TTS reference) →
/// 16 ms energy barge-in gate + Silero VAD (256 ms streaming chunks) →
/// SenseVoice (zh/en, int8 ANE) partial/final transcription →
/// Kokoro Mandarin (legacy, macOS 14) short TTS feedback.
public actor FluidAudioReflexEngine: VoiceReflexProtocol {
    public nonisolated let events: AsyncStream<VoiceEvent>

    private let eventContinuation: AsyncStream<VoiceEvent>.Continuation
    private let configuration: VoicePipelineConfiguration
    private let locator: VoiceModelLocator
    private let audioConverter = AudioConverter(sampleRate: 16_000)
    private let referenceQueue = ReferenceSampleQueue()
    private let playback: TTSPlaybackService
    private var vadSegmentation: VadSegmentationConfig
    private var smartTurn: SmartTurnModel?
    private var smartTurnPendingEnd = false
    private var smartTurnSilenceSamples = 0
    private var smartTurnLastCheckSamples = 0
    private let partialMinimumSamples = 8_000

    private var captureEngine: AVAudioEngine?
    private var audioContinuation: AsyncStream<CapturedAudioChunk>.Continuation?
    private var audioTask: Task<Void, Never>?
    private var isRunning = false
    private var captureActive = false

    private var vad: VadManager?
    private var vadState: VadStreamState = .initial()
    private var senseVoice: SenseVoiceManager?
    private var vqeStream: LocalVqeStream?
    private var aecAvailable = false
    private var kokoro: KokoroAneManager?

    private var bargeInArmed = false
    private var bargeInGate: BargeInGate
    private var speaking = false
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
        locator: VoiceModelLocator = .live
    ) {
        let (stream, continuation) = AsyncStream<VoiceEvent>.makeStream()
        self.events = stream
        self.eventContinuation = continuation
        self.playback = TTSPlaybackService(onLevel: { level in
            continuation.yield(.audioLevel(level))
        })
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

    public func start() async throws {
        guard !isRunning else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw VoiceReflexError.microphonePermissionDenied
        }
        let missing = locator.missingModels
        guard missing.isEmpty else {
            throw VoiceReflexError.modelsNotReady(missing)
        }

        let vadManager = try await VadManager(
            config: VadConfig(
                defaultThreshold: configuration.vadThreshold,
                debugMode: false,
                computeUnits: .cpuAndNeuralEngine
            )
        )
        self.vad = vadManager
        self.vadState = await vadManager.makeStreamState()

        let asrManager = try await SenseVoiceManager.load(precision: .int8)
        self.senseVoice = asrManager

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

        if configuration.smartTurnEnabled {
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
        } else {
            smartTurn = nil
            vadSegmentation.minSilenceDuration = configuration.minSilenceDuration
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
        await playback.stop()
        speaking = false
        ttsUsesReference = false
        referenceQueue.clear()
        if let kokoro {
            await kokoro.cleanup()
        }
        kokoro = nil
        vqeStream = nil
        aecAvailable = false
        senseVoice = nil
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

    public func speak(_ text: String) async throws {
        guard isRunning else {
            throw VoiceReflexError.notRunning
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if speaking {
            await stopSpeakingInternal()
        }

        let manager = try await loadKokoroIfNeeded()
        let statusText = VoiceSpeechText.mandarinStatusText(for: trimmed)
        let result: KokoroAneSynthesisResult
        do {
            result = try await manager.synthesizeDetailed(text: statusText)
        } catch {
            throw VoiceReflexError.speechSynthesisFailed(error.localizedDescription)
        }
        guard !result.samples.isEmpty else { return }

        var referencePrepared = false
        if aecAvailable,
           let reference = try? audioConverter.resample(
               result.samples,
               from: Double(result.sampleRate)
           )
        {
            let lead = max(
                0,
                Int(Double(configuration.referenceLeadMilliseconds) / 1000.0 * 16_000)
            )
            referenceQueue.clear()
            referenceQueue.enqueue([Float](repeating: 0, count: lead))
            referenceQueue.enqueue(reference)
            referencePrepared = true
        }

        speaking = true
        ttsUsesReference = referencePrepared
        await playback.play(
            samples: result.samples,
            sampleRate: Double(result.sampleRate)
        ) { [weak self] in
            Task { await self?.handlePlaybackFinished() }
        }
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
        // 16 ms energy gate for < 100 ms barge-in.
        bargeCarry.append(contentsOf: samples)
        let frameSamples = max(16, configuration.bargeInFrameSamples)
        while bargeCarry.count >= frameSamples {
            let frame = Array(bargeCarry.prefix(frameSamples))
            bargeCarry.removeFirst(frameSamples)
            // TTS playback must not self-interrupt through the energy gate.
            // Explicit stop words are still transcribed and handled by the
            // orchestrator, and hardware Esc always remains available.
            let gateArmed = bargeInArmed && !speaking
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

    private func schedulePartialIfNeeded() {
        guard utteranceActive,
              partialTask == nil,
              utterance.count >= partialMinimumSamples,
              let asr = senseVoice
        else {
            return
        }
        let minimumInterval = Duration.milliseconds(
            Int(max(configuration.partialInterval, 0.1) * 1000)
        )
        if let lastPartialAt,
           lastPartialAt.duration(to: ContinuousClock.now) < minimumInterval
        {
            return
        }
        lastPartialAt = ContinuousClock.now
        let audio = utterance
        let generation = utteranceGeneration
        partialTask = Task { [weak self, asr, audio] in
            do {
                let result = try await asr.transcribeDetailed(audio: audio)
                await self?.handlePartialResult(
                    text: result.text,
                    generation: generation
                )
            } catch {
                await self?.handlePartialFailure(generation: generation)
            }
        }
    }

    private func handlePartialResult(text: String, generation: Int) async {
        guard generation == utteranceGeneration, utteranceActive else { return }
        partialTask = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != lastPartialText else { return }
        lastPartialText = trimmed
        eventContinuation.yield(.partialTranscript(trimmed))
    }

    private func handlePartialFailure(generation: Int) async {
        guard generation == utteranceGeneration else { return }
        partialTask = nil
    }

    private func transcribeFinal(audio: [Float]) async -> String? {
        guard let asr = senseVoice, !audio.isEmpty else { return nil }
        do {
            let result = try await asr.transcribeDetailed(audio: audio)
            return result.text
        } catch {
            return nil
        }
    }

    private func handleBargeIn() async {
        speaking = false
        ttsUsesReference = false
        await playback.stop()
        referenceQueue.clear()
        eventContinuation.yield(.bargeInDetected)
    }

    private func handlePlaybackFinished() async {
        guard speaking else { return }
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
        speaking = false
        ttsUsesReference = false
        await playback.stop()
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
