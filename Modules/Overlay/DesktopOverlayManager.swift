import AppKit
import Combine
import SwiftUI

/// Manages one click-through transparent overlay window per connected display
/// plus the interactive floating capsule.
@MainActor
public final class DesktopOverlayManager: OverlayManagerProtocol {
    private let canvasModel = OverlayCanvasModel()
    private let hudStore = OverlayHUDStore()
    private var overlayWindows: [NSWindow] = []
    private var capsule: FloatingCapsuleController?
    private var assistantCaption: AssistantCaptionController?
    private var screenObserver: NSObjectProtocol?
    private var callbacks = OverlayCallbacks()
    private let captionPositionProvider: @MainActor () -> CaptionPosition
    private var started = false

    public init(
        captionPositionProvider: @escaping @MainActor () -> CaptionPosition = { .belowIsland }
    ) {
        self.captionPositionProvider = captionPositionProvider
    }

    public func setCallbacks(_ callbacks: OverlayCallbacks) {
        self.callbacks = callbacks
    }

    public func start() async {
        guard !started else { return }
        started = true
        rebuildOverlayWindows()
        let controller = FloatingCapsuleController(store: hudStore, callbacks: callbacks)
        capsule = controller
        controller.show()
        assistantCaption = AssistantCaptionController(
            store: hudStore,
            positionProvider: captionPositionProvider
        )
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildOverlayWindows()
            }
        }
    }

    public func stop() async {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        screenObserver = nil
        overlayWindows.forEach { window in
            window.orderOut(nil)
            window.close()
        }
        overlayWindows.removeAll()
        capsule?.close()
        capsule = nil
        assistantCaption?.close()
        assistantCaption = nil
        canvasModel.clearAll()
        hudStore.confirmation = nil
        started = false
    }

    public func showAim(at frame: CGRect, label: String?, duration: TimeInterval) async {
        let clampedDuration = max(0.05, duration)
        let marker = OverlayAim(frame: frame, label: label, duration: clampedDuration)
        canvasModel.aim = marker
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(clampedDuration))
            guard let self, self.canvasModel.aim?.id == marker.id else { return }
            self.canvasModel.aim = nil
        }
    }

    public func showHint(at frame: CGRect, label: String, persistent: Bool) async {
        let marker = OverlayHint(frame: frame, label: label, persistent: persistent)
        canvasModel.hint = marker
        guard !persistent else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4.5))
            guard let self, self.canvasModel.hint?.id == marker.id else { return }
            self.canvasModel.hint = nil
        }
    }

    public func showRipple(at frame: CGRect) async {
        let marker = OverlayRipple(frame: frame, duration: 0.6)
        canvasModel.ripple = marker
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(0.65))
            guard let self, self.canvasModel.ripple?.id == marker.id else { return }
            self.canvasModel.ripple = nil
        }
    }

    public func clearTransient() async {
        canvasModel.clearAll()
        assistantCaption?.hide()
    }

    public func showConfirmation(_ request: ConfirmationRequest) async {
        hudStore.confirmation = request
        var hud = hudStore.hud
        hud.pendingConfirmation = request
        hudStore.hud = hud
    }

    public func showAssistantCaption(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let duration = captionDuration(for: trimmed)
        assistantCaption?.show(text: trimmed, duration: duration)
    }

    public func showAssistantCaptionPersistent(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Keep the answer visible while TTS may take longer than the normal
        // hold window. The orchestrator calls holdAssistantCaption after
        // playback finishes to start the 3.5–5s dynamic hold.
        assistantCaption?.show(text: trimmed, duration: 60)
    }

    public func holdAssistantCaption(for text: String) async {
        assistantCaption?.hold(duration: captionDuration(for: text))
    }

    public func showStopSummary(_ summary: StopSummary) async {
        assistantCaption?.showStopSummary(
            summary,
            duration: captionDuration(for: summary.message)
        )
    }

    /// Answers and stop summaries remain for 3.5–5 seconds depending on text
    /// length, then the capsule contracts toward the horizontal center.
    private func captionDuration(for text: String) -> TimeInterval {
        3.5 + min(1.5, Double(text.count) * 0.0125)
    }

    public func hideConfirmation() async {
        hudStore.confirmation = nil
        var hud = hudStore.hud
        hud.pendingConfirmation = nil
        hudStore.hud = hud
    }

    public func updateHUD(_ hud: HUDState) async {
        var updated = hud
        updated.pendingConfirmation = hudStore.confirmation
        hudStore.hud = updated
    }

    public func updateAudioLevel(_ level: Float) async {
        hudStore.audioLevel = min(1, max(0, level))
    }

    // MARK: - Multi-screen overlays

    private func rebuildOverlayWindows() {
        overlayWindows.forEach { window in
            window.orderOut(nil)
            window.close()
        }
        overlayWindows.removeAll()

        let screens = NSScreen.screens
        let primary = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first
        let primaryHeight = primary?.frame.height ?? 0

        for screen in screens {
            let window = PassthroughOverlayWindow(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            window.setFrame(screen.frame, display: true)
            window.level = .statusBar
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isFloatingPanel = true
            window.level = .statusBar
            window.isMovable = false
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.contentView = NSHostingView(
                rootView: OverlayCanvasView(
                    model: canvasModel,
                    screenFrame: screen.frame,
                    primaryHeight: primaryHeight
                )
            )
            window.orderFrontRegardless()
            overlayWindows.append(window)
        }
        capsule?.ensureOnScreen()
        assistantCaption?.ensureOnScreen()
    }
}

private final class PassthroughOverlayWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
