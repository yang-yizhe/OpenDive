import AppKit
import CoreGraphics
import Foundation

/// Tracks recently activated non-OpenDive applications. Background tasks are
/// often started while the settings window (or no ordinary window) is focused;
/// in that case perception should target the last real user application
/// instead of failing with `no_focused_window`.
@MainActor
public final class ActiveApplicationHistory {
    public static let shared = ActiveApplicationHistory()

    private var recent: [ActiveApplicationInfo] = []
    private var observer: NSObjectProtocol?
    private let selfBundleID = Bundle.main.bundleIdentifier

    private init() {}

    public func start() {
        guard observer == nil else { return }
        if let current = ActiveApplicationInfo.currentFrontmost() {
            record(current)
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let info = ActiveApplicationInfo(
                pid: app.processIdentifier,
                bundleID: app.bundleIdentifier,
                name: app.localizedName ?? app.bundleIdentifier ?? "Unknown"
            )
            Task { @MainActor [weak self] in
                self?.record(info)
            }
        }
    }

    private func record(_ info: ActiveApplicationInfo) {
        guard !isOpenDive(info) else { return }
        recent.removeAll { $0.pid == info.pid }
        recent.insert(info, at: 0)
        if recent.count > 8 {
            recent.removeLast(recent.count - 8)
        }
    }

    private func isOpenDive(_ info: ActiveApplicationInfo) -> Bool {
        if let selfBundleID, info.bundleID == selfBundleID { return true }
        if info.bundleID == "com.opendive.app" { return true }
        return info.pid == ProcessInfo.processInfo.processIdentifier
    }

    /// Picks the current frontmost application unless it is OpenDive or has no
    /// visible ordinary window; then falls back to the most recently activated
    /// non-OpenDive application that still has a visible window.
    public func targetForPerception() -> ActiveApplicationInfo? {
        start()
        let current = ActiveApplicationInfo.currentFrontmost()
        if let current, !isOpenDive(current), hasVisibleWindow(pid: current.pid) {
            return current
        }
        if let recent = recent.first(where: { !isOpenDive($0) && hasVisibleWindow(pid: $0.pid) }) {
            return recent
        }
        if let frontWindowApp = topmostNonOpenDiveWindowApp() {
            return frontWindowApp
        }
        if let current, !isOpenDive(current) {
            return current
        }
        // Never target OpenDive's own settings/overlay window; report no
        // usable window so the orchestrator can show a clear caption instead
        // of reading or acting on the assistant's own controls.
        return nil
    }

    /// Fallback when the app was launched directly into OpenDive and no
    /// activation history was recorded yet: the frontmost ordinary window in
    /// the WindowServer list is the most recently visible user application.
    private func topmostNonOpenDiveWindowApp() -> ActiveApplicationInfo? {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }
        for window in list {
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t else { continue }
            if owner == ProcessInfo.processInfo.processIdentifier { continue }
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0 else { continue }
            guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? Double,
                  let height = bounds["Height"] as? Double,
                  width >= 80, height >= 80
            else { continue }
            guard let app = NSRunningApplication(processIdentifier: owner) else { continue }
            let info = ActiveApplicationInfo(
                pid: owner,
                bundleID: app.bundleIdentifier,
                name: app.localizedName ?? app.bundleIdentifier ?? "Unknown"
            )
            if !isOpenDive(info) { return info }
        }
        return nil
    }

    private func hasVisibleWindow(pid: pid_t) -> Bool {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return false
        }
        return list.contains { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, owner == pid else {
                return false
            }
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            if layer != 0 { return false }
            guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? Double,
                  let height = bounds["Height"] as? Double
            else { return true }
            return width >= 80 && height >= 80
        }
    }
}
