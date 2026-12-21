import AppKit
import Combine
import SwiftUI

/// Manages one transparent overlay window per connected display plus the
/// interactive floating capsule. Supports both click-through rendering (ripple,
/// hints, AI ink) and interactive fullscreen annotation mode (`⌥D`).
@MainActor
public final class DesktopOverlayManager: OverlayManagerProtocol {
    private let canvasModel = OverlayCanvasModel()
    private let hudStore = OverlayHUDStore()
    private var overlayWindows: [NSWindow] = []
    private var capsule: FloatingCapsuleController?
    private var assistantCaption: AssistantCaptionController?
    private var screenObserver: NSObjectProtocol?
    private var annotationEscLocalMonitor: Any?
    private var annotationEscGlobalMonitor: Any?
    private var annotationMouseMoveLocalMonitor: Any?
    private var annotationMouseMoveGlobalMonitor: Any?
    private var callbacks = OverlayCallbacks()
    private let captionPositionProvider: @MainActor () -> CaptionPosition
    private let islandDisplayModeProvider: @MainActor () -> IslandDisplayMode
    private let pinnedScreenDisplayIDProvider: @MainActor () -> UInt32
    private let onIslandDisplayModeChange: (@MainActor (IslandDisplayMode) -> Void)?
    private let onPinnedScreenChange: (@MainActor (UInt32) -> Void)?
    private var started = false

    public var onAnnotationModeChanged: (@MainActor (Bool) -> Void)?

    public init(
        captionPositionProvider: @escaping @MainActor () -> CaptionPosition = { .belowIsland },
        islandDisplayModeProvider: @escaping @MainActor () -> IslandDisplayMode = { .followClick },
        pinnedScreenDisplayIDProvider: @escaping @MainActor () -> UInt32 = { 0 },
        onIslandDisplayModeChange: (@MainActor (IslandDisplayMode) -> Void)? = nil,
        onPinnedScreenChange: (@MainActor (UInt32) -> Void)? = nil
    ) {
        self.captionPositionProvider = captionPositionProvider
        self.islandDisplayModeProvider = islandDisplayModeProvider
        self.pinnedScreenDisplayIDProvider = pinnedScreenDisplayIDProvider
        self.onIslandDisplayModeChange = onIslandDisplayModeChange
        self.onPinnedScreenChange = onPinnedScreenChange
    }

    public func setCallbacks(_ callbacks: OverlayCallbacks) {
        self.callbacks = callbacks
    }

    public func start() async {
        guard !started else { return }
        started = true
        rebuildOverlayWindows()
        let caption = AssistantCaptionController(
            store: hudStore,
            positionProvider: captionPositionProvider
        )
        assistantCaption = caption
        let controller = FloatingCapsuleController(
            store: hudStore,
            callbacks: callbacks,
            displayModeProvider: islandDisplayModeProvider,
            preferredDisplayIDProvider: pinnedScreenDisplayIDProvider,
            onDisplayModeChange: onIslandDisplayModeChange,
            onScreenChange: { [weak self, weak caption] displayID in
                caption?.setDisplayID(displayID)
                self?.onPinnedScreenChange?(displayID)
            }
        )
        capsule = controller
        caption.setDisplayID(controller.currentDisplayID)
        controller.show()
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
        removeAnnotationEscMonitors()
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
        canvasModel.isAnnotating = false
        hudStore.isAnnotating = false
        canvasModel.clearAll()
        hudStore.confirmation = nil
        started = false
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
        let marker = OverlayRipple(frame: frame, duration: 0.38)
        canvasModel.ripple = marker
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(420))
            guard let self, self.canvasModel.ripple?.id == marker.id else { return }
            self.canvasModel.ripple = nil
        }
    }

    public func addInkStrokes(_ strokes: [OverlayInkStroke]) async {
        guard !strokes.isEmpty else { return }
        canvasModel.inkStrokes.append(contentsOf: strokes)
        for stroke in strokes {
            guard let duration = stroke.duration else { continue }
            let strokeID = stroke.id
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(duration + 0.08))
                guard let self else { return }
                self.canvasModel.inkStrokes.removeAll { $0.id == strokeID }
            }
        }
    }

    public func clearInk(userOnly: Bool) async {
        canvasModel.clearInk(userOnly: userOnly)
    }

    public func setAnnotationMode(_ enabled: Bool) async {
        guard canvasModel.isAnnotating != enabled else { return }
        canvasModel.isAnnotating = enabled
        hudStore.isAnnotating = enabled
        if !enabled {
            if let active = canvasModel.activeUserStroke, !active.points.isEmpty {
                canvasModel.inkStrokes.append(active)
            }
            canvasModel.activeUserStroke = nil
            removeAnnotationEscMonitors()
        } else {
            updateToolbarDisplayForCursor()
            installAnnotationEscMonitors()
        }
        for window in overlayWindows {
            window.ignoresMouseEvents = !enabled
            if enabled {
                window.orderFrontRegardless()
            }
        }
        onAnnotationModeChanged?(enabled)
    }

    public func isAnnotationModeEnabled() async -> Bool {
        canvasModel.isAnnotating
    }

    public func userInkSnapshot() async -> [OverlayInkStroke] {
        var result = canvasModel.inkStrokes.filter { $0.isUserAuthored && !$0.points.isEmpty }
        if let active = canvasModel.activeUserStroke, !active.points.isEmpty {
            result.append(active)
        }
        return result
    }

    public func clearTransient() async {
        canvasModel.ripple = nil
        canvasModel.hint = nil
        // Preserve persistent user-authored strokes until consumed or cleared.
        canvasModel.inkStrokes.removeAll { !$0.isUserAuthored }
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

    public func setVoiceReplyEnabled(_ enabled: Bool) {
        hudStore.voiceReplyEnabled = enabled
    }

    // MARK: - Single-Esc exit & cross-display toolbar tracking during annotation mode

    private func updateToolbarDisplayForCursor() {
        let cursor = NSEvent.mouseLocation
        guard let screen = NSScreen.screen(containing: cursor)
            ?? NSScreen.main
            ?? NSScreen.screens.first
        else { return }
        let displayID = screen.openDiveDisplayID
        if displayID != 0, canvasModel.toolbarDisplayID != displayID {
            canvasModel.toolbarDisplayID = displayID
        }
    }

    private func installAnnotationEscMonitors() {
        if annotationEscGlobalMonitor == nil {
            annotationEscGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard event.keyCode == 53, !event.isARepeat else { return }
                Task { @MainActor [weak self] in
                    await self?.exitAndClearAnnotation()
                }
            }
            annotationEscLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                if event.keyCode == 53, !event.isARepeat {
                    Task { @MainActor [weak self] in
                        await self?.exitAndClearAnnotation()
                    }
                    return nil
                }
                return event
            }
        }
        if annotationMouseMoveGlobalMonitor == nil {
            annotationMouseMoveGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateToolbarDisplayForCursor()
                }
            }
            annotationMouseMoveLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.updateToolbarDisplayForCursor()
                }
                return event
            }
        }
    }

    private func removeAnnotationEscMonitors() {
        if let monitor = annotationEscGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            annotationEscGlobalMonitor = nil
        }
        if let monitor = annotationEscLocalMonitor {
            NSEvent.removeMonitor(monitor)
            annotationEscLocalMonitor = nil
        }
        if let monitor = annotationMouseMoveGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            annotationMouseMoveGlobalMonitor = nil
        }
        if let monitor = annotationMouseMoveLocalMonitor {
            NSEvent.removeMonitor(monitor)
            annotationMouseMoveLocalMonitor = nil
        }
    }

    private func exitAndClearAnnotation() async {
        guard canvasModel.isAnnotating else { return }
        canvasModel.clearInk(userOnly: false)
        await setAnnotationMode(false)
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
        if canvasModel.toolbarDisplayID == 0 || !screens.contains(where: { $0.openDiveDisplayID == canvasModel.toolbarDisplayID }) {
            let cursorScreen = NSScreen.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main ?? primary
            canvasModel.toolbarDisplayID = cursorScreen?.openDiveDisplayID ?? 0
        }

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
            window.ignoresMouseEvents = !canvasModel.isAnnotating
            window.isFloatingPanel = true
            window.isMovable = false
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.contentView = OverlayHostingView(
                rootView: OverlayCanvasView(
                    model: canvasModel,
                    screenFrame: screen.frame,
                    primaryHeight: primaryHeight,
                    displayID: screen.openDiveDisplayID,
                    isPrimaryDisplay: screen == primary,
                    onExitAnnotation: { [weak self] in
                        Task { @MainActor [weak self] in
                            await self?.setAnnotationMode(false)
                        }
                    }
                )
            )
            window.orderFrontRegardless()
            overlayWindows.append(window)
        }
        capsule?.ensureOnScreen()
        assistantCaption?.ensureOnScreen()
    }
}

private final class OverlayHostingView: NSHostingView<OverlayCanvasView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class PassthroughOverlayWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
