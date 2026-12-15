import AppKit
import SwiftUI

/// Owns the auxiliary AppKit windows hosting SwiftUI views. The menu bar app
/// is an accessory app, so these windows are placed in front explicitly.
@MainActor
final class AppWindowManager {
    static let shared = AppWindowManager()

    private var windows: [String: NSWindow] = [:]

    private init() {}

    func showSettings(model: AppModel) {
        let view = SettingsView(model: model, settings: model.settings)
        present(
            id: "settings",
            title: "OpenDive 设置",
            size: NSSize(width: 720, height: 780),
            resizable: true,
            rootView: AnyView(view)
        )
    }

    func showOnboarding(model: AppModel) {
        let view = OnboardingView(
            model: model,
            permissions: model.permissions,
            onContinue: { [weak self] in
                self?.close(id: "onboarding")
            }
        )
        present(
            id: "onboarding",
            title: "OpenDive 权限引导",
            size: NSSize(width: 660, height: 500),
            resizable: false,
            rootView: AnyView(view)
        )
    }

    func showDiagnostics(model: AppModel) {
        let view = DiagnosticsView(model: model)
        present(
            id: "diagnostics",
            title: "OpenDive 诊断",
            size: NSSize(width: 780, height: 680),
            resizable: true,
            rootView: AnyView(view)
        )
    }

    func showVoiceModels(model: AppModel) {
        let viewModel = VoiceModelDownloadViewModel(
            downloader: model.voiceModelDownloader,
            settings: model.settings,
            onModelsChanged: { [weak model] in
                Task { @MainActor in
                    await model?.refreshVoiceModelStatus()
                }
            }
        )
        let view = VoiceModelDownloadView(
            viewModel: viewModel,
            onClose: { [weak self] in
                self?.close(id: "models")
            }
        )
        present(
            id: "models",
            title: "OpenDive 语音模型",
            size: NSSize(width: 660, height: 590),
            resizable: false,
            rootView: AnyView(view)
        )
    }

    func close(id: String) {
        windows[id]?.close()
    }

    func closeAll() {
        windows.values.forEach { $0.close() }
    }

    private func present(
        id: String,
        title: String,
        size: NSSize,
        resizable: Bool,
        rootView: AnyView
    ) {
        if let existing = windows[id] {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        var style: NSWindow.StyleMask = [.titled, .closable]
        if resizable {
            style.insert(.miniaturizable)
            style.insert(.resizable)
        }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor.windowBackgroundColor
        window.contentMinSize = NSSize(width: size.width * 0.85, height: size.height * 0.7)
        window.contentView = NSHostingView(rootView: rootView)
        window.center()
        window.setFrameAutosaveName("OpenDive.\(id)")
        windows[id] = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
