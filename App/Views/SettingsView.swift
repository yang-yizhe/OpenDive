import AppKit
import Combine
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: SettingsStore

    @StateObject private var local = SettingsLocalState()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageHeader

                engineSection

                if settings.brainProvider == .deepseek {
                    SettingsSection(
                        "模型服务商",
                        subtitle: "BYOK：使用自己的 API Key，所有推理请求直连你选择的端点。"
                    ) {
                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            Text("服务商预设")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 108, alignment: .leading)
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
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(maxWidth: 280, alignment: .leading)
                            Spacer()
                            Button("恢复默认端点") {
                                settings.resetCurrentProviderDefaults()
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11))
                        }

                        Text(settings.providerPreset.hint)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        fieldRow("Base URL") {
                            TextField("https://api.example.com/v1", text: $settings.baseURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        fieldRow("Model ID") {
                            TextField("模型 ID", text: $settings.modelID)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        Divider()

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("API Key")
                                    .font(.system(size: 12, weight: .medium))
                                    .frame(width: 108, alignment: .leading)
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

                                Button("保存到钥匙串") {
                                    saveAPIKey()
                                }
                                .buttonStyle(.bordered)
                            }

                            HStack(spacing: 6) {
                                Image(systemName: local.savedKeyExists ? "checkmark.shield.fill" : "key")
                                    .foregroundStyle(local.savedKeyExists ? OpenDiveTheme.success : Color.secondary)
                                Text(local.savedKeyExists
                                    ? "钥匙串中已保存此服务商的 Key；UserDefaults 中不保存任何密钥。"
                                    : (settings.providerPreset.requiresAPIKey
                                        ? "仅保存在 macOS 钥匙串；不会写入配置文件或日志。"
                                        : "自定义端点可留空 API Key（适用于本地 Ollama / vLLM）。"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.leading, 116)

                            if let keychainMessage = local.keychainMessage {
                                Text(keychainMessage)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(local.keychainMessageIsError ? OpenDiveTheme.danger : OpenDiveTheme.success)
                                    .padding(.leading, 116)
                            }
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
                    }
                    }
                } else {
                    geminiSection
                }

                SettingsSection(
                    "助手回答",
                    subtitle: "AI 的最终回答会显示为桌面底部的半透明字幕气泡；只展示给你的回答，不展示思考过程。"
                ) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 8) {
                            Text("回答语言")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 108, alignment: .leading)
                            Picker("回答语言", selection: $settings.replyLanguage) {
                                ForEach(AssistantReplyLanguage.allCases) { language in
                                    Text(language.displayName).tag(language)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 330, alignment: .leading)
                            Spacer()
                            Button {
                                model.previewAssistantCaption()
                            } label: {
                                Label("预览字幕", systemImage: "text.bubble")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("在屏幕底部显示一条示例回答")
                        }
                        Text(settings.replyLanguage.hint)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        Divider()

                        HStack(spacing: 8) {
                            Text("响应速度")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 108, alignment: .leading)
                            Picker("响应速度", selection: $settings.reasoningMode) {
                                ForEach(ReasoningMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 330, alignment: .leading)
                            Spacer()
                        }
                        Text(settings.reasoningMode.hint)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        Divider()

                        HStack(spacing: 8) {
                            Text("字幕位置")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 108, alignment: .leading)
                            Picker("字幕位置", selection: $settings.captionPosition) {
                                ForEach(CaptionPosition.allCases) { position in
                                    Text(position.displayName).tag(position)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 330, alignment: .leading)
                            Spacer()
                        }
                        Text("灵动岛下方会按当前灵动岛高度自动下移 10pt；窗口帧固定，只做内部弹簧动画。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        Divider()

                        HStack(spacing: 8) {
                            Text("改向语音")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 108, alignment: .leading)
                            Picker("改向语音", selection: $settings.voiceSteeringMode) {
                                ForEach(VoiceSteeringMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 330, alignment: .leading)
                            Spacer()
                        }
                        Text(settings.voiceSteeringMode.hint)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                SettingsSection(
                    "费用单价（USD / 百万 Token）",
                    subtitle: "用于诊断面板中的会话费用估算；不同服务商可按实际账单调整。"
                ) {
                    HStack(spacing: 12) {
                        priceField("未命中缓存输入", value: $settings.pricing.inputPerMillionUSD)
                        priceField("命中缓存输入", value: $settings.pricing.cachedInputPerMillionUSD)
                        priceField("输出", value: $settings.pricing.outputPerMillionUSD)
                    }
                }

                SettingsSection(
                    "模型权重来源",
                    subtitle: "FluidAudio 的 CoreML 权重支持断点续传与 SHA256 校验。"
                ) {
                    VStack(alignment: .leading, spacing: 9) {
                        Picker("模型来源", selection: $settings.modelMirror) {
                            ForEach(ModelMirror.allCases) { mirror in
                                Text(mirror.displayName).tag(mirror)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: 280, alignment: .leading)

                        if settings.modelMirror == .custom {
                            fieldRow("镜像地址") {
                                TextField("https://your-hf-mirror.example.com", text: $settings.customMirrorBaseURL)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                            }
                        }

                        Text("首次启用语音层时，应用会展示模型体积与下载进度，完成后缓存在本机。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text("Smart Turn v3.2 语义判停模型（CoreML，约 17 MB）会在首次启动语音监听时自动下载到 ~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2，不在应用包内。")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 10) {
                            Button {
                                AppWindowManager.shared.showVoiceModels(model: model)
                            } label: {
                                Label("管理 / 下载语音模型", systemImage: "arrow.down.circle")
                            }
                            .buttonStyle(.bordered)
                            Image(systemName: model.voiceModelsReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(model.voiceModelsReady ? OpenDiveTheme.success : OpenDiveTheme.warning)
                            Text(model.voiceModelsReady ? "VAD / LocalVQE / SenseVoice / Kokoro 已缓存" : "语音模型尚未完整下载")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                SettingsSection(
                    "隐私黑名单",
                    subtitle: "命中的应用会被完全屏蔽：不读取 AX 文本，也不截取窗口图像。"
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(spacing: 0) {
                            ForEach(Array(settings.privacyBlacklist.enumerated()), id: \.element) { index, bundleID in
                                HStack(spacing: 9) {
                                    Image(systemName: "lock.shield.fill")
                                        .foregroundStyle(OpenDiveTheme.accent)
                                        .font(.system(size: 12))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(PrivacyDefaults.displayName(for: bundleID))
                                            .font(.system(size: 12, weight: .medium))
                                        Text(bundleID)
                                            .font(.system(size: 10, design: .monospaced))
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
                                .padding(.vertical, 6)
                                if index < settings.privacyBlacklist.count - 1 {
                                    Divider()
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.035))
                        )

                        HStack(spacing: 8) {
                            TextField("添加 App Bundle ID，例如 com.example.vault", text: $local.newBundleID)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .onSubmit { addBundleID() }
                            Button {
                                addBundleID()
                            } label: {
                                Label("添加", systemImage: "plus")
                            }
                            .buttonStyle(.bordered)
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
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        AppWindowManager.shared.showOnboarding(model: model)
                    } label: {
                        Label("打开权限引导", systemImage: "checkmark.shield")
                    }
                    .buttonStyle(.bordered)
                    Button {
                        AppWindowManager.shared.showDiagnostics(model: model)
                    } label: {
                        Label("打开诊断面板", systemImage: "waveform.path.ecg")
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Text("OpenDive 0.1.0 · 纯 Swift 原生 · 零 Python")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(24)
        }
        .frame(width: 720, height: 780)
        .background(OpenDiveTheme.windowBackground)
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


    private var engineSection: some View {
        SettingsSection(
            "推理引擎",
            subtitle: "DeepSeek 与 Gemini Live 可热切换；切换时会自动停止另一个引擎的音频管线。"
        ) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("主引擎")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 108, alignment: .leading)
                    Picker("主引擎", selection: $settings.brainProvider) {
                        ForEach(BrainProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 330, alignment: .leading)
                    Spacer()
                }
                Text(settings.brainProvider.hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Divider()
                fieldRow("唤醒快捷键") {
                    TextField("option+cmd+space", text: $settings.wakeShortcut)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }
                Text("DeepSeek 语音监听 5 分钟无语音会自动释放麦克风；点击刘海或按此快捷键即可唤醒。Gemini Live 也使用同一唤醒快捷键。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var geminiSection: some View {
        SettingsSection(
            "Gemini Live",
            subtitle: "Google Multimodal Live API（BidiGenerateContent），BYOK；不使用第三方 SDK 或 Python。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("API Key")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 108, alignment: .leading)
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
                    .help("显示 / 隐藏 API Key")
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
                        .fixedSize(horizontal: false, vertical: true)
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
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill((result.success ? OpenDiveTheme.success : OpenDiveTheme.danger).opacity(0.09))
                    )
                }

                Divider()

                fieldRow("模型") {
                    Picker("模型", selection: $settings.geminiModelID) {
                        ForEach(geminiModelOptions, id: \.self) { modelID in
                            Text(modelID).tag(modelID)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 330, alignment: .leading)
                }
                fieldRow("自定义模型 ID") {
                    TextField("留空则使用上方选择；可填最新 Live 模型名", text: $settings.geminiCustomModelID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }
                fieldRow("WebSocket Base URL") {
                    TextField("留空使用官方默认地址，或填写你的代理 ws(s):// 地址", text: $settings.geminiBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }
                HStack(spacing: 8) {
                    Text("思考强度")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 108, alignment: .leading)
                    Picker("思考强度", selection: $settings.geminiThinkingLevel) {
                        ForEach(GeminiThinkingLevel.allCases) { level in
                            Text(level.displayName).tag(level)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 330, alignment: .leading)
                    Spacer()
                }
                HStack(spacing: 8) {
                    Text("空闲自动断开")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 108, alignment: .leading)
                    Stepper(value: geminiIdleMinutesBinding, in: 1...30) {
                        Text("\(settings.geminiIdleDisconnectMinutes) 分钟无语音/无任务后断开 WebSocket")
                            .font(.system(size: 12))
                    }
                    Spacer()
                }
                Text("连续音视频流按实时会话计费；默认 3 分钟空闲自动断开，鼠标移出/任务结束不会持续计费。实时画面只在变化且不超过 1 fps 时发送。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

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

    private var pageHeader: some View {
        HStack(spacing: 12) {
            OpenDiveLogo(size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("设置")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text("API Key、模型端点与隐私排除项")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func fieldRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 108, alignment: .leading)
            content()
        }
    }

    private func priceField(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10))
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
                .font(.system(size: 16))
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
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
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
                    ? "已清除钥匙串中的 Key（此服务商必填）。"
                    : "已清除钥匙串中的 Key；本地端点可留空。"
                local.keychainMessageIsError = false
            } else {
                try model.keychain.saveAPIKey(trimmed, for: providerID)
                local.savedKeyExists = true
                local.keychainMessage = "已安全保存到 macOS 钥匙串。"
                local.keychainMessageIsError = false
                model.log("已更新 \(settings.providerPreset.displayName) 的 API Key（钥匙串）")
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

private struct SettingsSection<Content: View>: View {
    let title: String
    let subtitle: String?
    let content: Content

    init(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
        .openDiveCard(padding: 16)
    }
}
