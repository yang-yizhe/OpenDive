import Foundation

/// On-device full-duplex voice reflex layer.
public protocol VoiceReflexProtocol: Sendable {
    /// Long-lived event stream: partial/final transcripts, VAD silence and
    /// barge-in detection.
    var events: AsyncStream<VoiceEvent> { get }

    /// Starts microphone capture and warms the audio pipeline.
    func start() async throws

    /// Stops capture and releases the audio session.
    func stop() async

    /// While armed, sustained human speech (> 80 ms) emits `.bargeInDetected`
    /// and immediately cancels local TTS playback.
    func setBargeInArmed(_ armed: Bool) async

    /// Speaks a short status acknowledgement through the local TTS backend.
    func speak(_ text: String) async throws

    /// Immediately stops TTS playback and drops queued audio.
    func stopSpeaking() async

    func isSpeaking() async -> Bool

    /// Reversibly lowers or restores TTS playback volume during suspected
    /// barge-in so backchannels do not destroy an in-progress reply.
    func setPlaybackDucking(_ ducked: Bool) async

    /// Temporarily releases the microphone while keeping models warm. Used by
    /// the five-minute idle sleep path.
    func pauseCapture() async

    /// Restarts microphone capture after `pauseCapture`.
    func resumeCapture() async throws
}

public extension VoiceReflexProtocol {
    func setPlaybackDucking(_ ducked: Bool) async {}
    func pauseCapture() async {}
    func resumeCapture() async throws {}
}
