import Combine
import Foundation

/// Non-secret preferences persisted to UserDefaults. API keys live exclusively
/// in `KeychainManager`.
@MainActor
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    public let defaults: UserDefaults

    @Published public var providerPreset: ProviderPreset {
        didSet { persist() }
    }
    @Published public var baseURL: String {
        didSet { persist() }
    }
    @Published public var modelID: String {
        didSet { persist() }
    }
    @Published public var privacyBlacklist: [String] {
        didSet { persist() }
    }
    @Published public var pricing: PricingConfig {
        didSet { persist() }
    }
    @Published public var modelMirror: ModelMirror {
        didSet { persist() }
    }
    @Published public var customMirrorBaseURL: String {
        didSet { persist() }
    }
    @Published public var executionMode: ExecutionMode {
        didSet { persist() }
    }
    @Published public var replyLanguage: AssistantReplyLanguage {
        didSet { persist() }
    }
    @Published public var voiceSteeringMode: VoiceSteeringMode {
        didSet { persist() }
    }
    @Published public var reasoningMode: ReasoningMode {
        didSet { persist() }
    }
    @Published public var captionPosition: CaptionPosition {
        didSet { persist() }
    }
    @Published public var islandDisplayMode: IslandDisplayMode {
        didSet { persist() }
    }
    @Published public var pinnedScreenDisplayID: UInt32 {
        didSet { persist() }
    }
    @Published public var voiceReplyEnabled: Bool {
        didSet { persist() }
    }
    @Published public var ttsEngine: TTSEngineKind {
        didSet { persist() }
    }
    @Published public var kokoroVoiceID: String {
        didSet { persist() }
    }
    @Published public var systemVoiceIdentifier: String {
        didSet { persist() }
    }
    @Published public var ttsSpeechRate: Double {
        didSet { persist() }
    }
    @Published public var brainProvider: BrainProvider {
        didSet { persist() }
    }
    @Published public var geminiModelID: String {
        didSet { persist() }
    }
    @Published public var geminiCustomModelID: String {
        didSet { persist() }
    }
    @Published public var geminiBaseURL: String {
        didSet { persist() }
    }
    @Published public var geminiThinkingLevel: GeminiThinkingLevel {
        didSet { persist() }
    }
    @Published public var geminiIdleDisconnectMinutes: Int {
        didSet { persist() }
    }
    @Published public var wakeShortcut: String {
        didSet { persist() }
    }
    @Published public var hasCompletedOnboarding: Bool {
        didSet { persist() }
    }
    @Published public var onboardingInProgress: Bool {
        didSet { persist() }
    }
    @Published public var onboardingResumeStep: Int {
        didSet { persist() }
    }

    private enum Key {
        static let provider = "opendive.provider"
        static let baseURL = "opendive.baseURL"
        static let modelID = "opendive.modelID"
        static let privacyBlacklist = "opendive.privacyBlacklist"
        static let pricing = "opendive.pricing"
        static let modelMirror = "opendive.modelMirror"
        static let customMirrorBaseURL = "opendive.customMirrorBaseURL"
        static let executionMode = "opendive.executionMode"
        static let replyLanguage = "opendive.replyLanguage"
        static let voiceSteeringMode = "opendive.voiceSteeringMode"
        static let reasoningMode = "opendive.reasoningMode"
        static let captionPosition = "opendive.captionPosition"
        static let islandDisplayMode = "opendive.islandDisplayMode"
        static let pinnedScreenDisplayID = "opendive.pinnedScreenDisplayID"
        static let voiceReplyEnabled = "opendive.voiceReplyEnabled"
        static let ttsEngine = "opendive.ttsEngine"
        static let kokoroVoiceID = "opendive.kokoroVoiceID"
        static let systemVoiceIdentifier = "opendive.systemVoiceIdentifier"
        static let ttsSpeechRate = "opendive.ttsSpeechRate"
        static let brainProvider = "opendive.brainProvider"
        static let geminiModelID = "opendive.geminiModelID"
        static let geminiCustomModelID = "opendive.geminiCustomModelID"
        static let geminiBaseURL = "opendive.geminiBaseURL"
        static let geminiThinkingLevel = "opendive.geminiThinkingLevel"
        static let geminiIdleDisconnectMinutes = "opendive.geminiIdleDisconnectMinutes"
        static let wakeShortcut = "opendive.wakeShortcut"
        static let onboardingComplete = "opendive.onboardingComplete"
        static let onboardingInProgress = "opendive.onboardingInProgress"
        static let onboardingResumeStep = "opendive.onboardingResumeStep"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let preset = ProviderPreset(rawValue: defaults.string(forKey: Key.provider) ?? "") ?? .deepSeekOfficial
        self.providerPreset = preset
        self.baseURL = defaults.string(forKey: Key.baseURL) ?? preset.defaultBaseURL
        let rawSavedModelID = defaults.string(forKey: Key.modelID)
        let migratedModelID: String?
        switch rawSavedModelID {
        case "deepseek-v4.1-flash-1214":
            migratedModelID = "deepseek-flash"
        case "deepseek/deepseek-v4.1-flash-1214":
            migratedModelID = "deepseek/deepseek-flash"
        default:
            migratedModelID = rawSavedModelID
        }
        self.modelID = migratedModelID ?? preset.defaultModelID
        self.privacyBlacklist = defaults.stringArray(forKey: Key.privacyBlacklist) ?? PrivacyDefaults.bundleIDs
        if let data = defaults.data(forKey: Key.pricing),
           let decoded = try? JSONDecoder().decode(PricingConfig.self, from: data)
        {
            self.pricing = decoded
        } else {
            self.pricing = .default
        }
        self.modelMirror = ModelMirror(rawValue: defaults.string(forKey: Key.modelMirror) ?? "") ?? .huggingFace
        self.customMirrorBaseURL = defaults.string(forKey: Key.customMirrorBaseURL) ?? ""
        self.executionMode = ExecutionMode(rawValue: defaults.string(forKey: Key.executionMode) ?? "") ?? .drive
        self.replyLanguage = AssistantReplyLanguage(rawValue: defaults.string(forKey: Key.replyLanguage) ?? "") ?? .automatic
        self.voiceSteeringMode = VoiceSteeringMode(rawValue: defaults.string(forKey: Key.voiceSteeringMode) ?? "") ?? .continuous
        self.reasoningMode = ReasoningMode(rawValue: defaults.string(forKey: Key.reasoningMode) ?? "") ?? .fast
        self.captionPosition = CaptionPosition(rawValue: defaults.string(forKey: Key.captionPosition) ?? "") ?? .belowIsland
        self.islandDisplayMode = IslandDisplayMode(rawValue: defaults.string(forKey: Key.islandDisplayMode) ?? "") ?? .followClick
        self.pinnedScreenDisplayID = UInt32(max(0, defaults.integer(forKey: Key.pinnedScreenDisplayID)))
        self.voiceReplyEnabled = defaults.object(forKey: Key.voiceReplyEnabled) == nil ? false : defaults.bool(forKey: Key.voiceReplyEnabled)
        self.ttsEngine = TTSEngineKind(rawValue: defaults.string(forKey: Key.ttsEngine) ?? "") ?? .kokoro
        self.kokoroVoiceID = KokoroVoicePreset.sanitized(defaults.string(forKey: Key.kokoroVoiceID))
        self.systemVoiceIdentifier = defaults.string(forKey: Key.systemVoiceIdentifier) ?? ""
        let savedRate = defaults.double(forKey: Key.ttsSpeechRate)
        self.ttsSpeechRate = savedRate > 0 ? min(1.5, max(0.7, savedRate)) : 1.08
        self.brainProvider = BrainProvider(rawValue: defaults.string(forKey: Key.brainProvider) ?? "") ?? .deepseek
        self.geminiModelID = defaults.string(forKey: Key.geminiModelID) ?? "gemini-4-live"
        self.geminiCustomModelID = defaults.string(forKey: Key.geminiCustomModelID) ?? ""
        self.geminiBaseURL = defaults.string(forKey: Key.geminiBaseURL) ?? ""
        self.geminiThinkingLevel = GeminiThinkingLevel(rawValue: defaults.string(forKey: Key.geminiThinkingLevel) ?? "") ?? .minimal
        self.geminiIdleDisconnectMinutes = max(1, defaults.integer(forKey: Key.geminiIdleDisconnectMinutes) == 0 ? 3 : defaults.integer(forKey: Key.geminiIdleDisconnectMinutes))
        self.wakeShortcut = defaults.string(forKey: Key.wakeShortcut) ?? "option+cmd+space"
        self.hasCompletedOnboarding = defaults.bool(forKey: Key.onboardingComplete)
        self.onboardingInProgress = defaults.bool(forKey: Key.onboardingInProgress)
        self.onboardingResumeStep = defaults.integer(forKey: Key.onboardingResumeStep)
    }

    public var privacyPolicy: PrivacyPolicy {
        PrivacyPolicy(bundleIDs: privacyBlacklist)
    }

    public var ttsPreferences: TTSPreferences {
        TTSPreferences(
            enabled: voiceReplyEnabled,
            engine: ttsEngine,
            kokoroVoiceID: kokoroVoiceID,
            systemVoiceIdentifier: systemVoiceIdentifier,
            speechRate: ttsSpeechRate
        )
    }

    public static let geminiKeychainAccount = "geminiLive"

    public var effectiveGeminiModelID: String {
        let custom = geminiCustomModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? geminiModelID : custom
    }

    public func applyPreset(_ preset: ProviderPreset) {
        providerPreset = preset
        baseURL = preset.defaultBaseURL
        modelID = preset.defaultModelID
        persist()
    }

    public func resetCurrentProviderDefaults() {
        baseURL = providerPreset.defaultBaseURL
        modelID = providerPreset.defaultModelID
        persist()
    }

    public func makeBrainConfiguration(apiKey: String?) -> BrainConfiguration {
        BrainConfiguration(
            preset: providerPreset,
            baseURL: baseURL,
            modelID: modelID,
            apiKey: apiKey,
            pricing: pricing,
            privacyBlacklist: privacyBlacklist,
            modelMirror: modelMirror,
            customMirrorBaseURL: customMirrorBaseURL,
            replyLanguage: replyLanguage,
            reasoningMode: reasoningMode
        )
    }

    public func addPrivacyBundleID(_ rawValue: String) {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        guard !privacyBlacklist.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) else {
            return
        }
        privacyBlacklist.append(value)
    }

    public func removePrivacyBundleID(_ value: String) {
        privacyBlacklist.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
    }

    public func resetPrivacyBlacklist() {
        privacyBlacklist = PrivacyDefaults.bundleIDs
    }

    public func setExecutionMode(_ mode: ExecutionMode) {
        executionMode = mode
    }

    private func persist() {
        defaults.set(providerPreset.rawValue, forKey: Key.provider)
        defaults.set(baseURL, forKey: Key.baseURL)
        defaults.set(modelID, forKey: Key.modelID)
        defaults.set(privacyBlacklist, forKey: Key.privacyBlacklist)
        if let data = try? JSONEncoder().encode(pricing) {
            defaults.set(data, forKey: Key.pricing)
        }
        defaults.set(modelMirror.rawValue, forKey: Key.modelMirror)
        defaults.set(customMirrorBaseURL, forKey: Key.customMirrorBaseURL)
        defaults.set(executionMode.rawValue, forKey: Key.executionMode)
        defaults.set(replyLanguage.rawValue, forKey: Key.replyLanguage)
        defaults.set(voiceSteeringMode.rawValue, forKey: Key.voiceSteeringMode)
        defaults.set(reasoningMode.rawValue, forKey: Key.reasoningMode)
        defaults.set(captionPosition.rawValue, forKey: Key.captionPosition)
        defaults.set(islandDisplayMode.rawValue, forKey: Key.islandDisplayMode)
        defaults.set(Int(pinnedScreenDisplayID), forKey: Key.pinnedScreenDisplayID)
        defaults.set(voiceReplyEnabled, forKey: Key.voiceReplyEnabled)
        defaults.set(ttsEngine.rawValue, forKey: Key.ttsEngine)
        defaults.set(kokoroVoiceID, forKey: Key.kokoroVoiceID)
        defaults.set(systemVoiceIdentifier, forKey: Key.systemVoiceIdentifier)
        defaults.set(ttsSpeechRate, forKey: Key.ttsSpeechRate)
        defaults.set(brainProvider.rawValue, forKey: Key.brainProvider)
        defaults.set(geminiModelID, forKey: Key.geminiModelID)
        defaults.set(geminiCustomModelID, forKey: Key.geminiCustomModelID)
        defaults.set(geminiBaseURL, forKey: Key.geminiBaseURL)
        defaults.set(geminiThinkingLevel.rawValue, forKey: Key.geminiThinkingLevel)
        defaults.set(geminiIdleDisconnectMinutes, forKey: Key.geminiIdleDisconnectMinutes)
        defaults.set(wakeShortcut, forKey: Key.wakeShortcut)
        defaults.set(hasCompletedOnboarding, forKey: Key.onboardingComplete)
        defaults.set(onboardingInProgress, forKey: Key.onboardingInProgress)
        defaults.set(onboardingResumeStep, forKey: Key.onboardingResumeStep)
    }
}
