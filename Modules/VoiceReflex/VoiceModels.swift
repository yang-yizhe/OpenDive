import FluidAudio
import Foundation

public enum VoiceModelKind: String, CaseIterable, Sendable, Identifiable {
    case sileroVAD
    case localVQE
    case paraformerZh
    case kokoroMandarin

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sileroVAD: return "Silero VAD"
        case .localVQE: return "LocalVQE 回声消除"
        case .paraformerZh: return "Paraformer 本地流式语音识别"
        case .kokoroMandarin: return "Kokoro 中文语音合成"
        }
    }

    public var detail: String {
        switch self {
        case .sileroVAD:
            return "256 ms 帧级人声检测，用于自然停顿判句与抢跑触发。"
        case .localVQE:
            return "16 ms 实时 AEC / 降噪 / 去混响，参考本机 TTS 播放信号。"
        case .paraformerZh:
            return "Apple Silicon ANE 本地流式中英语音识别（INT8），零系统权限弹窗，边说边出字。"
        case .kokoroMandarin:
            return "Kokoro ANE 中文语音（默认关闭），仅在手动开启语音回复时使用。"
        }
    }

    public var approxSizeMB: Int {
        switch self {
        case .sileroVAD: return 2
        case .localVQE: return 19
        case .paraformerZh: return 145
        case .kokoroMandarin: return 330
        }
    }

    public var symbolName: String {
        switch self {
        case .sileroVAD: return "waveform"
        case .localVQE: return "speaker.wave.2"
        case .paraformerZh: return "waveform.badge.mic"
        case .kokoroMandarin: return "speaker.wave.3"
        }
    }
}

public struct VoiceModelStatus: Sendable, Equatable, Identifiable {
    public let kind: VoiceModelKind
    public let isCached: Bool

    public var id: String { kind.rawValue }

    public init(kind: VoiceModelKind, isCached: Bool) {
        self.kind = kind
        self.isCached = isCached
    }
}

public struct VoiceDownloadProgress: Sendable, Equatable {
    public let model: VoiceModelKind
    public let modelFraction: Double
    public let overallFraction: Double
    public let phase: String

    public init(
        model: VoiceModelKind,
        modelFraction: Double,
        overallFraction: Double,
        phase: String
    ) {
        self.model = model
        self.modelFraction = modelFraction
        self.overallFraction = overallFraction
        self.phase = phase
    }
}

public struct VoiceDownloadSources: Sendable, Equatable {
    public var mirror: ModelMirror
    public var customMirrorBaseURL: String

    public init(mirror: ModelMirror, customMirrorBaseURL: String = "") {
        self.mirror = mirror
        self.customMirrorBaseURL = customMirrorBaseURL
    }
}

public enum VoiceModelDownloadError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedMirrorBaseURL(String)
    case downloadIncomplete([VoiceModelKind])
    case integrityMismatch
    case integrityBaselineUnavailable

    public var errorDescription: String? {
        switch self {
        case .unsupportedMirrorBaseURL(let value):
            return "模型镜像地址无效（需要 http/https）：\(value)"
        case .downloadIncomplete(let kinds):
            return "以下模型的缓存文件未通过完整性检查：\(kinds.map(\.title).joined(separator: "、"))"
        case .integrityMismatch:
            return "模型缓存 SHA256 与首次下载时记录的基线不一致，请删除缓存后重新下载。"
        case .integrityBaselineUnavailable:
            return "尚未建立模型完整性基线。"
        }
    }
}

/// Cache locations used by FluidAudio 0.18.7.
public struct VoiceModelLocator: Sendable {
    public static let live = VoiceModelLocator()

    public let fluidAudioDirectory: URL
    public let ttsModelsDirectory: URL

    public init(fluidAudioDirectory: URL? = nil, ttsModelsDirectory: URL? = nil) {
        let fileManager = FileManager.default
        let appSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        self.fluidAudioDirectory = fluidAudioDirectory
            ?? appSupport.appendingPathComponent("FluidAudio", isDirectory: true)
        self.ttsModelsDirectory = ttsModelsDirectory
            ?? fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent(".cache/fluidaudio/Models", isDirectory: true)
    }

    public var modelsDirectory: URL {
        fluidAudioDirectory.appendingPathComponent("Models", isDirectory: true)
    }

    /// Directories that hold each model's downloaded artifacts.
    public func cacheDirectory(for kind: VoiceModelKind) -> URL {
        switch kind {
        case .sileroVAD:
            return modelsDirectory.appendingPathComponent("silero-vad", isDirectory: true)
        case .localVQE:
            return modelsDirectory.appendingPathComponent("localvqe", isDirectory: true)
        case .paraformerZh:
            return modelsDirectory.appendingPathComponent(
                Repo.paraformerLargeZh.folderName,
                isDirectory: true
            )
        case .kokoroMandarin:
            return ttsModelsDirectory
                .appendingPathComponent("kokoro-82m-coreml", isDirectory: true)
                .appendingPathComponent("ANE-zh", isDirectory: true)
        }
    }

    public func isCached(_ kind: VoiceModelKind) -> Bool {
        let fileManager = FileManager.default
        switch kind {
        case .sileroVAD:
            let model = cacheDirectory(for: kind)
                .appendingPathComponent("silero-vad-unified-256ms-v6.2.1.mlmodelc", isDirectory: true)
            return fileManager.fileExists(atPath: model.path)
        case .localVQE:
            let model = cacheDirectory(for: kind)
                .appendingPathComponent("localvqe-v1.3-4.8M-16ms.mlmodelc", isDirectory: true)
            return fileManager.fileExists(atPath: model.path)
        case .paraformerZh:
            return ParaformerModels.modelsExist(
                at: cacheDirectory(for: kind),
                precision: .int8
            )
        case .kokoroMandarin:
            return nonEmptyDirectory(cacheDirectory(for: kind))
        }
    }

    public func statuses() -> [VoiceModelStatus] {
        VoiceModelKind.allCases.map { VoiceModelStatus(kind: $0, isCached: isCached($0)) }
    }

    public var allModelsCached: Bool {
        VoiceModelKind.allCases.allSatisfy { isCached($0) }
    }

    public var missingModels: [VoiceModelKind] {
        VoiceModelKind.allCases.filter { !isCached($0) }
    }

    /// Minimal models required to open the microphone immediately.
    /// `paraformerZh` auto-downloads in the background if missing, and
    /// `kokoroMandarin` is only needed when the user turns voice reply on.
    public var missingRequiredModels: [VoiceModelKind] {
        [VoiceModelKind.sileroVAD, .localVQE].filter { !isCached($0) }
    }

    public func archiveDirectories() -> [URL] {
        VoiceModelKind.allCases.map { cacheDirectory(for: $0) }
    }

    private func nonEmptyDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else {
            return false
        }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return !entries.isEmpty
    }
}

public struct VoicePipelineConfiguration: Sendable {
    public var vadThreshold: Float
    public var minSilenceDuration: TimeInterval
    public var maxSpeechDuration: TimeInterval
    public var partialInterval: TimeInterval
    public var bargeInSustainedDuration: TimeInterval
    public var bargeInFrameSamples: Int
    public var referenceLeadMilliseconds: Int
    public var smartTurnEnabled: Bool
    public var smartTurnSilenceDuration: TimeInterval
    public var smartTurnThreshold: Float
    public var smartTurnMaxHoldSeconds: TimeInterval

    public init(
        vadThreshold: Float = 0.5,
        minSilenceDuration: TimeInterval = 0.7,
        maxSpeechDuration: TimeInterval = 14.0,
        partialInterval: TimeInterval = 0.25,
        bargeInSustainedDuration: TimeInterval = 0.08,
        bargeInFrameSamples: Int = 256,
        referenceLeadMilliseconds: Int = 40,
        smartTurnEnabled: Bool = true,
        smartTurnSilenceDuration: TimeInterval = 0.15,
        smartTurnThreshold: Float = 0.5,
        smartTurnMaxHoldSeconds: TimeInterval = 2.5
    ) {
        self.vadThreshold = vadThreshold
        self.minSilenceDuration = minSilenceDuration
        self.maxSpeechDuration = maxSpeechDuration
        self.partialInterval = partialInterval
        self.bargeInSustainedDuration = bargeInSustainedDuration
        self.bargeInFrameSamples = bargeInFrameSamples
        self.referenceLeadMilliseconds = referenceLeadMilliseconds
        self.smartTurnEnabled = smartTurnEnabled
        self.smartTurnSilenceDuration = smartTurnSilenceDuration
        self.smartTurnThreshold = smartTurnThreshold
        self.smartTurnMaxHoldSeconds = smartTurnMaxHoldSeconds
    }
}

public enum VoiceReflexError: Error, LocalizedError, Equatable, Sendable {
    case microphonePermissionDenied
    case modelsNotReady([VoiceModelKind])
    case notRunning
    case audioEngineFailure(String)
    case audioFormatUnavailable
    case transcriptionFailed(String)
    case speechSynthesisFailed(String)

    public var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "麦克风权限未授予，无法开启语音监听。"
        case .modelsNotReady(let kinds):
            return "语音模型尚未下载：\(kinds.map(\.title).joined(separator: "、"))"
        case .notRunning:
            return "语音反射层尚未启动。"
        case .audioEngineFailure(let detail):
            return "音频引擎启动失败：\(detail)"
        case .audioFormatUnavailable:
            return "无法创建 16 kHz 音频格式。"
        case .transcriptionFailed(let detail):
            return "本地语音转写失败：\(detail)"
        case .speechSynthesisFailed(let detail):
            return "本地语音播报失败：\(detail)"
        }
    }
}
