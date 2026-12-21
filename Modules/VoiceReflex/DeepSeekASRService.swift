import Foundation

public struct ASRConfiguration: Sendable, Equatable {
    public let baseURL: String
    public let apiKey: String?
    public let preferCloudASR: Bool

    public init(baseURL: String, apiKey: String?, preferCloudASR: Bool = true) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.preferCloudASR = preferCloudASR
    }

    public static let disabled = ASRConfiguration(baseURL: "", apiKey: nil, preferCloudASR: false)

    /// Returns the DeepSeek `/v1/tools/asr` endpoint URL when a DeepSeek key
    /// and official/compatible base URL are configured.
    public var deepSeekASRURL: URL? {
        guard preferCloudASR,
              let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty
        else {
            return nil
        }
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let parsed = URL(string: trimmed),
              let host = parsed.host?.lowercased(),
              host.contains("deepseek.com")
        else {
            return nil
        }
        return URL(string: "https://api.deepseek.com/v1/tools/asr")
    }
}

/// Encodes 16 kHz mono Float32 samples into a standard 16-bit PCM WAV file.
public enum WAVEncoder {
    public static func encodePCM16Mono(samples: [Float], sampleRate: Int = 16_000) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize

        var data = Data()
        data.reserveCapacity(44 + Int(dataSize))

        data.append(contentsOf: "RIFF".utf8)
        appendLE(&data, chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(&data, UInt32(16))
        appendLE(&data, UInt16(1)) // PCM
        appendLE(&data, numChannels)
        appendLE(&data, UInt32(sampleRate))
        appendLE(&data, byteRate)
        appendLE(&data, blockAlign)
        appendLE(&data, bitsPerSample)
        data.append(contentsOf: "data".utf8)
        appendLE(&data, dataSize)

        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample))
            let scaled = Int16((clamped * 32_767.0).rounded())
            appendLE(&data, UInt16(bitPattern: scaled))
        }
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

/// High-accuracy speech-to-text client backed by DeepSeek's official
/// `POST https://api.deepseek.com/v1/tools/asr` endpoint.
public enum DeepSeekASRService {
    private struct ASRResponse: Decodable {
        let requestID: String?
        let text: String?
        let durationMs: Int?

        enum CodingKeys: String, CodingKey {
            case requestID = "request_id"
            case text
            case durationMs = "duration_ms"
        }
    }

    public static func transcribe(
        samples: [Float],
        sampleRate: Int = 16_000,
        configuration: ASRConfiguration,
        session: URLSession = .shared
    ) async throws -> String? {
        guard !samples.isEmpty,
              let url = configuration.deepSeekASRURL,
              let apiKey = configuration.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty
        else {
            return nil
        }

        let wavData = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: sampleRate)
        let boundary = "OpenDiveASR-\(UUID().uuidString)"

        var body = Data()
        body.reserveCapacity(wavData.count + 256)
        body.append(contentsOf: "--\(boundary)\r\n".utf8)
        body.append(contentsOf: "Content-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\n".utf8)
        body.append(contentsOf: "Content-Type: audio/wav\r\n\r\n".utf8)
        body.append(wavData)
        body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let clock = ContinuousClock()
        let start = clock.now
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw VoiceReflexError.transcriptionFailed("DeepSeek ASR HTTP \(status)")
        }

        let decoded = try JSONDecoder().decode(ASRResponse.self, from: data)
        let text = decoded.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let elapsed = start.duration(to: clock.now)
        let latencyMs = Double(elapsed.components.seconds) * 1000
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000
        await OpenDiveDiagnosticsLog.shared.record(
            "asr.deepseek",
            [
                "latency_ms": String(format: "%.1f", latencyMs),
                "audio_ms": String(format: "%.0f", Double(samples.count) / Double(sampleRate) * 1000),
                "chars": String(text.count),
            ]
        )
        return text.isEmpty ? nil : text
    }
}
