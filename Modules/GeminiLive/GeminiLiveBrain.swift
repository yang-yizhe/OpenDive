import Foundation

/// Native full-duplex Gemini Live session. The "brain" name mirrors the
/// BrainProvider abstraction; underneath it owns a URLSessionWebSocketTask
/// transport, AVAudioEngine pipeline and the shared LiveVoiceSessionController
/// which reuses OpenDive's existing desktop tools and Set-of-Mark perception.
@MainActor
public final class GeminiLiveBrain {
    public let session: LiveVoiceSessionController
    public let configuration: GeminiLiveConfiguration

    public init(
        configuration: GeminiLiveConfiguration,
        transportOverride: (any LiveSessionTransportProtocol)? = nil,
        audio: any LiveAudioPipelineProtocol = LiveAudioPipeline(),
        executor: any ActionExecutorProtocol,
        perception: any PerceptionProtocol,
        overlay: any OverlayManagerProtocol,
        safetyGuard: any SafetyGuardProtocol = LocalSafetyGuard(),
        emergencyMonitor: (any EmergencyMonitorProtocol)? = nil,
        telemetry: TelemetryTracker? = nil,
        mode: ExecutionMode = .drive,
        onHUD: @escaping @Sendable (HUDState) async -> Void = { _ in },
        onLog: @escaping @Sendable (String, AppLogEntry.Level) async -> Void = { _, _ in }
    ) {
        self.configuration = configuration
        let transport = transportOverride ?? GeminiLiveTransport(configuration: configuration)
        self.session = LiveVoiceSessionController(
            transport: transport,
            audio: audio,
            executor: executor,
            perception: perception,
            overlay: overlay,
            safetyGuard: safetyGuard,
            emergencyMonitor: emergencyMonitor,
            telemetry: telemetry,
            mode: mode,
            idleTimeoutSeconds: TimeInterval(max(1, configuration.idleDisconnectMinutes) * 60),
            onHUD: onHUD,
            onLog: onLog
        )
        session.idleHandler = { [weak self] in
            await self?.session.suspendForIdle(
                reason: .liveSessionIdle,
                message: "Gemini Live 已因空闲断开以节省费用；点击刘海或重新开启语音即可恢复"
            )
        }
    }

    public func start() async {
        await session.start()
    }

    public func stop() async {
        await session.stop()
    }

    public func hardStop() async {
        await session.hardStop(reason: .emergencyStop, message: "已急停 Gemini Live 会话")
    }

    public func setMode(_ mode: ExecutionMode) async {
        await session.setMode(mode)
    }

    public func wake() async throws {
        if session.isSuspended {
            try await session.resumeFromIdle()
        } else if !session.isRunning {
            await session.start()
        }
    }

    /// Opens a WebSocket, sends setup and waits for setupComplete. Used by the
    /// Settings "测试 WebSocket 握手" button; does not start microphone capture.
    public static func testHandshake(
        configuration: GeminiLiveConfiguration,
        timeout: TimeInterval = 12
    ) async throws -> TimeInterval {
        let clock = ContinuousClock()
        let started = clock.now
        let transport = GeminiLiveTransport(configuration: configuration)
        do {
            try await transport.connect()
            let ready = try await withThrowingTaskGroup(of: Bool.self) { group in
                group.addTask {
                    for await event in transport.events {
                        switch event {
                        case .ready:
                            return true
                        case .failure(let message):
                            throw GeminiLiveHandshakeError.server(message)
                        case .disconnected(let message):
                            throw GeminiLiveHandshakeError.server(message ?? "连接已关闭")
                        default:
                            continue
                        }
                    }
                    return false
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeout))
                    throw GeminiLiveHandshakeError.timeout
                }
                let first = try await group.next() ?? false
                group.cancelAll()
                return first
            }
            await transport.disconnect()
            guard ready else { throw GeminiLiveHandshakeError.noSetupComplete }
            let duration = started.duration(to: clock.now)
            let seconds = Double(duration.components.seconds)
                + Double(duration.components.attoseconds) / 1_000_000_000_000_000_000
            return seconds * 1_000
        } catch {
            await transport.disconnect()
            throw error
        }
    }
}

public enum GeminiLiveHandshakeError: Error, LocalizedError, Equatable, Sendable {
    case timeout
    case noSetupComplete
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .timeout: return "WebSocket 握手超时（未收到 setupComplete）"
        case .noSetupComplete: return "WebSocket 已关闭，未完成 setupComplete"
        case .server(let message): return "Gemini Live 返回错误：\(message)"
        }
    }
}
