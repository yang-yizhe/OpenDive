import CoreML
import Foundation

public enum SmartTurnModelError: Error, LocalizedError, Equatable {
    case notDownloaded
    case invalidAudioSize(Int)
    case downloadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notDownloaded:
            return "Smart Turn v3.2 CoreML 模型尚未下载"
        case .invalidAudioSize(let count):
            return "Smart Turn 输入音频长度无效：\(count)"
        case .downloadFailed(let message):
            return "Smart Turn v3.2 模型下载失败：\(message)"
        }
    }
}

/// Pipecat Smart Turn v3.2 (CoreML, 8M parameters, 16.8 MB) end-of-turn
/// classifier. The compiled model embeds its Whisper log-mel front-end, so the
/// caller supplies raw 16 kHz mono PCM; shorter turns are zero-padded at the
/// front and longer turns keep the last eight seconds.
public final class SmartTurnModel: @unchecked Sendable {
    public static let windowSamples = 128_000
    public static let defaultThreshold: Float = 0.5

    private let model: MLModel

    private init(model: MLModel) {
        self.model = model
    }

    public static func load() async throws -> SmartTurnModel {
        let url = try await modelDirectory()
        return try load(from: url)
    }

    /// Loads the compiled model directly; used by tests and by the voice engine
    /// after `ensureDownloaded`.
    public static func load(from directory: URL) throws -> SmartTurnModel {
        let modelURL = directory.appendingPathComponent("smart_turn.mlmodelc", isDirectory: true)
        let configuration = MLModelConfiguration()
        // CPU-only avoids ANE recompilation stalls and is comfortably fast for
        // an 8M-parameter model; the model runs once per candidate endpoint.
        configuration.computeUnits = .cpuOnly
        let model = try MLModel(contentsOf: modelURL, configuration: configuration)
        return SmartTurnModel(model: model)
    }

    /// Returns a probability in 0...1 that the speaker has finished their turn.
    public func predict(samples: [Float]) throws -> Float {
        guard !samples.isEmpty else {
            throw SmartTurnModelError.invalidAudioSize(0)
        }
        let input = try MLMultiArray(
            shape: [1, NSNumber(value: Self.windowSamples)],
            dataType: .float32
        )
        let pointer = input.dataPointer.bindMemory(to: Float.self, capacity: Self.windowSamples)
        let tail = samples.count > Self.windowSamples
            ? Array(samples.suffix(Self.windowSamples))
            : samples
        let offset = Self.windowSamples - tail.count
        if offset > 0 {
            pointer.advanced(by: 0).initialize(repeating: 0, count: offset)
        }
        for (index, sample) in tail.enumerated() {
            pointer[offset + index] = sample
        }
        let output = try model.prediction(
            from: MLDictionaryFeatureProvider(dictionary: ["audio": input])
        )
        guard let probability = output.featureValue(for: "probability")?.multiArrayValue?[0].floatValue
        else {
            throw SmartTurnModelError.invalidAudioSize(samples.count)
        }
        return min(max(probability, 0), 1)
    }

    // MARK: - Automatic download / cache

    /// Application Support/OpenDive/Models/SmartTurn-v3.2. Keeping the model
    /// outside the app bundle lets updates and the download cache be managed
    /// independently; it is never removed on app shutdown.
    public static func cacheDirectory() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("OpenDive", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
            .appendingPathComponent("SmartTurn-v3.2", isDirectory: true)
    }

    public static func isDownloaded() -> Bool {
        let directory = cacheDirectory()
        let required = [
            "smart_turn.mlmodelc/coremldata.bin",
            "smart_turn.mlmodelc/model.mil",
            "smart_turn.mlmodelc/analytics/coremldata.bin",
            "smart_turn.mlmodelc/weights/weight.bin",
        ]
        return required.allSatisfy {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
    }

    public static func ensureDownloaded() async throws {
        try await SmartTurnDownloadCoordinator.shared.ensureDownloaded()
    }

    fileprivate static func downloadModelIfNeeded() async throws {
        if isDownloaded() { return }
        let files = [
            "smart_turn.mlmodelc/coremldata.bin",
            "smart_turn.mlmodelc/model.mil",
            "smart_turn.mlmodelc/analytics/coremldata.bin",
            "smart_turn.mlmodelc/weights/weight.bin",
            "config.json",
            "LICENSE",
        ]
        let bases = [
            "https://huggingface.co/aufklarer/Smart-Turn-v3.2-CoreML/resolve/main/",
            "https://hf-mirror.com/aufklarer/Smart-Turn-v3.2-CoreML/resolve/main/",
        ]
        var lastError: Error?
        for base in bases {
            do {
                try await download(files: files, base: base)
                if isDownloaded() {
                    await OpenDiveDiagnosticsLog.shared.record("smart_turn.downloaded", ["source": base])
                    return
                }
            } catch {
                lastError = error
            }
        }
        let message = lastError?.localizedDescription ?? "所有下载源均不可用"
        await OpenDiveDiagnosticsLog.shared.record("smart_turn.download_failed", ["error": message])
        throw SmartTurnModelError.downloadFailed(message)
    }

    private static func download(files: [String], base: String) async throws {
        let directory = cacheDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        for file in files {
            guard let url = URL(string: base + file) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            let (temporaryURL, response) = try await session.download(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let destination = directory.appendingPathComponent(file)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
        }
    }

    private static func modelDirectory() async throws -> URL {
        try await ensureDownloaded()
        return cacheDirectory()
    }
}


/// Serializes the automatic download so app-launch prefetch and voice start do
/// not write the same model files concurrently.
private actor SmartTurnDownloadCoordinator {
    static let shared = SmartTurnDownloadCoordinator()
    private var inFlight: Task<Void, Error>?

    func ensureDownloaded() async throws {
        if SmartTurnModel.isDownloaded() { return }
        if let task = inFlight {
            try await task.value
            return
        }
        let task = Task { try await SmartTurnModel.downloadModelIfNeeded() }
        inFlight = task
        defer { inFlight = nil }
        try await task.value
    }
}
