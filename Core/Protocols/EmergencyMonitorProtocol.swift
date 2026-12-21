import Foundation

/// Global emergency-stop / physical-takeover monitor.
public protocol EmergencyMonitorProtocol: Sendable {
    func events() -> AsyncStream<EmergencySignal>
    func start() async throws
    func stop() async
    func setMode(_ mode: ExecutionMode) async
    func setAnnotating(_ annotating: Bool) async
}

public extension EmergencyMonitorProtocol {
    func setAnnotating(_ annotating: Bool) async {}
}
