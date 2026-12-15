import Foundation

public struct GeminiHandshakeResult: Sendable, Equatable {
    public let success: Bool
    public let latencyMs: Double?
    public let message: String

    public init(success: Bool, latencyMs: Double?, message: String) {
        self.success = success
        self.latencyMs = latencyMs
        self.message = message
    }
}
