import Foundation

/// Native URLSessionWebSocketTask transport for Gemini BidiGenerateContent.
public actor GeminiLiveTransport: LiveSessionTransportProtocol {
    public nonisolated let events: AsyncStream<LiveSessionEvent>
    private let continuation: AsyncStream<LiveSessionEvent>.Continuation
    private let configuration: GeminiLiveConfiguration
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var resumptionHandle: String?
    private var connectionID = UUID()

    public nonisolated var supportsVideoFrames: Bool { true }

    public init(configuration: GeminiLiveConfiguration) {
        self.configuration = configuration
        let pair = AsyncStream<LiveSessionEvent>.makeStream()
        self.events = pair.stream
        self.continuation = pair.continuation
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.waitsForConnectivity = false
        sessionConfiguration.timeoutIntervalForRequest = 30
        self.session = URLSession(configuration: sessionConfiguration)
    }

    public func connect() async throws {
        receiveTask?.cancel()
        receiveTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil

        let request = try GeminiLiveProtocol.websocketRequest(
            configuration: configuration,
            resumptionHandle: resumptionHandle
        )
        let setup = try GeminiLiveProtocol.setupMessage(
            configuration: configuration,
            resumptionHandle: resumptionHandle
        )
        let socket = session.webSocketTask(with: request)
        self.task = socket
        let id = UUID()
        self.connectionID = id
        socket.resume()
        receiveTask = Task { [weak self] in
            await self?.receiveLoop(socket: socket, connectionID: id)
        }
        // First message after the WebSocket upgrade, as required by the
        // BidiGenerateContent protocol.
        guard let setupString = String(data: setup, encoding: .utf8) else {
            throw TransportError.encoding
        }
        try await socket.send(.string(setupString))
    }

    public func disconnect() async {
        receiveTask?.cancel()
        receiveTask = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        connectionID = UUID()
    }

    public func sendAudio(_ pcm16k: Data) async throws {
        guard !pcm16k.isEmpty else { return }
        let message = try GeminiLiveProtocol.mediaChunkMessage(
            data: pcm16k,
            mimeType: "audio/pcm;rate=16000"
        )
        try await send(message)
    }

    public func sendVideoFrame(_ jpeg: Data) async throws {
        guard !jpeg.isEmpty else { return }
        let message = try GeminiLiveProtocol.mediaChunkMessage(
            data: jpeg,
            mimeType: "image/jpeg"
        )
        try await send(message)
    }

    public func sendText(_ text: String, respond: Bool = true) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let message = try GeminiLiveProtocol.clientContentMessage(text: trimmed)
        try await send(message)
    }

    public func sendToolResponse(
        callID: String?,
        name: String,
        response: JSONValue
    ) async throws {
        let message = try GeminiLiveProtocol.toolResponseMessage(
            callID: callID,
            name: name,
            response: response
        )
        try await send(message)
    }

    private func send(_ data: Data) async throws {
        guard let task else { throw TransportError.notConnected }
        guard let string = String(data: data, encoding: .utf8) else {
            throw TransportError.encoding
        }
        try await task.send(.string(string))
    }

    private func receiveLoop(socket: URLSessionWebSocketTask, connectionID id: UUID) async {
        while !Task.isCancelled, connectionID == id {
            do {
                let message = try await socket.receive()
                guard connectionID == id else { return }
                switch message {
                case .string(let text):
                    emit(GeminiLiveProtocol.parseServerMessage(text))
                case .data(let data):
                    emit(GeminiLiveProtocol.parseServerMessage(data))
                @unknown default:
                    break
                }
            } catch {
                guard connectionID == id, !Task.isCancelled else { return }
                // URLSession's localized NSError for a server-initiated close
                // is often just "Socket is not connected"; the actionable
                // reason (billing/quota/model errors) is in closeReason.
                let closeReason = socket.closeReason.flatMap { String(data: $0, encoding: .utf8) }
                let described: String
                if let closeReason, !closeReason.isEmpty {
                    described = "\(closeReason)（WebSocket close \(socket.closeCode.rawValue)）"
                } else {
                    described = error.localizedDescription
                }
                continuation.yield(.disconnected(GeminiLiveProtocol.friendlyErrorMessage(described)))
                return
            }
        }
    }

    private func emit(_ events: [LiveSessionEvent]) {
        for event in events {
            if case .sessionResumption(let handle) = event {
                resumptionHandle = handle
            }
            continuation.yield(event)
        }
    }

    public enum TransportError: Error, LocalizedError, Sendable {
        case notConnected
        case encoding

        public var errorDescription: String? {
            switch self {
            case .notConnected: return "Gemini Live WebSocket 尚未连接"
            case .encoding: return "无法编码 WebSocket 消息"
            }
        }
    }
}
