import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Visual verification hook: `open OpenDive.app --args --caption-preview`
        // shows the answer bubble for a few seconds and exits. It intentionally
        // does not touch permissions, API keys, or user settings.
        if ProcessInfo.processInfo.arguments.contains("--caption-preview") {
            let overlay = DesktopOverlayManager()
            Task { @MainActor in
                await overlay.start()
                try? await Task.sleep(for: .milliseconds(500))
                await overlay.showAssistantCaption("可以，我能看到当前窗口。")
                try? await Task.sleep(for: .seconds(8))
                await overlay.stop()
                NSApp.terminate(nil)
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--settings-preview") {
            let model = AppModel.shared
            Task { @MainActor in
                await model.bootstrap()
                AppWindowManager.shared.showSettings(model: model)
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--island-preview") {
            let overlay = DesktopOverlayManager()
            Task { @MainActor in
                await overlay.start()
                try? await Task.sleep(for: .milliseconds(500))
                await overlay.updateAudioLevel(0.72)
                await overlay.updateHUD(HUDState(
                    state: .listening,
                    mode: .drive,
                    partialTranscript: "打开浏览器",
                    statusMessage: "正在聆听…",
                    isListening: true
                ))
                try? await Task.sleep(for: .seconds(8))
                await overlay.stop()
                NSApp.terminate(nil)
            }
            return
        }
        let model = AppModel.shared
        // Build the local app index asynchronously at launch so open_app and
        // the deterministic fast path are ready before the first command.
        Task.detached(priority: .utility) {
            await ApplicationCatalog.shared.prepare()
        }
        Task { @MainActor in
            await model.bootstrap()
            model.permissions.refresh()
            if model.settings.onboardingInProgress || !model.settings.hasCompletedOnboarding {
                let step = OnboardingStep(rawValue: model.settings.onboardingResumeStep) ?? .welcome
                AppWindowManager.shared.showOnboarding(model: model, initialStep: step)
            } else if !model.permissions.allGranted {
                AppWindowManager.shared.showOnboarding(model: model, initialStep: .permissions)
            } else if !model.voiceModelsReady {
                AppWindowManager.shared.showVoiceModels(model: model)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppModel.shared.shutdownForTermination()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.shutdownForTermination()
    }
}
