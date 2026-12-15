import SwiftUI

/// Entry point used only by the Xcode application target. The SwiftPM build
/// uses `OpenDiveLauncher` instead.
@main
struct OpenDiveXcodeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanelView(model: model)
        } label: {
            Label("OpenDive", systemImage: model.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}
