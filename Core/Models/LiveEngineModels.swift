import Foundation

/// High-level brain used for desktop reasoning. DeepSeek remains the default
/// text/voice cascade; Gemini Live is an optional cloud live provider.
public enum BrainProvider: String, Codable, Sendable, CaseIterable, Identifiable {
    case deepseek
    case geminiLive = "gemini_live"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek 主力"
        case .geminiLive: return "Gemini Live"
        }
    }

    public var hint: String {
        switch self {
        case .deepseek:
            return "DeepSeek-V4.1-Flash 持续任务循环、Smart Turn 语义判停、Local Fast Path、SoM 视觉与安全执行器。"
        case .geminiLive:
            return "Google Gemini Live 原生全双工音视频会话，直接使用现有桌面工具集与 SoM 视觉。"
        }
    }
}

public enum GeminiThinkingLevel: String, Codable, Sendable, CaseIterable, Identifiable {
    case minimal
    case low
    case medium
    case high

    public var id: String { rawValue }

    public var apiValue: String {
        switch self {
        case .minimal: return "MINIMAL"
        case .low: return "LOW"
        case .medium: return "MEDIUM"
        case .high: return "HIGH"
        }
    }

    public var displayName: String {
        switch self {
        case .minimal: return "最低延迟（MINIMAL）"
        case .low: return "低延迟（LOW）"
        case .medium: return "均衡（MEDIUM）"
        case .high: return "深度思考（HIGH）"
        }
    }
}
