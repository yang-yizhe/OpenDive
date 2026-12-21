import AVFoundation
import FluidAudio
import Foundation

/// 16 ms frame energy gate used to detect human barge-in within 100 ms while
/// the assistant is executing or speaking. Runs on the LocalVQE-enhanced
/// signal, so far-end TTS echo is cancelled before this gate.
public struct BargeInGate: Sendable {
    public let frameDuration: TimeInterval
    public let requiredDuration: TimeInterval
    public let minimumThreshold: Float
    public private(set) var noiseFloor: Float
    public private(set) var consecutiveDuration: TimeInterval = 0
    public private(set) var cooldownRemaining: TimeInterval = 0

    public init(
        frameSamples: Int = 256,
        sampleRate: Double = 16_000,
        sustainedDuration: TimeInterval = 0.08,
        minimumThreshold: Float = 0.015
    ) {
        self.frameDuration = Double(frameSamples) / sampleRate
        self.requiredDuration = sustainedDuration
        self.minimumThreshold = minimumThreshold
        self.noiseFloor = 0.003
    }

    public mutating func reset() {
        consecutiveDuration = 0
        cooldownRemaining = 0
    }

    /// Returns true once sustained above-threshold energy has lasted long enough
    /// (five 16 ms frames = 80 ms by default).
    public mutating func process(_ frame: [Float], armed: Bool) -> Bool {
        guard armed else {
            consecutiveDuration = 0
            cooldownRemaining = 0
            return false
        }
        guard !frame.isEmpty else { return false }
        if cooldownRemaining > 0 {
            cooldownRemaining = max(0, cooldownRemaining - frameDuration)
            return false
        }

        var sum: Float = 0
        for sample in frame {
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frame.count))
        let threshold = max(minimumThreshold, noiseFloor * 3 + 0.006)

        if rms > threshold {
            consecutiveDuration += frameDuration
            if consecutiveDuration >= requiredDuration {
                consecutiveDuration = 0
                cooldownRemaining = 0.25
                return true
            }
        } else {
            consecutiveDuration = 0
            noiseFloor = min(max(noiseFloor * 0.95 + rms * 0.05, 0.001), 0.02)
        }
        return false
    }
}

/// Thread-safe FIFO of far-end TTS reference samples at 16 kHz. The capture
/// pipeline consumes exactly one reference sample per microphone sample; when
/// the queue is empty it yields zeros (silence).
public final class ReferenceSampleQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var head = 0
    private let maxSamples: Int

    public init(maxSamples: Int = 16_000 * 30) {
        self.maxSamples = maxSamples
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return samples.count - head
    }

    public func enqueue(_ newSamples: [Float]) {
        guard !newSamples.isEmpty else { return }
        lock.lock()
        samples.append(contentsOf: newSamples)
        let available = samples.count - head
        if available > maxSamples {
            head += available - maxSamples
        }
        if head > 8_192, head * 2 > samples.count {
            samples.removeFirst(head)
            head = 0
        }
        lock.unlock()
    }

    /// Returns exactly `count` samples, padding with silence when empty.
    public func dequeue(count: Int) -> [Float] {
        guard count > 0 else { return [] }
        var output = [Float](repeating: 0, count: count)
        lock.lock()
        let available = samples.count - head
        let take = min(count, available)
        if take > 0 {
            for index in 0..<take {
                output[index] = samples[head + index]
            }
            head += take
        }
        if head == samples.count {
            samples.removeAll(keepingCapacity: true)
            head = 0
        } else if head > 8_192 {
            samples.removeFirst(head)
            head = 0
        }
        lock.unlock()
        return output
    }

    public func clear() {
        lock.lock()
        samples.removeAll(keepingCapacity: false)
        head = 0
        lock.unlock()
    }
}

public struct CapturedAudioChunk: Sendable {
    public let samples: [Float]
    public let sampleRate: Double

    public init(samples: [Float], sampleRate: Double) {
        self.samples = samples
        self.sampleRate = sampleRate
    }
}

public enum VoiceAudioMath {
    /// Copies a mono mix of an AVAudioPCMBuffer's float channel data.
    public static func extractMonoSamples(from buffer: AVAudioPCMBuffer) -> [Float] {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0, let channelData = buffer.floatChannelData else {
            return []
        }
        var mono = [Float](repeating: 0, count: frames)
        for channel in 0..<channels {
            let pointer = channelData[channel]
            for index in 0..<frames {
                mono[index] += pointer[index]
            }
        }
        if channels > 1 {
            let scale = 1 / Float(channels)
            for index in 0..<frames {
                mono[index] *= scale
            }
        }
        return mono
    }

    /// Root-mean-square amplitude scaled into a convenient 0...1 visual range.
    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Double = 0
        for sample in samples {
            let value = Double(sample)
            sum += value * value
        }
        let rms = (sum / Double(samples.count)).squareRoot()
        return Float(min(1, max(0, rms * 4)))
    }

    public static func resampleTo16k(
        _ samples: [Float],
        from sampleRate: Double,
        converter: AudioConverter
    ) -> [Float] {
        guard !samples.isEmpty else { return [] }
        if abs(sampleRate - 16_000) < 0.5 {
            return samples
        }
        return (try? converter.resample(samples, from: sampleRate)) ?? []
    }
}

/// Local TTS status text handling. The model is instructed to speak concise
/// Chinese; if an English status slips through, map it to a short Chinese
/// phrase because Kokoro's Mandarin frontend only phonemizes Hanzi.
public enum VoiceSpeechText {
    public static func containsHanzi(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
        }
    }

    public static func mandarinStatusText(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "好的" }
        if containsHanzi(trimmed) {
            return trimmed
        }
        let lower = trimmed.lowercased()
        if lower.contains("stop") || lower.contains("halt") || lower.contains("cancel") {
            return "已停止"
        }
        if lower.contains("confirm") || lower.contains("sure") {
            return "请确认"
        }
        if lower.contains("done") || lower.contains("ok") || lower.contains("ready") {
            return "好的"
        }
        return "好的"
    }
}

/// AVAudioEngine-based local playback. Reference for LocalVQE is injected by
/// the voice engine as the same TTS samples, resampled to 16 kHz.
public actor TTSPlaybackService {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var configured = false
    private var configuredSampleRate: Double = 0
    private var activeToken = UUID()
    private var onFinish: (@Sendable () -> Void)?
    private var levelTask: Task<Void, Never>?
    private let onLevel: (@Sendable (Float) -> Void)?

    public init(onLevel: (@Sendable (Float) -> Void)? = nil) {
        self.onLevel = onLevel
        engine.attach(player)
    }

    public func play(
        samples: [Float],
        sampleRate: Double,
        onFinish: @escaping @Sendable () -> Void
    ) {
        stop()
        guard !samples.isEmpty,
              let format = AVAudioFormat(
                  standardFormatWithSampleRate: sampleRate,
                  channels: 1
              ),
              let buffer = AVAudioPCMBuffer(
                  pcmFormat: format,
                  frameCapacity: AVAudioFrameCount(samples.count)
              )
        else {
            onFinish()
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let destination = buffer.floatChannelData?[0], let base = source.baseAddress {
                destination.update(from: base, count: samples.count)
            }
        }

        if !configured || abs(configuredSampleRate - sampleRate) > 0.5 {
            player.stop()
            if engine.isRunning {
                engine.stop()
            }
            if configured {
                engine.disconnectNodeOutput(player)
            }
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.prepare()
            configured = true
            configuredSampleRate = sampleRate
        }

        let token = UUID()
        activeToken = token
        self.onFinish = onFinish
        do {
            if !engine.isRunning {
                try engine.start()
            }
        } catch {
            self.onFinish = nil
            onFinish()
            return
        }

        player.volume = 1.0
        player.scheduleBuffer(buffer, at: nil, options: []) { [weak self] in
            Task { await self?.bufferDidFinish(token: token) }
        }
        player.play()
        startLevelFeed(samples: samples, sampleRate: sampleRate, token: token)
    }

    /// Reversible ducking for Voice-Light style full-duplex barge-in:
    /// lowers playback volume immediately on suspected human speech and
    /// restores full volume if streaming ASR confirms a backchannel.
    public func setDucking(_ ducked: Bool) {
        player.volume = ducked ? 0.15 : 1.0
    }

    public func stop() {
        activeToken = UUID()
        onFinish = nil
        levelTask?.cancel()
        levelTask = nil
        onLevel?(0)
        player.stop()
        player.volume = 1.0
        if engine.isRunning {
            engine.pause()
        }
    }

    private func startLevelFeed(samples: [Float], sampleRate: Double, token: UUID) {
        levelTask?.cancel()
        guard let onLevel else { return }
        let chunkSize = max(1, Int(sampleRate * 0.05))
        levelTask = Task { [weak self] in
            var index = 0
            while index < samples.count {
                if Task.isCancelled { return }
                let end = min(samples.count, index + chunkSize)
                onLevel(VoiceAudioMath.rms(Array(samples[index..<end])))
                index = end
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            onLevel(0)
            await self?.clearLevelTask()
        }
    }

    private func clearLevelTask() {
        levelTask = nil
    }

    private func bufferDidFinish(token: UUID) {
        guard token == activeToken else { return }
        activeToken = UUID()
        let completion = onFinish
        onFinish = nil
        levelTask?.cancel()
        levelTask = nil
        onLevel?(0)
        player.stop()
        if engine.isRunning {
            engine.pause()
        }
        completion?()
    }
}
