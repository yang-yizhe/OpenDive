import AVFoundation
import FluidAudio
import Foundation

/// Small, testable PCM queue used by the streaming player. The AVAudioPlayerNode
/// owns the real hardware schedule; this queue tracks unplayed decoded audio so
/// a barge-in can prove it was flushed immediately.
public struct PCMPlaybackQueue: Sendable, Equatable {
    private var chunks: [Data] = []

    public init() {}

    public var pendingChunkCount: Int { chunks.count }
    public var pendingByteCount: Int { chunks.reduce(0) { $0 + $1.count } }
    public var isEmpty: Bool { chunks.isEmpty }

    public mutating func enqueue(_ data: Data) {
        guard !data.isEmpty else { return }
        chunks.append(data)
    }

    public mutating func dequeue() -> Data? {
        guard !chunks.isEmpty else { return nil }
        return chunks.removeFirst()
    }

    public mutating func flush() {
        chunks.removeAll(keepingCapacity: true)
    }
}

public protocol LiveAudioPipelineProtocol: Sendable {
    /// Continuous 16 kHz mono PCM16 uplink frames, 80 ms each.
    var inputPCM: AsyncStream<Data> { get }
    func start(outputSampleRate: Double) async throws
    func stop() async
    func enqueuePCM16(_ data: Data, sampleRate: Double) async
    func flushPlayback() async
    func pendingPlaybackChunkCount() async -> Int
}

/// AVAudioEngine full-duplex bridge:
/// - input tap → AVAudioConverter → 16 kHz mono PCM16 80 ms frames
/// - 24 kHz (Gemini) PCM16 chunks → AVAudioPlayerNode
/// - `setVoiceProcessingEnabled(true)` on the input node (system AEC)
public actor LiveAudioPipeline: LiveAudioPipelineProtocol {
    public nonisolated let inputPCM: AsyncStream<Data>
    private let inputContinuation: AsyncStream<Data>.Continuation

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var inputTask: Task<Void, Never>?
    private var outputSampleRate: Double = 24_000
    private let converter = AudioConverter(sampleRate: 16_000)
    private var pendingSamples: [Float] = []
    private let frameSamples = 1_280
    private var playbackQueue = PCMPlaybackQueue()

    public init() {
        let pair = AsyncStream<Data>.makeStream()
        self.inputPCM = pair.stream
        self.inputContinuation = pair.continuation
    }

    public func start(outputSampleRate: Double) async throws {
        guard engine == nil else { return }
        self.outputSampleRate = outputSampleRate
        pendingSamples.removeAll(keepingCapacity: true)
        playbackQueue.flush()

        // Gemini uses plain AVAudioEngine capture. The default semantic
        // cascade's AEC/noise suppression lives in FluidAudio LocalVQE.
        do {
            try startEngine(outputSampleRate: outputSampleRate)
        } catch {
            cleanupFailedEngine()
            throw error
        }
    }

    private func startEngine(outputSampleRate: Double) throws {
        let engine = AVAudioEngine()
        // Capture the real hardware output format BEFORE enabling Voice
        // Processing. Voice Processing changes the input node's channel count
        // and, if mainMixer→outputNode is left implicit, AVAudioEngine
        // initializes the output unit against the default 44.1 kHz mixer
        // format and fails with CoreAudio -10875 (kAudioUnitErr_FailedInitialization).
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0,
              let hardwareOutputFormat = AVAudioFormat(
                  standardFormatWithSampleRate: hardware.sampleRate,
                  channels: hardware.channelCount
              )
        else {
            throw LiveAudioPipelineError.outputFormatUnavailable
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw LiveAudioPipelineError.inputFormatUnavailable
        }
        let (rawStream, rawContinuation) = AsyncStream<RawAudioChunk>.makeStream()
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
            let samples = VoiceAudioMath.extractMonoSamples(from: buffer)
            guard !samples.isEmpty else { return }
            rawContinuation.yield(RawAudioChunk(samples: samples, sampleRate: buffer.format.sampleRate))
        }

        let player = AVAudioPlayerNode()
        engine.attach(player)
        guard let outputFormat = AVAudioFormat(
            standardFormatWithSampleRate: outputSampleRate,
            channels: 1
        ) else {
            input.removeTap(onBus: 0)
            throw LiveAudioPipelineError.outputFormatUnavailable
        }
        engine.connect(player, to: engine.mainMixerNode, format: outputFormat)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: hardwareOutputFormat)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            throw LiveAudioPipelineError.engineFailure(error.localizedDescription)
        }
        player.play()

        self.engine = engine
        self.player = player
        self.inputTask = Task { [weak self] in
            for await chunk in rawStream {
                if Task.isCancelled { break }
                await self?.consume(chunk)
            }
        }
    }

    private func cleanupFailedEngine() {
        inputTask?.cancel()
        inputTask = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        player?.stop()
        engine = nil
        player = nil
        pendingSamples.removeAll(keepingCapacity: true)
        playbackQueue.flush()
    }

    public func stop() async {
        inputTask?.cancel()
        inputTask = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        player?.stop()
        engine = nil
        player = nil
        pendingSamples.removeAll(keepingCapacity: true)
        playbackQueue.flush()
    }

    public func flushPlayback() async {
        playbackQueue.flush()
        guard let player, let engine, engine.isRunning else { return }
        player.stop()
        player.play()
    }

    public func pendingPlaybackChunkCount() async -> Int {
        playbackQueue.pendingChunkCount
    }

    public func enqueuePCM16(_ data: Data, sampleRate: Double) async {
        guard !data.isEmpty else { return }
        playbackQueue.enqueue(data)
        guard let player, let engine, engine.isRunning else { return }
        let samples = Self.decodePCM16(data)
        guard !samples.isEmpty,
              let format = AVAudioFormat(
                  standardFormatWithSampleRate: outputSampleRate,
                  channels: 1
              ),
              let buffer = AVAudioPCMBuffer(
                  pcmFormat: format,
                  frameCapacity: AVAudioFrameCount(samples.count)
              )
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let destination = buffer.floatChannelData?[0], let base = source.baseAddress {
                destination.update(from: base, count: samples.count)
            }
        }
        player.scheduleBuffer(
            buffer,
            at: nil,
            options: [],
            completionCallbackType: .dataPlayedBack
        ) { _ in }
        if !player.isPlaying {
            player.play()
        }
        // Bound the logical queue; the player node is the real pending queue.
        if playbackQueue.pendingChunkCount > 8 {
            _ = playbackQueue.dequeue()
        }
    }

    private func consume(_ chunk: RawAudioChunk) {
        let mono = VoiceAudioMath.resampleTo16k(
            chunk.samples,
            from: chunk.sampleRate,
            converter: converter
        )
        guard !mono.isEmpty else { return }
        pendingSamples.append(contentsOf: mono)
        while pendingSamples.count >= frameSamples {
            let frame = Array(pendingSamples.prefix(frameSamples))
            pendingSamples.removeFirst(frameSamples)
            inputContinuation.yield(Self.encodePCM16(frame))
        }
    }

    public static func encodePCM16(_ samples: [Float]) -> Data {
        var int16 = [Int16](repeating: 0, count: samples.count)
        for index in samples.indices {
            let clamped = max(-1.0, min(1.0, samples[index]))
            int16[index] = Int16(clamped * 32_767.0)
        }
        return int16.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    public static func decodePCM16(_ data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Int16>.size
        guard count > 0 else { return [] }
        var samples = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            let values = raw.bindMemory(to: Int16.self)
            for index in 0..<min(count, values.count) {
                samples[index] = Float(values[index]) / 32_767.0
            }
        }
        return samples
    }
}

private struct RawAudioChunk: Sendable {
    let samples: [Float]
    let sampleRate: Double
}

public enum LiveAudioPipelineError: Error, LocalizedError, Equatable, Sendable {
    case inputFormatUnavailable
    case outputFormatUnavailable
    case engineFailure(String)

    public var errorDescription: String? {
        switch self {
        case .inputFormatUnavailable: return "麦克风输入格式不可用"
        case .outputFormatUnavailable: return "实时音频输出格式不可用"
        case .engineFailure(let message): return "音频引擎启动失败：\(message)"
        }
    }
}
