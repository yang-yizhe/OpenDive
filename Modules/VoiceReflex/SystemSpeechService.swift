import AVFoundation
import Foundation

public struct SystemVoiceOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let language: String
    public let qualityLabel: String
    public let qualityRank: Int

    public var displayName: String {
        if qualityLabel.isEmpty {
            return "\(name) (\(language))"
        }
        return "\(name) · \(qualityLabel)"
    }
}

public enum SystemVoiceCatalog {
    /// Lists installed macOS Chinese / Siri voices sorted with Premium/Siri
    /// and Enhanced voices first.
    public static func availableChineseVoices() -> [SystemVoiceOption] {
        let all = AVSpeechSynthesisVoice.speechVoices()
        let chinese = all.filter { voice in
            let lang = voice.language.lowercased()
            return lang.hasPrefix("zh")
        }
        let mapped: [SystemVoiceOption] = chinese.map { voice in
            let isSiri = voice.identifier.lowercased().contains("siri")
                || voice.name.lowercased().contains("siri")
            let qualityLabel: String
            let rank: Int
            if isSiri {
                qualityLabel = "Siri"
                rank = 4
            } else if voice.quality == .premium {
                qualityLabel = "高级"
                rank = 3
            } else if voice.quality == .enhanced {
                qualityLabel = "增强"
                rank = 2
            } else {
                qualityLabel = "标准"
                rank = 1
            }
            return SystemVoiceOption(
                id: voice.identifier,
                name: voice.name,
                language: voice.language,
                qualityLabel: qualityLabel,
                qualityRank: rank
            )
        }
        return mapped.sorted { a, b in
            if a.qualityRank != b.qualityRank {
                return a.qualityRank > b.qualityRank
            }
            let aMainland = a.language.lowercased().contains("cn")
            let bMainland = b.language.lowercased().contains("cn")
            if aMainland != bMainland {
                return aMainland
            }
            return a.name.localizedCompare(b.name) == .orderedAscending
        }
    }

    public static func bestVoice(for identifier: String) -> AVSpeechSynthesisVoice? {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let exact = AVSpeechSynthesisVoice(identifier: trimmed) {
            return exact
        }
        if let top = availableChineseVoices().first,
           let resolved = AVSpeechSynthesisVoice(identifier: top.id)
        {
            return resolved
        }
        return AVSpeechSynthesisVoice(language: "zh-CN")
    }
}

/// Lightweight wrapper around macOS AVSpeechSynthesizer so OpenDive can speak
/// with installed Enhanced / Siri voices cleanly and cancellably.
@MainActor
public final class SystemSpeechPlaybackService: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var onFinish: (() -> Void)?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public func speak(
        text: String,
        voiceIdentifier: String,
        speedMultiplier: Double,
        onFinish: @escaping () -> Void
    ) {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        self.onFinish = onFinish
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = SystemVoiceCatalog.bestVoice(for: voiceIdentifier)
        let scaled = AVSpeechUtteranceDefaultSpeechRate * Float(min(1.5, max(0.7, speedMultiplier)))
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, scaled))
        utterance.preUtteranceDelay = 0
        utterance.postUtteranceDelay = 0
        synthesizer.speak(utterance)
    }

    public func stop() {
        onFinish = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            let cb = self?.onFinish
            self?.onFinish = nil
            cb?()
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            let cb = self?.onFinish
            self?.onFinish = nil
            cb?()
        }
    }
}
