import AppKit
import Combine
import SwiftUI

enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome = 0
    case model = 1
    case permissions = 2
    case voice = 3
    case ready = 4

    var id: Int { rawValue }

    var stepIndex: Int { rawValue }
    static let totalConfigSteps = 4

    var shortTitle: String {
        switch self {
        case .welcome: return "欢迎"
        case .model: return "推理模型"
        case .permissions: return "系统权限"
        case .voice: return "语音与交互"
        case .ready: return "准备就绪"
        }
    }
}

private enum OnboardingModelChoice: String, CaseIterable, Identifiable {
    case deepseek
    case geminiLive
    case openRouter
    case localOllama

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deepseek: return "DeepSeek 主力"
        case .geminiLive: return "Gemini Live 实时"
        case .openRouter: return "OpenRouter 聚合"
        case .localOllama: return "本地 Ollama / vLLM"
        }
    }

    var subtitle: String {
        switch self {
        case .deepseek: return "自带 Prompt Caching 与极速直出，适合高频桌面操控。"
        case .geminiLive: return "原生实时音视频流，低延迟双向对话。"
        case .openRouter: return "一键接入多家云端视觉大模型，自带 API Key。"
        case .localOllama: return "运行在本机 Mac，无需 API Key，数据不出本地。"
        }
    }

    var dataNotice: String {
        switch self {
        case .deepseek: return "数据发送至 DeepSeek 官方 API"
        case .geminiLive: return "音视频流发送至 Google Gemini API"
        case .openRouter: return "数据发送至 OpenRouter 节点"
        case .localOllama: return "数据仅保留在你的 Mac 本机"
        }
    }

    var symbolName: String {
        switch self {
        case .deepseek: return "key.fill"
        case .geminiLive: return "sparkles"
        case .openRouter: return "square.grid.2x2.fill"
        case .localOllama: return "desktopcomputer"
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .deepseek: return "粘贴 DeepSeek API Key (sk-...)"
        case .geminiLive: return "粘贴 Gemini API Key (AIza...)"
        case .openRouter: return "粘贴 OpenRouter API Key (sk-or-...)"
        case .localOllama: return "本地端点可留空 API Key"
        }
    }

    var keyHelpURL: String {
        switch self {
        case .deepseek: return "可在 platform.deepseek.com 获取，仅加密保存在本机应用支持目录中（免反复输密码）。"
        case .geminiLive: return "可在 aistudio.google.com 获取，仅加密保存在本机应用支持目录中（免反复输密码）。"
        case .openRouter: return "可在 openrouter.ai/keys 获取，仅加密保存在本机应用支持目录中（免反复输密码）。"
        case .localOllama: return "默认连接 http://localhost:11434/v1，可在下方修改本地地址与模型。"
        }
    }
}

struct OnboardingView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var settings: SettingsStore
    let initialStep: OnboardingStep
    let onFinish: () -> Void

    @StateObject private var local: OnboardingLocalState

    init(
        model: AppModel,
        permissions: PermissionManager,
        initialStep: OnboardingStep = .welcome,
        onFinish: @escaping () -> Void
    ) {
        self.model = model
        self.permissions = permissions
        self.settings = model.settings
        self.initialStep = initialStep
        self.onFinish = onFinish
        _local = StateObject(wrappedValue: OnboardingLocalState(initialStep: initialStep))
    }

    var body: some View {
        Group {
            if local.step == .welcome {
                welcomePage
            } else {
                stepShell
            }
        }
        .frame(width: 680, height: 620)
        .background(Color(red: 0.08, green: 0.09, blue: 0.12))
        .preferredColorScheme(.dark)
        .onAppear {
            settings.onboardingInProgress = true
            settings.onboardingResumeStep = local.step.rawValue
            syncModelChoiceFromSettings()
        }
        .onChange(of: local.step) { _, newStep in
            settings.onboardingResumeStep = newStep.rawValue
        }
        .task {
            while !Task.isCancelled {
                permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: - Welcome Page

    private var welcomePage: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.10, blue: 0.22),
                    Color(red: 0.07, green: 0.15, blue: 0.30),
                    Color(red: 0.08, green: 0.10, blue: 0.16),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 0) {
                Spacer(minLength: 48)

                ZStack {
                    ForEach([250.0, 196.0, 144.0], id: \.self) { diameter in
                        Circle()
                            .stroke(Color.white.opacity(0.11), lineWidth: 1)
                            .frame(width: diameter, height: diameter)
                    }
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.16, green: 0.72, blue: 0.88).opacity(0.30),
                                    Color.clear,
                                ],
                                center: .center,
                                startRadius: 8,
                                endRadius: 96
                            )
                        )
                        .frame(width: 192, height: 192)

                    OpenDiveLogo(size: 86)
                }

                Text("OpenDive")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.top, 16)

                Text("说出你想做的事。\nOpenDive 看懂屏幕，并直接帮你完成。")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .padding(.top, 10)

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        local.step = .model
                    }
                } label: {
                    Text("开始配置")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(red: 0.12, green: 0.48, blue: 0.96))
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 28)

                Spacer(minLength: 36)

                Text("4 个简短步骤，所有选项随时可在「设置」中修改。")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.60))
                    .padding(.bottom, 26)
            }
            .padding(.horizontal, 36)
        }
    }

    // MARK: - Step Shell (Steps 1-4)

    private var stepShell: some View {
        VStack(spacing: 0) {
            heroBanner
                .frame(height: 118)
                .clipped()

            VStack(alignment: .leading, spacing: 0) {
                progressHeader
                    .padding(.top, 16)
                    .padding(.bottom, 10)

                ScrollView(.vertical, showsIndicators: false) {
                    stepBody
                        .padding(.bottom, 16)
                }
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()
                .overlay(Color.white.opacity(0.08))

            bottomNavigationBar
                .padding(.horizontal, 28)
                .padding(.vertical, 14)
                .background(Color(red: 0.07, green: 0.08, blue: 0.11))
        }
    }

    // MARK: - Hero Banner per Step

    private var heroBanner: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.13, blue: 0.28),
                    Color(red: 0.10, green: 0.20, blue: 0.36),
                    Color(red: 0.13, green: 0.15, blue: 0.24),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            switch local.step {
            case .welcome:
                EmptyView()
            case .model:
                modelHeroVisual
            case .permissions:
                permissionsHeroVisual
            case .voice:
                voiceHeroVisual
            case .ready:
                readyHeroVisual
            }
        }
    }

    private var modelHeroVisual: some View {
        HStack(spacing: 14) {
            VStack(spacing: 8) {
                heroChip("Ollama 本地", icon: "desktopcomputer", highlighted: local.modelChoice == .localOllama)
                heroChip("DeepSeek", icon: "key.fill", highlighted: local.modelChoice == .deepseek)
            }
            OpenDiveLogo(size: 52)
            VStack(spacing: 8) {
                heroChip("OpenRouter", icon: "square.grid.2x2.fill", highlighted: local.modelChoice == .openRouter)
                heroChip("Gemini Live", icon: "sparkles", highlighted: local.modelChoice == .geminiLive)
            }
        }
    }

    private var permissionsHeroVisual: some View {
        HStack(spacing: 22) {
            permissionHeroBadge(
                title: "操控",
                symbol: "hand.point.up.left.fill",
                granted: permissions.isGranted(.accessibility)
            )
            permissionHeroBadge(
                title: "看屏",
                symbol: "rectangle.dashed.badge.record",
                granted: permissions.isGranted(.screenRecording)
            )
            permissionHeroBadge(
                title: "听声",
                symbol: "mic.fill",
                granted: permissions.isGranted(.microphone)
            )
        }
    }

    private var voiceHeroVisual: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                HStack(spacing: 3) {
                    ForEach([8.0, 14.0, 20.0, 13.0, 9.0], id: \.self) { h in
                        Capsule()
                            .fill(Color(red: 0.24, green: 0.84, blue: 0.94))
                            .frame(width: 3.5, height: h)
                    }
                }
                Text("OpenDive 灵动岛 · 语音聆听")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Circle()
                    .fill(OpenDiveTheme.success)
                    .frame(width: 7, height: 7)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(Capsule(style: .continuous).fill(Color.black.opacity(0.85)))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))

            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(red: 0.45, green: 0.72, blue: 1.0))
                Text(settings.voiceReplyEnabled ? "语音播报 + 毛玻璃实时字幕已就绪" : "静音模式 · 仅显示顶部毛玻璃字幕")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Capsule(style: .continuous).fill(Color.white.opacity(0.12)))
        }
    }

    private var readyHeroVisual: some View {
        HStack(spacing: 16) {
            OpenDiveLogo(size: 50)
            VStack(alignment: .leading, spacing: 4) {
                Text("几乎完成")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("选择默认执行档位与多屏习惯，随后即可开始语音操控。")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.78))
            }
        }
    }

    private func heroChip(_ text: String, icon: String, highlighted: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
            if highlighted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(red: 0.12, green: 0.56, blue: 0.98))
            }
        }
        .foregroundStyle(highlighted ? Color(red: 0.08, green: 0.12, blue: 0.20) : Color(red: 0.12, green: 0.15, blue: 0.22))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(highlighted ? Color.white : Color.white.opacity(0.84))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(highlighted ? Color(red: 0.18, green: 0.64, blue: 1.0) : Color.clear, lineWidth: 2)
        )
    }

    private func permissionHeroBadge(title: String, symbol: String, granted: Bool) -> some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 54, height: 54)
                    .overlay(
                        Image(systemName: symbol)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color(red: 0.08, green: 0.11, blue: 0.18))
                    )
                Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(granted ? OpenDiveTheme.success : Color.secondary)
                    .background(Circle().fill(Color(red: 0.09, green: 0.14, blue: 0.24)).padding(-2))
                    .offset(x: 6, y: -6)
            }
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(red: 0.10, green: 0.13, blue: 0.20))
                .padding(.horizontal, 10)
                .padding(.vertical, 2.5)
                .background(Capsule(style: .continuous).fill(Color.white.opacity(0.92)))
        }
    }

    // MARK: - Progress Bar

    private var progressHeader: some View {
        HStack(spacing: 8) {
            ForEach(1...OnboardingStep.totalConfigSteps, id: \.self) { index in
                let isCurrent = local.step.stepIndex == index
                let isDone = local.step.stepIndex > index
                Capsule(style: .continuous)
                    .fill(
                        isCurrent
                            ? Color(red: 0.18, green: 0.64, blue: 1.0)
                            : (isDone ? Color(red: 0.18, green: 0.64, blue: 1.0).opacity(0.48) : Color.white.opacity(0.16))
                    )
                    .frame(width: isCurrent ? 28 : 14, height: 4.5)
            }

            Text("\(local.step.stepIndex) / \(OnboardingStep.totalConfigSteps) · \(local.step.shortTitle)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))
                .padding(.leading, 4)

            Spacer()
        }
    }

    // MARK: - Step Content

    @ViewBuilder
    private var stepBody: some View {
        switch local.step {
        case .welcome:
            EmptyView()
        case .model:
            modelStepView
        case .permissions:
            permissionsStepView
        case .voice:
            voiceStepView
        case .ready:
            readyStepView
        }
    }

    // MARK: Step 1 - Model & API Key

    private var modelStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("选择你的推理模型")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("它负责理解屏幕并规划每一步操作。每个选项都会明确说明数据去向。")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.68))
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(OnboardingModelChoice.allCases) { choice in
                    modelChoiceCard(choice)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                if local.modelChoice != .localOllama {
                    HStack(spacing: 8) {
                        Group {
                            if local.revealKey {
                                TextField(local.modelChoice.keyPlaceholder, text: $local.apiKeyInput)
                            } else {
                                SecureField(local.modelChoice.keyPlaceholder, text: $local.apiKeyInput)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))

                        Button {
                            local.revealKey.toggle()
                        } label: {
                            Image(systemName: local.revealKey ? "eye.slash" : "eye")
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .buttonStyle(.borderless)

                        Button {
                            saveAndTestModelConnection()
                        } label: {
                            if local.isTestingModel {
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.small)
                                    Text("测试中")
                                }
                            } else {
                                Text("保存并测试")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(local.isTestingModel)
                    }
                } else {
                    HStack(spacing: 8) {
                        TextField("本地 Base URL", text: $settings.baseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        Button {
                            saveAndTestModelConnection()
                        } label: {
                            if local.isTestingModel {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("测试本地连通")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(local.isTestingModel)
                    }
                }

                HStack(spacing: 10) {
                    Text("模型 ID")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                    if local.modelChoice == .geminiLive {
                        TextField("gemini-2.5-flash-native-audio-latest", text: $settings.geminiModelID)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(maxWidth: 280)
                    } else {
                        TextField("deepseek-flash", text: $settings.modelID)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(maxWidth: 280)
                    }
                    Spacer()
                    if local.hasSavedKey && local.modelChoice != .localOllama {
                        Label("已加密保存", systemImage: "checkmark.shield.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(OpenDiveTheme.success)
                    }
                }

                Text(local.modelChoice.keyHelpURL)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.55))

                if let status = local.modelStatusMessage {
                    HStack(spacing: 6) {
                        Image(systemName: local.modelStatusIsError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                            .foregroundStyle(local.modelStatusIsError ? OpenDiveTheme.danger : OpenDiveTheme.success)
                        Text(status)
                            .font(.system(size: 11.5))
                            .foregroundStyle(local.modelStatusIsError ? OpenDiveTheme.danger : OpenDiveTheme.success)
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func modelChoiceCard(_ choice: OnboardingModelChoice) -> some View {
        let selected = local.modelChoice == choice
        return Button {
            selectModelChoice(choice)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(selected ? Color(red: 0.14, green: 0.56, blue: 0.98) : Color.white.opacity(0.12))
                        Image(systemName: choice.symbolName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 26, height: 26)

                    Text(choice.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)

                    Spacer()

                    if selected {
                        Label("已选", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(red: 0.35, green: 0.78, blue: 1.0))
                    }
                }

                Text(choice.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(choice.dataNotice)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Color(red: 0.10, green: 0.30, blue: 0.54).opacity(0.55) : Color.white.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        selected ? Color(red: 0.24, green: 0.68, blue: 1.0) : Color.white.opacity(0.10),
                        lineWidth: selected ? 1.6 : 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Step 2 - System Permissions

    private var permissionsStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("让 OpenDive 能看、能听、能操作")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("点击按钮会直接跳转到对应的系统设置页；授权状态每秒自动刷新。")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.68))
            }

            VStack(spacing: 10) {
                ForEach(PermissionKind.allCases) { kind in
                    permissionRow(kind)
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "arrow.clockwise.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color(red: 0.35, green: 0.78, blue: 1.0))
                VStack(alignment: .leading, spacing: 2) {
                    Text("开启「屏幕录制」后需重启应用生效")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                    Text("重启后会自动回到当前第 2 步，不会跳过后续语音与模型配置。")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.62))
                }
                Spacer(minLength: 8)
                Button("重启生效") {
                    relaunchAppKeepingStep()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color(red: 0.10, green: 0.22, blue: 0.38).opacity(0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color(red: 0.24, green: 0.68, blue: 1.0).opacity(0.32), lineWidth: 1)
            )

            Text("如果现在不方便开启，可以先点右下角「继续」，稍后在菜单栏 →「权限引导」中补全。")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func permissionRow(_ kind: PermissionKind) -> some View {
        let granted = permissions.isGranted(kind)
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill((granted ? OpenDiveTheme.success : Color(red: 0.20, green: 0.60, blue: 1.0)).opacity(0.16))
                Image(systemName: kind.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(granted ? OpenDiveTheme.success : Color(red: 0.35, green: 0.78, blue: 1.0))
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(kind.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11.5))
                Text(granted ? "已授权" : "未授权")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(granted ? OpenDiveTheme.success : .white.opacity(0.65))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(granted ? OpenDiveTheme.success.opacity(0.14) : Color.white.opacity(0.06))
            )

            if kind == .microphone {
                Button {
                    local.requestingPermission = kind
                    Task {
                        await permissions.request(kind)
                        local.requestingPermission = nil
                    }
                } label: {
                    if local.requestingPermission == kind {
                        ProgressView().controlSize(.small).frame(width: 72)
                    } else {
                        Text(granted ? "重新检查" : "请求授权")
                            .frame(width: 72)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(local.requestingPermission != nil)
            } else {
                Button("打开设置") {
                    permissions.openSystemSettings(for: kind)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(granted ? OpenDiveTheme.success.opacity(0.32) : Color.white.opacity(0.09), lineWidth: 1)
        )
    }

    // MARK: Step 3 - Voice & Shortcut

    private var voiceStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("语音、音色与全局快捷键")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("随时按快捷键开启或暂停语音监听；你也可以决定是否开启 AI 语音播报。")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.68))
            }

            // Shortcut row
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("语音开关快捷键（双向）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("按一次开始监听，再按一次立即暂停并释放麦克风。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.62))
                }
                Spacer()
                HotkeyRecorderButton(shortcut: $settings.wakeShortcut)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))

            // Voice reply + TTS
            VStack(alignment: .leading, spacing: 10) {
                Toggle("开启 AI 语音回复（关闭后仅显示顶部毛玻璃字幕）", isOn: $settings.voiceReplyEnabled)
                    .font(.system(size: 13, weight: .semibold))

                if settings.voiceReplyEnabled {
                    Picker("语音引擎", selection: $settings.ttsEngine) {
                        ForEach(TTSEngineKind.allCases) { engine in
                            Text(engine.displayName).tag(engine)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 10) {
                        if settings.ttsEngine == .kokoro {
                            Picker("音色", selection: $settings.kokoroVoiceID) {
                                ForEach(KokoroVoicePreset.allCases) { preset in
                                    Text(preset.displayName).tag(preset.rawValue)
                                }
                            }
                            .labelsHidden()
                        } else {
                            Picker("系统音色", selection: $settings.systemVoiceIdentifier) {
                                Text("自动选择最佳中文 / Siri 语音").tag("")
                                ForEach(SystemVoiceCatalog.availableChineseVoices()) { voice in
                                    Text(voice.displayName).tag(voice.id)
                                }
                            }
                            .labelsHidden()
                        }

                        Button {
                            model.previewVoiceReply()
                        } label: {
                            if model.isPreviewingVoice {
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.small)
                                    Text("试听中")
                                }
                            } else {
                                Label("试听", systemImage: "speaker.wave.2.fill")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isPreviewingVoice)
                    }

                    if let status = model.voicePreviewStatus {
                        Text(status)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))

            // Local voice models cache check
            HStack(spacing: 10) {
                Image(systemName: model.voiceModelsReady ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(model.voiceModelsReady ? OpenDiveTheme.success : OpenDiveTheme.warning)
                    .font(.system(size: 16))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.voiceModelsReady ? "本地语音识别与合成模型已就绪" : "端侧语音模型尚未完整缓存")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("用于完全离线的语音唤醒、识别与 Kokoro 播报。")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Button(model.voiceModelsReady ? "查看缓存" : "下载模型") {
                    AppWindowManager.shared.showVoiceModels(model: model)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
        }
    }

    // MARK: Step 4 - Ready & Safety

    private var readyStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("一切准备就绪")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("确认默认的操控安全档位与多屏灵动岛习惯，随时可在灵动岛或设置中切换。")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.68))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("默认运行模式")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Picker("运行模式", selection: Binding(
                    get: { model.hud.mode },
                    set: { model.setMode($0) }
                )) {
                    ForEach(ExecutionMode.allCases) { mode in
                        Text("\(mode.title) · \(mode.chineseTitle)").tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                Text(model.hud.mode.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                Text("多显示器灵动岛策略")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Picker("多屏策略", selection: $settings.islandDisplayMode) {
                    ForEach(IslandDisplayMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                Text(settings.islandDisplayMode.hint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))

            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(OpenDiveTheme.success)
                    .font(.system(size: 17))
                VStack(alignment: .leading, spacing: 2) {
                    Text("隐私黑名单与接管急停已启用")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("密码管理器（如 1Password、钥匙串等）默认屏蔽截屏与文本读取；执行期间一旦你晃动鼠标或按键会立刻交还控制权。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(OpenDiveTheme.success.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(OpenDiveTheme.success.opacity(0.28), lineWidth: 1))
        }
    }

    // MARK: - Bottom Bar

    private var bottomNavigationBar: some View {
        HStack {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if let prev = OnboardingStep(rawValue: local.step.rawValue - 1) {
                        local.step = prev
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text("返回")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.75))
            }
            .buttonStyle(.plain)

            Spacer()

            if local.step == .permissions {
                let grantedCount = PermissionKind.allCases.filter { permissions.isGranted($0) }.count
                Text("已授权 \(grantedCount) / \(PermissionKind.allCases.count)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .padding(.trailing, 8)
            } else if local.step != .ready {
                Button("跳过") {
                    advanceStep()
                }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .padding(.trailing, 10)
            }

            Button {
                if local.step == .ready {
                    finishOnboarding()
                } else {
                    advanceStep()
                }
            } label: {
                Text(local.step == .ready ? "完成并启动 OpenDive" : "继续")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(red: 0.12, green: 0.48, blue: 0.96))
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: - Actions

    private func advanceStep() {
        if local.step == .model {
            persistCurrentKeySilently()
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            if let next = OnboardingStep(rawValue: local.step.rawValue + 1) {
                local.step = next
            }
        }
    }

    private func finishOnboarding() {
        permissions.refresh()
        settings.onboardingInProgress = false
        settings.onboardingResumeStep = 0
        model.completeOnboarding()
        onFinish()
    }

    private func relaunchAppKeepingStep() {
        settings.onboardingInProgress = true
        settings.onboardingResumeStep = local.step.rawValue
        UserDefaults.standard.synchronize()
        let bundlePath = Bundle.main.bundlePath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.6; open -n \"$1\"", "_", bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }

    private func syncModelChoiceFromSettings() {
        if settings.brainProvider == .geminiLive {
            local.modelChoice = .geminiLive
            local.apiKeyInput = model.loadGeminiAPIKey()
            local.hasSavedKey = !local.apiKeyInput.isEmpty
        } else {
            switch settings.providerPreset {
            case .deepSeekOfficial:
                local.modelChoice = .deepseek
            case .openRouter:
                local.modelChoice = .openRouter
            case .custom:
                local.modelChoice = .localOllama
            }
            let key = (try? model.keychain.loadAPIKey(for: settings.providerPreset.rawValue)) ?? ""
            local.apiKeyInput = key
            local.hasSavedKey = !key.isEmpty
        }
    }

    private func selectModelChoice(_ choice: OnboardingModelChoice) {
        local.modelChoice = choice
        local.modelStatusMessage = nil
        switch choice {
        case .deepseek:
            settings.brainProvider = .deepseek
            settings.applyPreset(.deepSeekOfficial)
            let key = (try? model.keychain.loadAPIKey(for: ProviderPreset.deepSeekOfficial.rawValue)) ?? ""
            local.apiKeyInput = key
            local.hasSavedKey = !key.isEmpty
        case .openRouter:
            settings.brainProvider = .deepseek
            settings.applyPreset(.openRouter)
            let key = (try? model.keychain.loadAPIKey(for: ProviderPreset.openRouter.rawValue)) ?? ""
            local.apiKeyInput = key
            local.hasSavedKey = !key.isEmpty
        case .localOllama:
            settings.brainProvider = .deepseek
            settings.applyPreset(.custom)
            local.apiKeyInput = ""
            local.hasSavedKey = false
        case .geminiLive:
            settings.brainProvider = .geminiLive
            let key = model.loadGeminiAPIKey()
            local.apiKeyInput = key
            local.hasSavedKey = !key.isEmpty
        }
    }

    private func persistCurrentKeySilently() {
        let trimmed = local.apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if local.modelChoice == .geminiLive {
            try? model.saveGeminiAPIKey(trimmed)
            local.hasSavedKey = true
        } else if local.modelChoice != .localOllama {
            try? model.keychain.saveAPIKey(trimmed, for: settings.providerPreset.rawValue)
            local.hasSavedKey = true
        }
    }

    private func saveAndTestModelConnection() {
        guard !local.isTestingModel else { return }
        local.isTestingModel = true
        local.modelStatusMessage = nil

        let trimmed = local.apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if local.modelChoice == .geminiLive {
            do {
                try model.saveGeminiAPIKey(trimmed)
                local.hasSavedKey = !trimmed.isEmpty
            } catch {
                local.isTestingModel = false
                local.modelStatusMessage = "保存失败：\(error.localizedDescription)"
                local.modelStatusIsError = true
                return
            }
            Task {
                let result = await model.testGeminiLiveHandshake()
                await MainActor.run {
                    local.isTestingModel = false
                    local.modelStatusIsError = !result.success
                    local.modelStatusMessage = result.success
                        ? "Gemini Live 握手成功（\(Int((result.latencyMs ?? 0).rounded())) ms）"
                        : "握手失败：\(result.message)"
                }
            }
            return
        }

        if local.modelChoice != .localOllama {
            do {
                if !trimmed.isEmpty {
                    try model.keychain.saveAPIKey(trimmed, for: settings.providerPreset.rawValue)
                    local.hasSavedKey = true
                }
            } catch {
                local.isTestingModel = false
                local.modelStatusMessage = "保存 Key 失败：\(error.localizedDescription)"
                local.modelStatusIsError = true
                return
            }
        }

        let configuration = settings.makeBrainConfiguration(apiKey: trimmed.isEmpty ? nil : trimmed)
        Task {
            let result = await model.connectionTester.test(configuration: configuration)
            await MainActor.run {
                local.isTestingModel = false
                local.modelStatusIsError = !result.success
                if result.success, let ttft = result.ttftMs {
                    local.modelStatusMessage = "连接测试通过 · 首字延迟 \(Int(ttft.rounded())) ms"
                } else {
                    local.modelStatusMessage = result.message
                }
            }
        }
    }
}

@MainActor
private final class OnboardingLocalState: ObservableObject {
    @Published var step: OnboardingStep
    @Published var modelChoice: OnboardingModelChoice = .deepseek
    @Published var apiKeyInput = ""
    @Published var revealKey = false
    @Published var hasSavedKey = false
    @Published var isTestingModel = false
    @Published var modelStatusMessage: String?
    @Published var modelStatusIsError = false
    @Published var requestingPermission: PermissionKind?

    init(initialStep: OnboardingStep) {
        self.step = initialStep
    }
}
