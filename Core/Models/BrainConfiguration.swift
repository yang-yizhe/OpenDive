import Foundation

public enum ProviderPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case deepSeekOfficial = "deepseek"
    case openRouter = "openrouter"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deepSeekOfficial: return "DeepSeek Official"
        case .openRouter: return "OpenRouter"
        case .custom: return "Custom OpenAI-Compatible"
        }
    }

    public var chineseName: String {
        switch self {
        case .deepSeekOfficial: return "DeepSeek 官方"
        case .openRouter: return "OpenRouter"
        case .custom: return "自定义兼容端点"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .deepSeekOfficial: return "https://api.deepseek.com/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .custom: return "http://localhost:11434/v1"
        }
    }

    public var defaultModelID: String {
        switch self {
        case .deepSeekOfficial: return "deepseek-flash"
        case .openRouter: return "deepseek/deepseek-flash"
        case .custom: return "qwen2.5:7b"
        }
    }

    public var requiresAPIKey: Bool {
        self != .custom
    }

    public var hint: String {
        switch self {
        case .deepSeekOfficial:
            return "默认主力端点，支持 Prompt Caching 与流式 NDJSON。"
        case .openRouter:
            return "兼容 OpenAI 格式的第三方加速节点，模型 ID 可自定义。"
        case .custom:
            return "任意 OpenAI 兼容端点；本地 Ollama / vLLM 可留空 API Key。"
        }
    }
}

public enum ModelMirror: String, Codable, Sendable, CaseIterable, Identifiable {
    case huggingFace = "huggingface"
    case hfMirror = "hf_mirror"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .huggingFace: return "HuggingFace 官方"
        case .hfMirror: return "HF-Mirror 国内镜像"
        case .custom: return "自定义 HF 兼容镜像"
        }
    }

    public var baseURL: String {
        switch self {
        case .huggingFace: return "https://huggingface.co"
        case .hfMirror: return "https://hf-mirror.com"
        case .custom: return ""
        }
    }
}

/// Language used for user-facing text produced by the model (the visible
/// caption, speech feedback and short teaching/confirmation labels).
public enum AssistantReplyLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case automatic
    case chinese
    case english

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: return "跟随提问"
        case .chinese: return "简体中文"
        case .english: return "English"
        }
    }

    public var hint: String {
        switch self {
        case .automatic:
            return "自动跟随你最新一条提问的语言；中英混合或无法判断时使用简体中文。"
        case .chinese:
            return "所有面向你的回答与提示都使用简体中文。"
        case .english:
            return "所有面向你的回答与提示都使用英文。"
        }
    }

    /// Dynamic directive placed in the prompt tail so the locked system prefix
    /// remains cacheable. For `automatic`, detect Hanzi locally to make the
    /// language choice deterministic even when the model overlooks the user's
    /// language.
    public func promptInstruction(forIntent intent: String) -> String {
        switch self {
        case .chinese:
            return "Reply in Simplified Chinese."
        case .english:
            return "Reply in English."
        case .automatic:
            let scalars = intent.unicodeScalars
            let hasHanzi = scalars.contains { scalar in
                (0x4E00...0x9FFF).contains(scalar.value)
                    || (0x3400...0x4DBF).contains(scalar.value)
                    || (0xF900...0xFAFF).contains(scalar.value)
            }
            if hasHanzi {
                return "Reply in Simplified Chinese to match the user's Chinese input."
            }
            let hasLatinLetter = scalars.contains { scalar in
                (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value)
            }
            if hasLatinLetter {
                return "Reply in English to match the user's English input."
            }
            return "Reply in Simplified Chinese."
        }
    }
}

/// Latency/quality tradeoff for reasoning models. Fast mode explicitly turns
/// thinking off for everyday actions; standard mode keeps it on.
public enum ReasoningMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case fast
    case standard

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fast: return "极速直出"
        case .standard: return "标准思考"
        }
    }

    public var hint: String {
        switch self {
        case .fast:
            return "默认关闭模型的隐藏思考，日常操作直接出动作；连续 2 步无变化或失败时会自动临时升档。"
        case .standard:
            return "保留模型的思考模式，复杂任务更稳，但首个动作前可能等待更久。"
        }
    }
}

/// Where the assistant caption sits on screen. The top position follows the
/// dynamic island's current height so it never overlaps the notch.
public enum CaptionPosition: String, Codable, Sendable, CaseIterable, Identifiable {
    case belowIsland
    case bottom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .belowIsland: return "灵动岛下方"
        case .bottom: return "屏幕底部居中"
        }
    }
}

/// Controls how the Dynamic Island moves across multiple connected displays.
public enum IslandDisplayMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case followClick
    case manualPin

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .followClick: return "跟随点击屏幕"
        case .manualPin: return "手动拖拽固定"
        }
    }

    public var hint: String {
        switch self {
        case .followClick:
            return "鼠标点击哪个屏幕的窗口，灵动岛就自动停靠到该屏幕顶部；同时支持随时拖拽切换（拖拽后短暂暂停自动跟随，避免冲突）。"
        case .manualPin:
            return "灵动岛固定停靠在你拖拽放置的屏幕顶部，点击其他屏幕时不会自动跳转。"
        }
    }
}

/// Speech synthesis backend for AI voice replies.
public enum TTSEngineKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case kokoro
    case system

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .kokoro: return "Kokoro 离线音色"
        case .system: return "macOS 系统 / Siri 语音"
        }
    }

    public var hint: String {
        switch self {
        case .kokoro:
            return "端侧神经语音合成，支持多款中文男女音色，离线响应快。"
        case .system:
            return "调用本机 macOS 系统增强版与 Siri 语音，中英混读更自然（可在「系统设置 → 辅助功能 → 朗读内容」下载更多增强声音）。"
        }
    }
}

/// Curated Mandarin voice packs supported by FluidAudio's Kokoro v1.1-zh (`ANE-zh/voices/`) bundle.
public enum KokoroVoicePreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case zf001 = "zf_001"
    case zf002 = "zf_002"
    case zf003 = "zf_003"
    case zf004 = "zf_004"
    case zf005 = "zf_005"
    case zm009 = "zm_009"
    case zm010 = "zm_010"
    case zm011 = "zm_011"
    case zm012 = "zm_012"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .zf001: return "女声 1 · 默认（清澈自然 · zf_001）"
        case .zf002: return "女声 2（温柔知性 · zf_002）"
        case .zf003: return "女声 3（干练播音 · zf_003）"
        case .zf004: return "女声 4（活泼轻快 · zf_004）"
        case .zf005: return "女声 5（沉稳柔和 · zf_005）"
        case .zm009: return "男声 1（沉稳磁性 · zm_009）"
        case .zm010: return "男声 2（清爽青年 · zm_010）"
        case .zm011: return "男声 3（新闻播报 · zm_011）"
        case .zm012: return "男声 4（温和叙事 · zm_012）"
        }
    }

    public static func sanitized(_ raw: String?) -> String {
        guard let raw, let preset = KokoroVoicePreset(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return KokoroVoicePreset.zf001.rawValue
        }
        return preset.rawValue
    }
}

public struct TTSPreferences: Sendable, Equatable {
    public var enabled: Bool
    public var engine: TTSEngineKind
    public var kokoroVoiceID: String
    public var systemVoiceIdentifier: String
    public var speechRate: Double

    public init(
        enabled: Bool = false,
        engine: TTSEngineKind = .kokoro,
        kokoroVoiceID: String = KokoroVoicePreset.zf001.rawValue,
        systemVoiceIdentifier: String = "",
        speechRate: Double = 1.08
    ) {
        self.enabled = enabled
        self.engine = engine
        self.kokoroVoiceID = KokoroVoicePreset.sanitized(kokoroVoiceID)
        self.systemVoiceIdentifier = systemVoiceIdentifier
        self.speechRate = speechRate
    }

    public static let `default` = TTSPreferences()
}

public enum BrainConfigurationError: Error, LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case missingModel
    case invalidBaseURL(String)
    case unsupportedScheme(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "当前服务商需要 API Key，请先在上方填写并保存。"
        case .missingModel:
            return "Model ID 不能为空。"
        case .invalidBaseURL(let value):
            return "Base URL 无效：\(value)"
        case .unsupportedScheme(let scheme):
            return "Base URL 仅支持 http/https，当前为 \(scheme)"
        }
    }
}

public enum BrainEndpoint {
    /// Accepts a root base URL (`https://host/v1`) or a full chat completions URL.
    public static func chatCompletionsURL(baseURL: String) throws -> URL {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else {
            throw BrainConfigurationError.invalidBaseURL(baseURL)
        }
        let endpoint = trimmed.hasSuffix("/chat/completions")
            ? trimmed
            : trimmed + "/chat/completions"
        guard let url = URL(string: endpoint), let scheme = url.scheme?.lowercased(), let host = url.host else {
            throw BrainConfigurationError.invalidBaseURL(baseURL)
        }
        guard scheme == "http" || scheme == "https" else {
            throw BrainConfigurationError.unsupportedScheme(scheme)
        }
        guard !host.isEmpty else {
            throw BrainConfigurationError.invalidBaseURL(baseURL)
        }
        return url
    }
}

public struct BrainConfiguration: Sendable, Equatable {
    public var preset: ProviderPreset
    public var baseURL: String
    public var modelID: String
    public var apiKey: String?
    public var pricing: PricingConfig
    public var privacyBlacklist: [String]
    public var modelMirror: ModelMirror
    public var customMirrorBaseURL: String
    public var replyLanguage: AssistantReplyLanguage
    public var reasoningMode: ReasoningMode

    public init(
        preset: ProviderPreset,
        baseURL: String,
        modelID: String,
        apiKey: String? = nil,
        pricing: PricingConfig = .default,
        privacyBlacklist: [String] = PrivacyDefaults.bundleIDs,
        modelMirror: ModelMirror = .huggingFace,
        customMirrorBaseURL: String = "",
        replyLanguage: AssistantReplyLanguage = .automatic,
        reasoningMode: ReasoningMode = .fast
    ) {
        self.preset = preset
        self.baseURL = baseURL
        self.modelID = modelID
        self.apiKey = apiKey
        self.pricing = pricing
        self.privacyBlacklist = privacyBlacklist
        self.modelMirror = modelMirror
        self.customMirrorBaseURL = customMirrorBaseURL
        self.replyLanguage = replyLanguage
        self.reasoningMode = reasoningMode
    }

    public var providerID: String { preset.rawValue }

    public func validated() throws -> BrainConfiguration {
        let model = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw BrainConfigurationError.missingModel
        }
        _ = try BrainEndpoint.chatCompletionsURL(baseURL: baseURL)
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if preset.requiresAPIKey && trimmedKey.isEmpty {
            throw BrainConfigurationError.missingAPIKey
        }
        var copy = self
        copy.modelID = model
        copy.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.apiKey = trimmedKey.isEmpty ? nil : trimmedKey
        return copy
    }

    public var privacyPolicy: PrivacyPolicy {
        PrivacyPolicy(bundleIDs: privacyBlacklist)
    }

    public var mirrorBaseURL: String? {
        switch modelMirror {
        case .huggingFace, .hfMirror:
            return modelMirror.baseURL
        case .custom:
            let trimmed = customMirrorBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }
}
