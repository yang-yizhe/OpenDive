import Foundation

/// Hybrid perception: AX tree diff by default, window screenshots only when
/// requested or when the active surface looks sparse/canvas-like.
public protocol PerceptionProtocol: Sendable {
    func capture(_ request: PerceptionRequest) async throws -> PerceptionPayload

    /// Drops cached diff state so the next capture is a complete snapshot.
    func reset() async

    /// Captures only the current active window image, respecting privacy
    /// exclusions. Returns nil when capture is unavailable or blocked.
    func captureScreenshot() async -> Data?

    /// Starts the low-frame-rate background visual change monitor (2 FPS).
    func startBackgroundMonitoring() async

    /// Stops the background visual change monitor.
    func stopBackgroundMonitoring() async

    /// Latest 160×90 visual change state, when the implementation supports it.
    func currentScreenState() async -> ScreenCaptureState?
}

extension PerceptionProtocol {
    public func startBackgroundMonitoring() async {}
    public func stopBackgroundMonitoring() async {}
    public func currentScreenState() async -> ScreenCaptureState? { nil }
}
