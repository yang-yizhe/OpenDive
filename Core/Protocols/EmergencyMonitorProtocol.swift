import Foundation

/// Global emergency-stop / physical-takeover monitor.
public protocol EmergencyMonitorProtocol: Sendable {
    func events() -> AsyncStream<EmergencySignal>
    func start() async throws
    func stop() async
    func setMode(_ mode: ExecutionMode) async
}
