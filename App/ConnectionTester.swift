import Foundation

public struct ConnectionTestResult: Sendable, Equatable {
    public let success: Bool
    public let ttftMs: Double?
    public let message: String
    public let model: String
    public let provider: ProviderPreset

    public init(
        success: Bool,
        ttftMs: Double?,
        message: String,
        model: String,
        provider: ProviderPreset
    ) {
        self.success = success
        self.ttftMs = ttftMs
        self.message = message
        self.model = model
        self.provider = provider
    }
}

/// Sends a tiny streaming request (`max_tokens: 5`) and reports the measured
/// time to the first generated token, or a concrete, user-readable error.
public struct ConnectionTester: Sendable {
    public let timeout: TimeInterval

    public init(timeout: TimeInterval = 25) {
        self.timeout = timeout
    }

    public func test(configuration: BrainConfiguration) async -> ConnectionTestResult {
        let model = configuration.modelID
        let provider = configuration.preset
        let validated: BrainConfiguration
        do {
            validated = try configuration.validated()
        } catch {
            return ConnectionTestResult(
                success: false,
                ttftMs: nil,
                message: error.localizedDescription,
                model: model,
                provider: provider
            )
        }

        let request: URLRequest
        do {
            request = try Self.makeRequest(configuration: validated)
        } catch {
            return ConnectionTestResult(
                success: false,
                ttftMs: nil,
                message: error.localizedDescription,
                model: model,
                provider: provider
            )
        }

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.timeoutIntervalForRequest = timeout
        sessionConfiguration.timeoutIntervalForResource = timeout + 5
        sessionConfiguration.waitsForConnectivity = false
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: sessionConfiguration)
        defer { session.invalidateAndCancel() }

        let clock = ContinuousClock()
        let started = clock.now

        do {
            let (bytes, response) = try await session.bytes(for: request)
            let http = response as? HTTPURLResponse
            let statusCode = http?.statusCode ?? 0
            let mime = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()

            guard (200...299).contains(statusCode) else {
                let body = try await Self.readPrefix(bytes, limit: 16_384)
                let detail = Self.apiErrorMessage(from: body) ?? Self.shortBody(body)
                let elapsed = Self.milliseconds(since: started, clock: clock)
                let prefix = statusCode == 401 || statusCode == 403 ? "认证失败" : "请求失败"
                return ConnectionTestResult(
                    success: false,
                    ttftMs: elapsed,
                    message: "\(prefix)（HTTP \(statusCode)）：\(detail)",
                    model: validated.modelID,
                    provider: validated.preset
                )
            }

            if mime.contains("text/event-stream") {
                for try await line in bytes.lines {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard trimmed.hasPrefix("data:") else { continue }
                    let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if payload == "[DONE]" {
                        break
                    }
                    guard let data = payload.data(using: .utf8),
                          let chunk = try? JSONDecoder().decode(SSEProbeChunk.self, from: data)
                    else {
                        continue
                    }
                    if let message = chunk.error?.message, !message.isEmpty {
                        let elapsed = Self.milliseconds(since: started, clock: clock)
                        return ConnectionTestResult(
                            success: false,
                            ttftMs: elapsed,
                            message: "服务端返回错误：\(message)",
                            model: validated.modelID,
                            provider: validated.preset
                        )
                    }
                    let delta = chunk.choices?.first?.delta
                    let token = delta?.content ?? delta?.reasoningContent ?? delta?.reasoning ?? ""
                    if !token.isEmpty || chunk.choices?.first?.finishReason != nil {
                        let elapsed = Self.milliseconds(since: started, clock: clock)
                        return ConnectionTestResult(
                            success: true,
                            ttftMs: elapsed,
                            message: "连接成功，首字延迟 \(Int(elapsed.rounded())) ms",
                            model: validated.modelID,
                            provider: validated.preset
                        )
                    }
                }
                return ConnectionTestResult(
                    success: false,
                    ttftMs: Self.milliseconds(since: started, clock: clock),
                    message: "流式响应已结束，但未收到任何 token。请确认该端点支持 stream=true。",
                    model: validated.modelID,
                    provider: validated.preset
                )
            } else {
                let body = try await Self.readPrefix(bytes, limit: 131_072)
                let elapsed = Self.milliseconds(since: started, clock: clock)
                if let chunk = try? JSONDecoder().decode(SSEProbeChunk.self, from: Data(body.utf8)) {
                    if let message = chunk.error?.message, !message.isEmpty {
                        return ConnectionTestResult(
                            success: false,
                            ttftMs: elapsed,
                            message: "服务端返回错误：\(message)",
                            model: validated.modelID,
                            provider: validated.preset
                        )
                    }
                    if let choice = chunk.choices?.first {
                        let content = choice.message?.content ?? choice.delta?.content ?? ""
                        if !content.isEmpty || choice.finishReason != nil {
                            return ConnectionTestResult(
                                success: true,
                                ttftMs: elapsed,
                                message: "连接成功（非流式响应），请求耗时 \(Int(elapsed.rounded())) ms",
                                model: validated.modelID,
                                provider: validated.preset
                            )
                        }
                    }
                }
                return ConnectionTestResult(
                    success: false,
                    ttftMs: elapsed,
                    message: "端点返回了无法识别的响应：\(Self.shortBody(body))",
                    model: validated.modelID,
                    provider: validated.preset
                )
            }
        } catch is CancellationError {
            return ConnectionTestResult(
                success: false,
                ttftMs: Self.milliseconds(since: started, clock: clock),
                message: "测试已取消。",
                model: validated.modelID,
                provider: validated.preset
            )
        } catch let error as URLError {
            let elapsed = Self.milliseconds(since: started, clock: clock)
            let message: String
            switch error.code {
            case .timedOut:
                message = "请求超时（超过 \(Int(timeout)) 秒），请检查网络、Base URL 或代理。"
            case .notConnectedToInternet:
                message = "网络不可用，请检查网络连接。"
            case .cannotFindHost, .dnsLookupFailed:
                message = "无法解析主机名，请检查 Base URL。"
            case .cannotConnectToHost:
                message = "无法连接到服务器，请确认端点已启动且地址/端口正确。"
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                message = "TLS 证书校验失败：\(error.localizedDescription)"
            default:
                message = "网络错误：\(error.localizedDescription)"
            }
            return ConnectionTestResult(
                success: false,
                ttftMs: elapsed,
                message: message,
                model: validated.modelID,
                provider: validated.preset
            )
        } catch {
            return ConnectionTestResult(
                success: false,
                ttftMs: Self.milliseconds(since: started, clock: clock),
                message: "测试失败：\(error.localizedDescription)",
                model: validated.modelID,
                provider: validated.preset
            )
        }
    }

    public static func makeRequest(configuration: BrainConfiguration) throws -> URLRequest {
        let validated = try configuration.validated()
        let url = try BrainEndpoint.chatCompletionsURL(baseURL: validated.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key = validated.apiKey, !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        if validated.preset == .openRouter {
            request.setValue("OpenDive", forHTTPHeaderField: "X-Title")
        }
        var body: [String: Any] = [
            "model": validated.modelID,
            "messages": [
                ["role": "user", "content": "ping"],
            ],
            "max_tokens": 5,
            "temperature": 0,
            "stream": true,
        ]
        switch validated.preset {
        case .deepSeekOfficial:
            body["thinking"] = [
                "type": validated.reasoningMode == .fast ? "disabled" : "enabled",
            ]
        case .openRouter, .custom:
            body["reasoning_effort"] = validated.reasoningMode == .fast ? "low" : "high"
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func readPrefix(_ bytes: URLSession.AsyncBytes, limit: Int) async throws -> String {
        var data = Data()
        data.reserveCapacity(min(limit, 8192))
        for try await byte in bytes {
            data.append(byte)
            if data.count >= limit {
                break
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func apiErrorMessage(from body: String) -> String? {
        guard let data = body.data(using: .utf8),
              let chunk = try? JSONDecoder().decode(SSEProbeChunk.self, from: data)
        else {
            return nil
        }
        return chunk.error?.message ?? chunk.message
    }

    private static func shortBody(_ body: String) -> String {
        let singleLine = body
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return "空响应" }
        return singleLine.count > 300 ? String(singleLine.prefix(300)) + "…" : singleLine
    }

    private static func milliseconds(since start: ContinuousClock.Instant, clock: ContinuousClock) -> Double {
        let duration = start.duration(to: clock.now)
        let seconds = Double(duration.components.seconds)
        let attoseconds = Double(duration.components.attoseconds) / 1_000_000_000_000_000_000
        return (seconds + attoseconds) * 1000
    }
}

private struct SSEProbeChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable {
            let content: String?
            let reasoningContent: String?
            let reasoning: String?
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case content
                case reasoningContent = "reasoning_content"
                case reasoning
                case finishReason = "finish_reason"
            }
        }

        struct Message: Decodable {
            let content: String?
        }

        let delta: Delta?
        let message: Message?
        let finishReason: String?

        enum CodingKeys: String, CodingKey {
            case delta
            case message
            case finishReason = "finish_reason"
        }
    }

    struct APIError: Decodable {
        let message: String?
    }

    let choices: [Choice]?
    let error: APIError?
    let message: String?
}
