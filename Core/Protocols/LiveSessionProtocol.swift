import Foundation

/// Normalized events produced by the optional cloud live transport.
public enum LiveSessionEvent: Sendable, Equatable {
    case ready(inputSampleRate: Int, outputSampleRate: Int)
    case outputAudio(Data)
    case assistantTextDelta(String)
    case assistantTextFinal(String)
    case userTextDelta(String)
    case userTextFinal(String)
    case toolCall(id: String, name: String, arguments: JSONValue)
    case toolCallCancellation([String])
    case interrupted
    case sessionResumption(handle: String)
    case goAway
    case turnComplete
    case disconnected(String?)
    case failure(String)
}

/// Unified transport seam for Gemini Live.
public protocol LiveSessionTransportProtocol: Sendable {
    var events: AsyncStream<LiveSessionEvent> { get }
    var supportsVideoFrames: Bool { get }

    func connect() async throws
    func disconnect() async
    func sendAudio(_ pcm16k: Data) async throws
    func sendText(_ text: String, respond: Bool) async throws
    func sendToolResponse(callID: String?, name: String, response: JSONValue) async throws
    func sendVideoFrame(_ jpeg: Data) async throws
}

public extension LiveSessionTransportProtocol {
    var supportsVideoFrames: Bool { false }
    func sendVideoFrame(_ jpeg: Data) async throws {}
}
