import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation

public enum PermissionKind: String, CaseIterable, Sendable, Identifiable {
    case microphone
    case accessibility
    case screenRecording

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .microphone: return "麦克风"
        case .accessibility: return "辅助功能"
        case .screenRecording: return "录屏权限"
        }
    }

    public var subtitle: String {
        switch self {
        case .microphone: return "用于端侧语音识别与全双工监听"
        case .accessibility: return "用于读取 AX 界面树、模拟点击与全局急停"
        case .screenRecording: return "用于 Canvas / 游戏等场景的按需视觉兜底"
        }
    }

    public var symbolName: String {
        switch self {
        case .microphone: return "mic.fill"
        case .accessibility: return "accessibility"
        case .screenRecording: return "rectangle.dashed.badge.record"
        }
    }

    /// Deep link to the matching Privacy & Security pane on macOS 14+.
    public var settingsURLString: String {
        switch self {
        case .microphone:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .accessibility:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .screenRecording:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        }
    }
}

@MainActor
public final class PermissionManager: ObservableObject {
    @Published public private(set) var microphoneGranted = false
    @Published public private(set) var accessibilityGranted = false
    @Published public private(set) var screenRecordingGranted = false
    @Published public private(set) var lastRefreshedAt = Date()

    public init() {
        refresh()
    }

    public var allGranted: Bool {
        microphoneGranted && accessibilityGranted && screenRecordingGranted
    }

    public func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .microphone: return microphoneGranted
        case .accessibility: return accessibilityGranted
        case .screenRecording: return screenRecordingGranted
        }
    }

    public func refresh() {
        microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibilityGranted = AXIsProcessTrusted()
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        lastRefreshedAt = Date()
    }

    /// Triggers the system consent prompt where macOS supports one.
    public func request(_ kind: PermissionKind) async {
        switch kind {
        case .microphone:
            let granted = await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { allowed in
                    continuation.resume(returning: allowed)
                }
            }
            microphoneGranted = granted
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
        refresh()
    }

    public func openSystemSettings(for kind: PermissionKind) {
        guard let url = URL(string: kind.settingsURLString) else { return }
        NSWorkspace.shared.open(url)
    }
}
