import SwiftUI

struct OnboardingView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var permissions: PermissionManager
    let onContinue: () -> Void

    @StateObject private var local = OnboardingLocalState()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header

            VStack(spacing: 10) {
                ForEach(PermissionKind.allCases) { kind in
                    permissionRow(kind)
                }
            }

            readinessBanner

            HStack {
                Text("权限状态每秒自动刷新；授权后无需重启应用。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    permissions.refresh()
                    model.completeOnboarding()
                    onContinue()
                    if !model.voiceModelsReady {
                        AppWindowManager.shared.showVoiceModels(model: model)
                    }
                } label: {
                    Label("进入 OpenDive", systemImage: "arrow.right.circle.fill")
                        .frame(minWidth: 128)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!permissions.allGranted)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 660)
        .frame(minHeight: 500)
        .background(OpenDiveTheme.windowBackground)
        .task {
            while !Task.isCancelled {
                permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            OpenDiveLogo(size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text("欢迎使用 OpenDive")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text("只需授予三项系统权限，所有语音与桌面感知都在本机完成。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            StatusPill(
                text: permissions.allGranted ? "全部就绪" : "待授权",
                color: permissions.allGranted ? OpenDiveTheme.success : OpenDiveTheme.warning
            )
        }
    }

    private func permissionRow(_ kind: PermissionKind) -> some View {
        let granted = permissions.isGranted(kind)
        return HStack(alignment: .center, spacing: 14) {
            ZStack {
                Circle()
                    .fill((granted ? OpenDiveTheme.success : OpenDiveTheme.accent).opacity(0.12))
                Image(systemName: kind.symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(granted ? OpenDiveTheme.success : OpenDiveTheme.accent)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(kind.title)
                        .font(.system(size: 14, weight: .semibold))
                    if granted {
                        Label("已授权", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(OpenDiveTheme.success)
                    } else {
                        Text("未授权")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(OpenDiveTheme.warning)
                    }
                }
                Text(kind.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                local.requesting = kind
                Task {
                    await permissions.request(kind)
                    local.requesting = nil
                }
            } label: {
                if local.requesting == kind {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 70)
                } else {
                    Text(granted ? "重新检查" : "授权")
                        .frame(width: 70)
                }
            }
            .buttonStyle(.bordered)
            .disabled(local.requesting != nil)

            Button("前往系统设置") {
                permissions.openSystemSettings(for: kind)
            }
            .buttonStyle(.borderedProminent)
            .tint(granted ? Color.secondary : OpenDiveTheme.accent)
        }
        .openDiveCard(padding: 13)
    }

    private var readinessBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: permissions.allGranted ? "checkmark.seal.fill" : "lock.shield")
                .font(.system(size: 20))
                .foregroundStyle(permissions.allGranted ? OpenDiveTheme.success : OpenDiveTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(permissions.allGranted ? "三项权限均已就绪" : "还需要完成授权")
                    .font(.system(size: 13, weight: .semibold))
                Text(permissions.allGranted
                    ? "你可以进入主界面，从菜单栏开启语音监听。"
                    : "部分权限需要你在系统设置中手动打开开关。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill((permissions.allGranted ? OpenDiveTheme.success : OpenDiveTheme.accent).opacity(0.09))
        )
    }
}

@MainActor
private final class OnboardingLocalState: ObservableObject {
    @Published var requesting: PermissionKind?
}
