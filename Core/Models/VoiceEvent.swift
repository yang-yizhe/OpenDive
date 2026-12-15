import Foundation

/// Events emitted by the on-device voice reflex layer.
public enum VoiceEvent: Sendable, Equatable {
    /// Continuous human speech while the assistant is executing or speaking.
    case bargeInDetected
    /// Speculative transcript emitted roughly every 250 ms while the user speaks.
    case partialTranscript(String)
    /// Natural end-of-utterance transcript.
    case finalTranscript(String)
    /// VAD observed enough trailing silence to close the current utterance.
    case vadSilence
    /// Normalized (0...1) microphone/TTS RMS used by the island waveform.
    case audioLevel(Float)
    /// Smart Turn v3.2 endpoint decision, surfaced to the diagnostics panel.
    case smartTurnDecision(probability: Float, latencyMS: Double, finished: Bool, reason: String)
}
