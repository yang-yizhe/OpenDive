import AppKit
import Combine
import SwiftUI

struct MenuBarPanelView: View {
    @ObservedObject var model: AppModel

    private var isTaskActive: Bool {
        model.hud.taskMode != nil
            || model.hud.state == .executing
            || model.hud.state == .speculating
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerControlCard

            if !model.permissions.allGranted {
                permissionWarning
            }

            if let confirmation = model.hud.pendingConfirmation {
                confirmationSection(confirmation)
            }

            if isTaskActive {
                activeTaskBanner
            }

            modeSection

            Divider()
                .opacity(0.6)

            menuRows
        }
        .padding(14)
        .frame(width: 316)
        .background(OpenDiveVisualEffectView(material: .popover, blendingMode: .behindWindow))
    }

    // MARK: - Top Control Center card

    private var headerControlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                OpenDiveLogo(size: 32)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("OpenDive")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                    Text(statusSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(
                    get: { model.listeningEnabled },
                    set: { newValue in
                        if newValue != model.listeningEnabled {
                            model.toggleListening()
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(model.listeningEnabled ? "暂停语音监听" : "开启语音监听")
            }

            let transcript = model.hud.partialTranscript.isEmpty
                ? model.hud.finalTranscript
                : model.hud.partialTranscript
            if !transcript.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(stateColor)
                    Text(transcript)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary.opacity(0.88))
                        .lineLimit(2)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            }

            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(stateColor)
                        .frame(width: 6, height: 6)
                    Text(model.hud.state.title)
                        .font(.system(size: 11, weight: .medium))
                }

                if model.hud.actionsThisTurn > 0 {
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text("\(model.hud.actionsThisTurn) 个动作")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if let ttft = model.hud.lastInteractionTTFTMs {
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text("\(Int(ttft.rounded())) ms")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Button {
                    model.toggleVoiceReply()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.settings.voiceReplyEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(model.settings.voiceReplyEnabled ? "语音开" : "静音")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(model.settings.voiceReplyEnabled ? OpenDiveTheme.accent : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(model.settings.voiceReplyEnabled ? OpenDiveTheme.accent.opacity(0.12) : Color.primary.opacity(0.06))
                    )
                }
                .buttonStyle(.plain)
                .help(model.settings.voiceReplyEnabled ? "AI 语音回复已开启（点击静音，仅保留文字字幕）" : "AI 语音回复已静音（点击开启语音播报）")
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }

    private var statusSubtitle: String {
        let msg = model.hud.statusMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        if msg.isEmpty || msg == model.hud.state.title {
            return model.listeningEnabled ? "正在聆听你的语音指令" : "语音监听未开启"
        }
        return msg
    }

    private var stateColor: Color {
        switch model.hud.state {
        case .executing, .speculating: return OpenDiveTheme.accent
        case .listening: return OpenDiveTheme.success
        case .waitingConfirm: return OpenDiveTheme.warning
        case .paused: return OpenDiveTheme.danger
        case .idle: return .secondary
        }
    }

    // MARK: - Contextual active task stop bar

    private var activeTaskBanner: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.hud.taskGoal ?? "正在执行任务")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                if let action = model.hud.lastActionDescription {
                    Text(action)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Button(role: .destructive) {
                model.stopEverything()
            } label: {
                Label("停止", systemImage: "stop.fill")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(OpenDiveTheme.danger)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(OpenDiveTheme.accent.opacity(0.08))
        )
    }

    private var permissionWarning: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(OpenDiveTheme.warning)
                .font(.system(size: 12))
            Text("需要授予系统权限才能开始操控")
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("去授权") {
                AppWindowManager.shared.showOnboarding(model: model, initialStep: .permissions)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(OpenDiveTheme.warning.opacity(0.11))
        )
    }

    // MARK: - Segmented Mode Switcher

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("运行模式")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(model.hud.mode.chineseTitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            Picker("运行模式", selection: Binding(
                get: { model.hud.mode },
                set: { model.setMode($0) }
            )) {
                ForEach(ExecutionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            Text(model.hud.mode.summary)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func confirmationSection(_ confirmation: ConfirmationRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(OpenDiveTheme.warning)
                Text(confirmation.source == .safetyGuard ? "安全规则拦截" : "需要你的确认")
                    .font(.system(size: 12, weight: .semibold))
            }
            Text(confirmation.message)
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("取消") {
                    model.respondToConfirmation(false)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("确认执行") {
                    model.respondToConfirmation(true)
                }
                .buttonStyle(.borderedProminent)
                .tint(OpenDiveTheme.danger)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(OpenDiveTheme.warning.opacity(0.11))
        )
    }

    // MARK: - Native macOS menu list rows

    private var menuRows: some View {
        VStack(spacing: 2) {
            MenuRowButton("设置…", systemImage: "gearshape", shortcut: "⌘,") {
                AppWindowManager.shared.showSettings(model: model)
            }
            MenuRowButton("权限引导", systemImage: "checkmark.shield", badge: model.permissions.allGranted ? nil : "待完成") {
                AppWindowManager.shared.showOnboarding(model: model, initialStep: .permissions)
            }
            MenuRowButton("语音模型", systemImage: "waveform.badge.mic", badge: model.voiceModelsReady ? nil : "未下载") {
                AppWindowManager.shared.showVoiceModels(model: model)
            }
            MenuRowButton("诊断与遥测", systemImage: "waveform.path.ecg") {
                AppWindowManager.shared.showDiagnostics(model: model)
            }

            Divider()
                .padding(.vertical, 4)
                .opacity(0.6)

            MenuRowButton("退出 OpenDive", systemImage: "power", shortcut: "⌘Q", isDestructive: true) {
                NSApp.terminate(nil)
            }
        }
    }
}

@MainActor
private final class MenuRowHoverState: ObservableObject {
    @Published var hovering = false
}

private struct MenuRowButton: View {
    let title: String
    let systemImage: String
    var shortcut: String? = nil
    var badge: String? = nil
    var isDestructive: Bool = false
    let action: () -> Void

    @StateObject private var hoverState = MenuRowHoverState()

    init(
        _ title: String,
        systemImage: String,
        shortcut: String? = nil,
        badge: String? = nil,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.badge = badge
        self.isDestructive = isDestructive
        self.action = action
    }

    var body: some View {
        let hovering = hoverState.hovering
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(isDestructive ? OpenDiveTheme.danger : (hovering ? .white : .secondary))
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(isDestructive ? OpenDiveTheme.danger : (hovering ? .white : .primary))
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(hovering ? .white : OpenDiveTheme.warning)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill((hovering ? Color.white : OpenDiveTheme.warning).opacity(0.16)))
                }
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(hovering ? Color.white.opacity(0.82) : Color.secondary.opacity(0.72))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering ? Color.accentColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoverState.hovering = $0 }
    }
}
