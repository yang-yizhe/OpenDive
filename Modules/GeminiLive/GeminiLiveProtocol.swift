import Foundation

public struct GeminiLiveConfiguration: Sendable, Equatable {
    public var apiKey: String
    public var modelID: String
    public var baseURL: String
    public var thinkingLevel: GeminiThinkingLevel
    public var systemInstruction: String
    public var tools: [LiveToolDeclaration]
    public var idleDisconnectMinutes: Int

    public init(
        apiKey: String,
        modelID: String,
        baseURL: String = "",
        thinkingLevel: GeminiThinkingLevel = .minimal,
        systemInstruction: String,
        tools: [LiveToolDeclaration] = LiveToolCatalog.desktopTools(),
        idleDisconnectMinutes: Int = 3
    ) {
        self.apiKey = apiKey
        self.modelID = modelID
        self.baseURL = baseURL
        self.thinkingLevel = thinkingLevel
        self.systemInstruction = systemInstruction
        self.tools = tools
        self.idleDisconnectMinutes = idleDisconnectMinutes
    }
}

public enum GeminiLiveProtocolError: Error, LocalizedError, Equatable, Sendable {
    case invalidEndpoint(String)
    case missingAPIKey

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let value): return "Gemini Live WebSocket 地址无效：\(value)"
        case .missingAPIKey: return "请先配置 Gemini API Key。"
        }
    }
}

/// BidiGenerateContent wire codec. The transport uses `URLSessionWebSocketTask`
/// directly; no Google SDK is linked.
public enum GeminiLiveProtocol {
    public static let defaultEndpoint = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"

    public static func endpoint(baseURL: String, apiKey: String) throws -> URL {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GeminiLiveProtocolError.missingAPIKey
        }
        let raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = raw.isEmpty ? defaultEndpoint : raw
        guard var components = URLComponents(string: base),
              let scheme = components.scheme?.lowercased(),
              ["ws", "wss", "http", "https"].contains(scheme),
              components.host != nil
        else {
            throw GeminiLiveProtocolError.invalidEndpoint(base)
        }
        if scheme == "http" { components.scheme = "ws" }
        if scheme == "https" { components.scheme = "wss" }
        if components.path.isEmpty || components.path == "/" {
            components.path = "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "key" }
        items.append(URLQueryItem(name: "key", value: apiKey))
        components.queryItems = items
        guard let url = components.url else {
            throw GeminiLiveProtocolError.invalidEndpoint(base)
        }
        return url
    }

    public static func websocketRequest(
        configuration: GeminiLiveConfiguration,
        resumptionHandle: String? = nil
    ) throws -> URLRequest {
        // The Live API requires `setup` to be the first *WebSocket message*
        // after the upgrade. Putting it in the HTTP upgrade body causes Google
        // to reject the handshake (seen in OpenDive as a localized "resource
        // size exceeds maximum" error). The transport sends setup after
        // connect via `setupMessage(configuration:resumptionHandle:)`.
        _ = resumptionHandle
        var request = URLRequest(url: try endpoint(baseURL: configuration.baseURL, apiKey: configuration.apiKey))
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    public static func setupMessage(
        configuration: GeminiLiveConfiguration,
        resumptionHandle: String? = nil
    ) throws -> Data {
        let model = configuration.modelID.hasPrefix("models/")
            ? configuration.modelID
            : "models/\(configuration.modelID)"
        let functionDeclarations = configuration.tools.map(\.dictionary)
        var setup: [String: Any] = [
            "model": model,
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "thinkingConfig": [
                    "thinkingLevel": configuration.thinkingLevel.apiValue,
                ],
            ],
            "systemInstruction": [
                "parts": [["text": configuration.systemInstruction]],
            ],
            "tools": [
                ["functionDeclarations": functionDeclarations],
            ],
            "inputAudioTranscription": [:],
            "outputAudioTranscription": [:],
            "realtimeInputConfig": [
                "automaticActivityDetection": [
                    "disabled": false,
                ],
            ],
        ]
        if let resumptionHandle, !resumptionHandle.isEmpty {
            setup["sessionResumption"] = ["handle": resumptionHandle]
        }
        let body: [String: Any] = ["setup": setup]
        return try JSONSerialization.data(withJSONObject: body)
    }

    public static func mediaChunkMessage(data: Data, mimeType: String) throws -> Data {
        let body: [String: Any] = [
            "realtimeInput": [
                "mediaChunks": [
                    [
                        "mimeType": mimeType,
                        "data": data.base64EncodedString(),
                    ],
                ],
            ],
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    public static func clientContentMessage(text: String, turnComplete: Bool = true) throws -> Data {
        let body: [String: Any] = [
            "clientContent": [
                "turns": [
                    [
                        "role": "user",
                        "parts": [["text": text]],
                    ],
                ],
                "turnComplete": turnComplete,
            ],
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    public static func toolResponseMessage(
        callID: String?,
        name: String,
        response: JSONValue
    ) throws -> Data {
        var responseObject: [String: Any] = [:]
        switch response {
        case .object(let object):
            for (key, value) in object {
                responseObject[key] = any(from: value)
            }
        default:
            responseObject["result"] = any(from: response)
        }
        var functionResponse: [String: Any] = [
            "name": name,
            "response": responseObject,
        ]
        if let callID { functionResponse["id"] = callID }
        let body: [String: Any] = [
            "toolResponse": [
                "functionResponses": [functionResponse],
            ],
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    public static func interruptMessage() throws -> Data {
        // Client-side barge-in acknowledgement; the server already suppresses
        // model output when the user interrupts.
        try JSONSerialization.data(withJSONObject: ["clientContent": ["turnComplete": false]])
    }

    public static func parseServerMessage(_ message: String) -> [LiveSessionEvent] {
        guard let data = message.data(using: .utf8),
              let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              let object = root.objectValue
        else { return [] }
        return parseServerValue(object)
    }

    public static func parseServerMessage(_ data: Data) -> [LiveSessionEvent] {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              let object = root.objectValue
        else { return [] }
        return parseServerValue(object)
    }

    private static func parseServerValue(_ object: [String: JSONValue]) -> [LiveSessionEvent] {
        var events: [LiveSessionEvent] = []
        if object["setupComplete"] != nil {
            events.append(.ready(inputSampleRate: 16_000, outputSampleRate: 24_000))
        }
        if let serverContent = object["serverContent"]?.objectValue {
            if serverContent["interrupted"]?.boolValue == true {
                events.append(.interrupted)
            }
            var hadModelText = false
            if let parts = serverContent["modelTurn"]?["parts"]?.arrayValue {
                for part in parts {
                    if part["thought"]?.boolValue == true { continue }
                    if let inline = part["inlineData"]?.objectValue,
                       let encoded = inline["data"]?.stringValue,
                       let audio = Data(base64Encoded: encoded)
                    {
                        events.append(.outputAudio(audio))
                    }
                    if let text = part["text"]?.stringValue, !text.isEmpty {
                        hadModelText = true
                        events.append(.assistantTextDelta(text))
                    }
                }
            }
            if !hadModelText,
               let outputText = serverContent["outputTranscription"]?["text"]?.stringValue,
               !outputText.isEmpty
            {
                events.append(.assistantTextDelta(outputText))
            }
            if let inputText = serverContent["inputTranscription"]?["text"]?.stringValue,
               !inputText.isEmpty
            {
                events.append(.userTextDelta(inputText))
            }
            if serverContent["turnComplete"]?.boolValue == true {
                events.append(.turnComplete)
            }
        }
        if let functionCalls = object["toolCall"]?["functionCalls"]?.arrayValue {
            for call in functionCalls {
                let name = call["name"]?.stringValue ?? ""
                guard !name.isEmpty else { continue }
                let id = call["id"]?.stringValue ?? UUID().uuidString
                let args = call["args"] ?? .object([:])
                events.append(.toolCall(id: id, name: name, arguments: args))
            }
        }
        if let cancellation = object["toolCallCancellation"]?.objectValue,
           let ids = cancellation["ids"]?.arrayValue
        {
            events.append(.toolCallCancellation(ids.compactMap(\.stringValue)))
        }
        if let resumption = object["sessionResumptionUpdate"]?.objectValue,
           let handle = resumption["newHandle"]?.stringValue,
           !handle.isEmpty
        {
            events.append(.sessionResumption(handle: handle))
        }
        if object["goAway"] != nil {
            events.append(.goAway)
        }
        if let error = object["error"]?.objectValue {
            let message = error["message"]?.stringValue ?? "Gemini Live 服务端错误"
            events.append(.failure(friendlyErrorMessage(message)))
        }
        return events
    }

    /// Google returns billing/quota problems as English server or WebSocket
    /// close messages. Make the actionable ones readable in the UI.
    public static func friendlyErrorMessage(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("prepayment credits are depleted")
            || lower.contains("credits are depleted")
        {
            return "Gemini 项目预付费额度已用完。请在 Google AI Studio 的项目中充值/绑定付款方式后重试。原始错误：\(message)"
        }
        if lower.contains("billing") && (lower.contains("not enabled") || lower.contains("disabled")) {
            return "Gemini 项目未启用计费。请在 Google Cloud/AI Studio 项目里启用 Billing 后重试。原始错误：\(message)"
        }
        return message
    }

    private static func any(from value: JSONValue) -> Any {
        switch value {
        case .null: return NSNull()
        case .bool(let value): return value
        case .number(let value): return value
        case .string(let value): return value
        case .array(let value): return value.map(any(from:))
        case .object(let value): return value.mapValues(any(from:))
        }
    }
}
