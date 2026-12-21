import AppKit
import Combine
import SwiftUI

fileprivate enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case models
    case voice
    case appearance
    case privacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用"
        case .models: return "模型与端点"
        case .voice: return "语音与交互"
        case .appearance: return "外观与灵动岛"
        case .privacy: return "隐私与安全"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape.fill"
        case .models: return "cpu.fill"
        case .voice: return "waveform"
        case .appearance: return "macwindow"
        case .privacy: return "lock.shield.fill"
        }
    }

    var badgeColor: Color {
        switch self {
        case .general: return Color(nsColor: .systemGray)
        case .models: return Color(nsColor: .systemBlue)
        case .voice: return Color(nsColor: .systemIndigo)
        case .appearance: return Color(nsColor: .systemPurple)
        case .privacy: return Color(nsColor: .systemGreen)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: SettingsStore

    @StateObject private var local = SettingsLocalState()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 204)
                .background(Color(nsColor: .underPageBackgroundColor))

            Divider()

            VStack(spacing: 0) {
                detailHeader
                Divider()
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(OpenDiveTheme.windowBackground)
        }
        .frame(minWidth: 740, minHeight: 540)
        .onAppear {
            loadKeyFromKeychain(for: settings.providerPreset)
            loadGeminiKeyFromKeychain()
        }
        .onChange(of: settings.brainProvider) { _, _ in
            loadGeminiKeyFromKeychain()
            local.geminiHandshake = nil
        }
        .onChange(of: settings.providerPreset) { _, newValue in
            local.apiKey = ""
            local.testResult = nil
            local.keychainMessage = nil
            local.privacyMessage = nil
            loadKeyFromKeychain(for: newValue)
        }
        .onChange(of: settings.pricing) { _, newValue in
            Task {
                await model.telemetry.updatePricing(newValue)
                await model.refreshTelemetry()
            }
        }
    }

    // MARK: - Detail Header

    private var detailHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(local.selectedPane.badgeColor)
                Image(systemName: local.selectedPane.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 24, height: 24)

            Text(local.selectedPane.title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))

            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(OpenDiveTheme.windowBackground)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                OpenDiveLogo(size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("OpenDive")
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    Text("v0.1.0 · 原生 Swift")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 12)

            VStack(spacing: 3) {
                ForEach(SettingsPane.allCases) { pane in
                    let isSelected = local.selectedPane == pane
                    Button {
                        local.selectedPane = pane
                    } label: {
                        HStack(spacing: 9) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(pane.badgeColor)
                                Image(systemName: pane.symbolName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .frame(width: 22, height: 22)

                            Text(pane.title)
                                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? .white : .primary)

                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 0)

            Divider()

            HStack(spacing: 8) {
                Button {
                    AppWindowManager.shared.showOnboarding(model: model, initialStep: .permissions)
                } label: {
                    Label("权限", systemImage: "checkmark.shield")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                Spacer()
                Button {
                    AppWindowManager.shared.showDiagnostics(model: model)
                } label: {
                    Label("诊断", systemImage: "waveform.path.ecg")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Detail Panes

    @ViewBuilder
    private var detailContent: some View {
        switch local.selectedPane {
        case .general:
            generalPane
        case .models:
            modelsPane
        case .voice:
            voicePane
        case .appearance:
            appearancePane
        case .privacy:
            privacyPane
        }
    }

    // MARK: 1. General

    private var generalPane: some View {
        Form {
            Section {
                Picker("主推理引擎", selection: $settings.brainProvider) {
                    ForEach(BrainProvider.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .pickerStyle(.segmented)

                Text(settings.brainProvider.hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } header: {
                Text("推理引擎")
            } footer: {
                Text("DeepSeek 与 Gemini Live 支持热切换；切换时会自动停止另一引擎的音频管线。")
            }

            Section("全局快捷键") {
                LabeledContent("语音开关快捷键") {
                    HStack(spacing: 8) {
                        HotkeyRecorderButton(shortcut: $settings.wakeShortcut)
                        Button("恢复默认") {
                            settings.wakeShortcut = "ctrl+option+shift+space"
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    }
                }
                Text("按下快捷键可一键开启或暂停语音监听（双向开关）；5 分钟无语音也会自动休眠释放麦克风。点击上方按钮后直接按下目标组合键即可录制。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("快速工具") {
                HStack(spacing: 10) {
                    Button {
                        AppWindowManager.shared.showOnboarding(model: model, initialStep: .welcome)
                    } label: {
                        Label("重新运行首次引导", systemImage: "sparkles")
                    }
                    Button {
                        AppWindowManager.shared.showOnboarding(model: model, initialStep: .permissions)
                    } label: {
                        Label("系统权限检查", systemImage: "checkmark.shield")
                    }
                    Button {
                        AppWindowManager.shared.showDiagnostics(model: model)
                    } label: {
                        Label("诊断与费用账本", systemImage: "waveform.path.ecg")
                    }
                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: 2. Models & Endpoints

    private var modelsPane: some View {
        Form {
            if settings.brainProvider == .deepseek {
                deepseekModelSections
            } else {
                geminiModelSections
            }

            Section {
                HStack(spacing: 12) {
                    priceField("未命中缓存输入", value: $settings.pricing.inputPerMillionUSD)
                    priceField("命中缓存输入", value: $settings.pricing.cachedInputPerMillionUSD)
                    priceField("输出", value: $settings.pricing.outputPerMillionUSD)
                }
            } header: {
                Text("费用单价（USD / 百万 Token）")
            } footer: {
                Text("用于诊断面板的实时费用估算，可按实际服务商账单调整。")
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var deepseekModelSections: some View {
        Section {
            Picker("服务商预设", selection: Binding(
                get: { settings.providerPreset },
                set: { newValue in
                    guard settings.providerPreset != newValue else { return }
                    settings.applyPreset(newValue)
                    local.testResult = nil
                    local.keychainMessage = nil
                }
            )) {
                ForEach(ProviderPreset.allCases) { preset in
                    Text(preset.displayName).tag(preset)
                }
            }

            TextField("Base URL", text: $settings.baseURL)
                .font(.system(size: 12, design: .monospaced))

            TextField("Model ID", text: $settings.modelID)
                .font(.system(size: 12, design: .monospaced))

            if settings.providerPreset == .deepSeekOfficial {
                HStack(spacing: 8) {
                    Text("快速切换")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    ForEach(["deepseek-flash", "deepseek-pro"], id: \.self) { modelName in
                        Button(modelName) {
                            settings.modelID = modelName
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(settings.modelID == modelName ? .accentColor : .secondary)
                    }
                    Spacer()
                }
            }

            HStack {
                Text(settings.providerPreset.hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("恢复默认端点") {
                    settings.resetCurrentProviderDefaults()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
            }
        } header: {
            Text("模型端点（BYOK）")
        }

        Section {
            HStack(spacing: 8) {
                Group {
                    if local.revealAPIKey {
                        TextField("sk-…", text: $local.apiKey)
                    } else {
                        SecureField("sk-…", text: $local.apiKey)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))

                Button {
                    local.revealAPIKey.toggle()
                } label: {
                    Image(systemName: local.revealAPIKey ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .help(local.revealAPIKey ? "隐藏 API Key" : "显示 API Key")

                Button("加密保存") {
                    saveAPIKey()
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 6) {
                Image(systemName: local.savedKeyExists ? "checkmark.shield.fill" : "key")
                    .foregroundStyle(local.savedKeyExists ? OpenDiveTheme.success : .secondary)
                Text(local.savedKeyExists
                    ? "已加密保存在本机凭证库中（免反复输密码，不会写入日志）。"
                    : (settings.providerPreset.requiresAPIKey
                        ? "将使用 AES-256-GCM 加密保存在本机应用支持目录中（无需每次重启输密码）。"
                        : "自定义端点可留空 API Key（适用于本地 Ollama / vLLM）。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if let keychainMessage = local.keychainMessage {
                Text(keychainMessage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(local.keychainMessageIsError ? OpenDiveTheme.danger : OpenDiveTheme.success)
            }

            HStack {
                Spacer()
                Button {
                    runConnectionTest()
                } label: {
                    if local.isTesting {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("正在测试连接…")
                        }
                    } else {
                        Label("测试连接", systemImage: "bolt.horizontal.circle")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(local.isTesting)
            }

            if let testResult = local.testResult {
                connectionResultBanner(testResult)
            }
        } header: {
            Text("API Key 与连通性")
        }
    }

    @ViewBuilder
    private var geminiModelSections: some View {
        Section {
            HStack(spacing: 8) {
                if local.geminiRevealKey {
                    TextField("Gemini API Key", text: $local.geminiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                } else {
                    SecureField("Gemini API Key", text: $local.geminiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }
                Button {
                    local.geminiRevealKey.toggle()
                } label: {
                    Image(systemName: local.geminiRevealKey ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
            }

            HStack(spacing: 8) {
                Button("保存到钥匙串") { saveGeminiKey() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button {
                    saveGeminiKey()
                    runGeminiHandshake()
                } label: {
                    if local.isGeminiTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("测试 WebSocket 握手", systemImage: "bolt.horizontal.circle")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(local.isGeminiTesting)
                if local.geminiKeySaved {
                    Label("已保存", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(OpenDiveTheme.success)
                }
            }

            if let message = local.geminiMessage {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(local.geminiMessageIsError ? OpenDiveTheme.danger : OpenDiveTheme.success)
            }

            if let result = local.geminiHandshake {
                HStack(spacing: 8) {
                    Image(systemName: result.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(result.success ? OpenDiveTheme.success : OpenDiveTheme.danger)
                    Text(result.success
                        ? "握手成功 · \(Int((result.latencyMs ?? 0).rounded())) ms · \(result.message)"
                        : "握手失败 · \(result.message)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Gemini Live API Key")
        }

        Section {
            Picker("模型", selection: $settings.geminiModelID) {
                ForEach(geminiModelOptions, id: \.self) { modelID in
                    Text(modelID).tag(modelID)
                }
            }

            TextField("自定义模型 ID（留空使用上方预设）", text: $settings.geminiCustomModelID)
                .font(.system(size: 12, design: .monospaced))

            TextField("WebSocket Base URL（留空使用官方默认）", text: $settings.geminiBaseURL)
                .font(.system(size: 12, design: .monospaced))

            Picker("思考强度", selection: $settings.geminiThinkingLevel) {
                ForEach(GeminiThinkingLevel.allCases) { level in
                    Text(level.displayName).tag(level)
                }
            }

            Stepper(value: geminiIdleMinutesBinding, in: 1...30) {
                Text("空闲 \(settings.geminiIdleDisconnectMinutes) 分钟后自动断开 WebSocket")
            }
        } header: {
            Text("Gemini Live 会话参数")
        } footer: {
            Text("连续音视频流按实时会话计费；空闲自动断开可避免后台持续计费。")
        }
    }

    // MARK: 3. Voice & Interaction

    private var voicePane: some View {
        Form {
            Section {
                Toggle("开启 AI 语音回复", isOn: $settings.voiceReplyEnabled)

                if settings.voiceReplyEnabled {
                    Picker("语音引擎", selection: $settings.ttsEngine) {
                        ForEach(TTSEngineKind.allCases) { engine in
                            Text(engine.displayName).tag(engine)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text(settings.ttsEngine.hint)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    if settings.ttsEngine == .kokoro {
                        Picker("音色选择", selection: $settings.kokoroVoiceID) {
                            ForEach(KokoroVoicePreset.allCases) { preset in
                                Text(preset.displayName).tag(preset.rawValue)
                            }
                        }
                        Text("首次试听非默认音色时会自动从模型库下载该音色向量（约 0.5 MB），下载后永久离线可用。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("系统 / Siri 音色", selection: $settings.systemVoiceIdentifier) {
                            Text("自动选择最佳中文 / Siri 语音").tag("")
                            ForEach(SystemVoiceCatalog.availableChineseVoices()) { voice in
                                Text(voice.displayName).tag(voice.id)
                            }
                        }
                        Text("可在「系统设置 → 辅助功能 → 朗读内容 → 系统声音」中下载更自然的 Siri / 增强型中文语音。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 10) {
                        Text("播报语速")
                        Slider(value: $settings.ttsSpeechRate, in: 0.8...1.4, step: 0.05)
                        Text(String(format: "%.2f×", settings.ttsSpeechRate))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }

                    HStack(spacing: 10) {
                        if let status = model.voicePreviewStatus {
                            Text(status)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Button {
                            model.previewVoiceReply()
                        } label: {
                            if model.isPreviewingVoice {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("试听中…")
                                }
                            } else {
                                Label("试听当前音色", systemImage: "speaker.wave.2.fill")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isPreviewingVoice)
                    }
                } else {
                    Text("已关闭语音播报；AI 回复仍会以毛玻璃字幕实时显示在屏幕顶部。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("AI 语音回复与语音包")
            }

            Section("助手回答与推理") {
                Picker("回答语言", selection: $settings.replyLanguage) {
                    ForEach(AssistantReplyLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .pickerStyle(.segmented)
                Text(settings.replyLanguage.hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Picker("响应速度", selection: $settings.reasoningMode) {
                    ForEach(ReasoningMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text(settings.reasoningMode.hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Picker("改向语音", selection: $settings.voiceSteeringMode) {
                    ForEach(VoiceSteeringMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text(settings.voiceSteeringMode.hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("下载镜像源", selection: $settings.modelMirror) {
                    ForEach(ModelMirror.allCases) { mirror in
                        Text(mirror.displayName).tag(mirror)
                    }
                }

                if settings.modelMirror == .custom {
                    TextField("自定义镜像地址 (https://…)", text: $settings.customMirrorBaseURL)
                        .font(.system(size: 12, design: .monospaced))
                }

                HStack(spacing: 10) {
                    Image(systemName: model.voiceModelsReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.voiceModelsReady ? OpenDiveTheme.success : OpenDiveTheme.warning)
                    Text(model.voiceModelsReady
                        ? "VAD / LocalVQE / Kokoro 已缓存就绪（语音识别：DeepSeek ASR / 系统兜底）"
                        : "语音模型尚未完整下载")
                        .font(.system(size: 12))
                    Spacer()
                    Button {
                        AppWindowManager.shared.showVoiceModels(model: model)
                    } label: {
                        Label("管理 / 下载", systemImage: "arrow.down.circle")
                    }
                }
            } header: {
                Text("端侧语音模型")
            } footer: {
                Text("Smart Turn v3.2 语义判停模型（CoreML，约 17 MB）会在首次启用语音监听时自动下载到 ~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2。")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: 4. Appearance & Dynamic Island

    private var appearancePane: some View {
        Form {
            Section {
                Picker("字幕位置", selection: $settings.captionPosition) {
                    ForEach(CaptionPosition.allCases) { position in
                        Text(position.displayName).tag(position)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("灵动岛下方会随刘海高度自动下移 10pt，保持无焦点毛玻璃层次。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.previewAssistantCaption()
                    } label: {
                        Label("预览毛玻璃字幕", systemImage: "text.bubble")
                    }
                }
            } header: {
                Text("助手字幕")
            }

            Section {
                Picker("多屏切换策略", selection: $settings.islandDisplayMode) {
                    ForEach(IslandDisplayMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(settings.islandDisplayMode.hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 6) {
                    Label("任意跨屏拖拽：按住灵动岛拖到另一块屏幕的任意位置，松手自动磁吸停靠到该屏顶部居中", systemImage: "arrow.left.and.right.square")
                    Label("刘海 / 无刘海自适应：MacBook 刘海屏自动凹形耳廓融合，外接屏自动变为悬浮药丸", systemImage: "display.2")
                    Label("右键灵动岛可随时切换「跟随点击 / 固定当前屏」或直接发送到指定显示器", systemImage: "cursorarrow.click.2")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(.vertical, 2)
            } header: {
                Text("灵动岛多屏与自适应形态")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: 5. Privacy & Security

    private var privacyPane: some View {
        Form {
            Section {
                ForEach(settings.privacyBlacklist, id: \.self) { bundleID in
                    HStack(spacing: 10) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(OpenDiveTheme.accent)
                            .font(.system(size: 12))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(PrivacyDefaults.displayName(for: bundleID))
                                .font(.system(size: 12.5, weight: .medium))
                            Text(bundleID)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            settings.removePrivacyBundleID(bundleID)
                        } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("移除 \(bundleID)")
                    }
                }

                HStack(spacing: 8) {
                    TextField("添加 App Bundle ID，例如 com.example.vault", text: $local.newBundleID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit { addBundleID() }
                    Button("添加") {
                        addBundleID()
                    }
                    .disabled(local.newBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("恢复默认") {
                        settings.resetPrivacyBlacklist()
                        local.privacyMessage = "已恢复默认隐私黑名单"
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                }

                if let privacyMessage = local.privacyMessage {
                    Text(privacyMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("隐私黑名单")
            } footer: {
                Text("命中的应用会被完全屏蔽：不读取 AX 文本，也不截取窗口图像。")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Helpers

    private var geminiModelOptions: [String] {
        let presets = ["gemini-4-live", "gemini-3.8-live", "gemini-2.5-flash-native-audio-latest"]
        if presets.contains(settings.geminiModelID) { return presets }
        return [settings.geminiModelID] + presets
    }

    private var geminiIdleMinutesBinding: Binding<Int> {
        Binding(
            get: { settings.geminiIdleDisconnectMinutes },
            set: { settings.geminiIdleDisconnectMinutes = min(30, max(1, $0)) }
        )
    }

    private func priceField(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            TextField(title, value: value, format: .number.precision(.fractionLength(0...4)))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func connectionResultBanner(_ result: ConnectionTestResult) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: result.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(result.success ? OpenDiveTheme.success : OpenDiveTheme.danger)
                .font(.system(size: 15))
            VStack(alignment: .leading, spacing: 2) {
                Text(result.success ? "连接测试通过" : "连接测试失败")
                    .font(.system(size: 12, weight: .semibold))
                Text(result.message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if result.success, let ttft = result.ttftMs {
                    Text("实测 TTFT：\(Int(ttft.rounded())) ms · \(result.provider.displayName) · \(result.model)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(OpenDiveTheme.success)
                }
            }
            Spacer()
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill((result.success ? OpenDiveTheme.success : OpenDiveTheme.danger).opacity(0.09))
        )
    }

    private func loadKeyFromKeychain(for preset: ProviderPreset) {
        do {
            local.apiKey = try model.keychain.loadAPIKey(for: preset.rawValue) ?? ""
            local.savedKeyExists = !local.apiKey.isEmpty
        } catch {
            local.apiKey = ""
            local.savedKeyExists = false
            local.keychainMessage = error.localizedDescription
            local.keychainMessageIsError = true
        }
    }

    private func saveAPIKey() {
        let providerID = settings.providerPreset.rawValue
        let trimmed = local.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if trimmed.isEmpty {
                try model.keychain.deleteAPIKey(for: providerID)
                local.savedKeyExists = false
                local.keychainMessage = settings.providerPreset.requiresAPIKey
                    ? "已清除本机加密存储中的 Key（此服务商必填）。"
                    : "已清除本机加密存储中的 Key；本地端点可留空。"
                local.keychainMessageIsError = false
            } else {
                try model.keychain.saveAPIKey(trimmed, for: providerID)
                local.savedKeyExists = true
                local.keychainMessage = "已加密保存到本机凭证库（后续重启免输密码）。"
                local.keychainMessageIsError = false
                model.log("已更新 \(settings.providerPreset.displayName) 的 API Key（本机加密库）")
            }
        } catch {
            local.savedKeyExists = false
            local.keychainMessage = "保存失败：\(error.localizedDescription)"
            local.keychainMessageIsError = true
        }
    }

    private func runConnectionTest() {
        guard !local.isTesting else { return }
        local.isTesting = true
        local.testResult = nil
        let trimmedKey = local.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let configuration = settings.makeBrainConfiguration(apiKey: trimmedKey.isEmpty ? nil : trimmedKey)
        Task {
            let result = await model.connectionTester.test(configuration: configuration)
            local.testResult = result
            local.isTesting = false
            model.log(result.message, level: result.success ? .info : .error)
        }
    }

    private func loadGeminiKeyFromKeychain() {
        let key = model.loadGeminiAPIKey()
        local.geminiKey = key
        local.geminiKeySaved = !key.isEmpty
    }

    private func saveGeminiKey() {
        do {
            try model.saveGeminiAPIKey(local.geminiKey)
            local.geminiKeySaved = !local.geminiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            local.geminiMessage = local.geminiKeySaved ? "已安全保存到 macOS 钥匙串。" : "已清除钥匙串中的 Gemini Key。"
            local.geminiMessageIsError = false
        } catch {
            local.geminiKeySaved = false
            local.geminiMessage = "保存失败：\(error.localizedDescription)"
            local.geminiMessageIsError = true
        }
    }

    private func runGeminiHandshake() {
        guard !local.isGeminiTesting else { return }
        local.isGeminiTesting = true
        local.geminiHandshake = nil
        Task {
            let result = await model.testGeminiLiveHandshake()
            await MainActor.run {
                local.isGeminiTesting = false
                local.geminiHandshake = result
            }
        }
    }

    private func addBundleID() {
        let trimmed = local.newBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if settings.privacyBlacklist.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            local.privacyMessage = "该 Bundle ID 已在黑名单中。"
        } else {
            settings.addPrivacyBundleID(trimmed)
            local.newBundleID = ""
            local.privacyMessage = "已添加 \(trimmed)"
        }
    }
}


@MainActor
private final class SettingsLocalState: ObservableObject {
    @Published var selectedPane: SettingsPane = .general
    @Published var apiKey = ""
    @Published var revealAPIKey = false
    @Published var savedKeyExists = false
    @Published var keychainMessage: String?
    @Published var keychainMessageIsError = false
    @Published var isTesting = false
    @Published var testResult: ConnectionTestResult?
    @Published var newBundleID = ""
    @Published var privacyMessage: String?
    @Published var geminiKey = ""
    @Published var geminiRevealKey = false
    @Published var geminiKeySaved = false
    @Published var geminiMessage: String?
    @Published var geminiMessageIsError = false
    @Published var geminiHandshake: GeminiHandshakeResult?
    @Published var isGeminiTesting = false
}
