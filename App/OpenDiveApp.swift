import SwiftUI

/// Native menu-bar application entry point.
@MainActor
public struct OpenDiveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared

    public init() {}

    public var body: some Scene {
        MenuBarExtra {
            MenuBarPanelView(model: model)
        } label: {
            Label("OpenDive", systemImage: model.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}
