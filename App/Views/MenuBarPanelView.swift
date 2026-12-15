import AppKit
import SwiftUI

struct MenuBarPanelView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header

            statusCard

            if !model.permissions.allGranted {
                permissionWarning
            }

            modeSection

            if let confirmation = model.hud.pendingConfirmation {
                confirmationSection(confirmation)
            }

            actionButtons

            Divider()

            footer
        }
        .padding(16)
        .frame(width: 360)
        .background(OpenDiveTheme.windowBackground)
    }

    private var header: some View {
        HStack(spacing: 11) {
            OpenDiveLogo(size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("OpenDive")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Text("原生全双工桌面 AI 操控")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            StatusPill(
                text: model.hud.state.title,
                color: stateColor
            )
        }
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

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: model.menuBarSymbol)
                    .foregroundStyle(OpenDiveTheme.accent)
                Text(model.hud.statusMessage)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
            }

            let transcript = model.hud.partialTranscript.isEmpty
                ? model.hud.finalTranscript
                : model.hud.partialTranscript
            if !transcript.isEmpty {
                Text(transcript)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            } else if let lastAction = model.hud.lastActionDescription {
                Text(lastAction)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 14) {
                Label("\(model.hud.actionsThisTurn) 个动作", systemImage: "bolt")
                if let ttft = model.hud.lastInteractionTTFTMs {
                    Label("\(Int(ttft.rounded())) ms TTFT", systemImage: "timer")
                }
                Spacer()
                Text(model.settings.hasCompletedOnboarding ? "已就绪" : "待完成引导")
                    .foregroundStyle(model.settings.hasCompletedOnboarding ? OpenDiveTheme.success : OpenDiveTheme.warning)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .openDiveCard()
    }

    private var permissionWarning: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(OpenDiveTheme.warning)
            Text("还有系统权限未授予，语音与操控暂不可用")
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("去授权") {
                AppWindowManager.shared.showOnboarding(model: model)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(OpenDiveTheme.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(OpenDiveTheme.warning.opacity(0.11))
        )
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("运行模式")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(ExecutionMode.allCases) { mode in
                    Button {
                        model.setMode(mode)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: mode.symbolName)
                                .font(.system(size: 14, weight: .semibold))
                            Text(mode.title)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(model.hud.mode == mode ? Color.white : Color.primary)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(model.hud.mode == mode ? OpenDiveTheme.accent : Color.primary.opacity(0.06))
                        )
                    }
                    .buttonStyle(.plain)
                    .help(mode.summary)
                }
            }
            Text(model.hud.mode.summary)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 10) {
            Button {
                model.toggleListening()
            } label: {
                Label(
                    model.listeningEnabled ? "暂停监听" : "开启语音监听",
                    systemImage: model.listeningEnabled ? "pause.fill" : "mic.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(model.listeningEnabled ? OpenDiveTheme.accentSecondary : OpenDiveTheme.accent)

            Button(role: .destructive) {
                model.stopEverything()
            } label: {
                Label("停止", systemImage: "stop.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large)
    }

    private func confirmationSection(_ confirmation: ConfirmationRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(OpenDiveTheme.warning)
                Text(confirmation.source == .safetyGuard ? "本地安全规则拦截" : "需要你的确认")
                    .font(.system(size: 12, weight: .semibold))
            }
            Text(confirmation.message)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("取消") {
                    model.respondToConfirmation(false)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("确认") {
                    model.respondToConfirmation(true)
                }
                .buttonStyle(.borderedProminent)
                .tint(OpenDiveTheme.danger)
                .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(OpenDiveTheme.warning.opacity(0.11))
        )
    }

    private var footer: some View {
        HStack(spacing: 6) {
            footerButton("设置", systemImage: "gearshape") {
                AppWindowManager.shared.showSettings(model: model)
            }
            footerButton("权限引导", systemImage: "checkmark.shield") {
                AppWindowManager.shared.showOnboarding(model: model)
            }
            footerButton("模型", systemImage: "cube") {
                AppWindowManager.shared.showVoiceModels(model: model)
            }
            footerButton("诊断", systemImage: "waveform.path.ecg") {
                AppWindowManager.shared.showDiagnostics(model: model)
            }
            Spacer(minLength: 2)
            footerButton("退出", systemImage: "power") {
                NSApp.terminate(nil)
            }
        }
    }

    private func footerButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 13))
                Text(title)
                    .font(.system(size: 10))
            }
            .frame(minWidth: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(title)
    }
}
