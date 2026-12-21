import AppKit
import Combine
import QuartzCore
import SwiftUI

extension NSScreen {
    var openDiveDisplayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    var openDiveDisplayName: String {
        let name = localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "显示器 \(openDiveDisplayID)" : name
    }

    static func screen(forDisplayID id: CGDirectDisplayID) -> NSScreen? {
        guard id != 0 else { return nil }
        return NSScreen.screens.first(where: { $0.openDiveDisplayID == id })
    }

    static func screen(containing point: NSPoint) -> NSScreen? {
        if let exact = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            return exact
        }
        return NSScreen.screens.min(by: { a, b in
            let da = hypot(point.x - a.frame.midX, point.y - a.frame.midY)
            let db = hypot(point.x - b.frame.midX, point.y - b.frame.midY)
            return da < db
        })
    }
}

/// The three visible states of the top island.
enum IslandPresentation: Sendable, Equatable {
    case idle
    case compact
    case expanded
}

/// Geometry for every island state. All rectangles are in AppKit global screen
/// coordinates (origin bottom-left), the same space as `NSEvent.mouseLocation`.
struct IslandLayout: Sendable, Equatable {
    let panelSize: CGSize
    let islandSize: CGSize
    let islandTopInset: CGFloat
    let islandCenterX: CGFloat
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let hasNotch: Bool
    let visibleGlobalRect: CGRect
    let hoverGlobalRect: CGRect
    let interactiveGlobalRect: CGRect
}

/// Reads the physical MacBook notch from NSScreen and derives all island
/// layouts. On notched displays the silhouette seamlessly fuses into the top
/// bezel with concave ears; on non-notched / external displays it floats as an
/// iOS-style Dynamic Island pill below the top edge.
struct IslandScreenGeometry: Sendable, Equatable {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let notchFrame: CGRect?
    let panelFrame: CGRect
    let maxWidth: CGFloat

    init(
        displayID: CGDirectDisplayID = 0,
        screenFrame: CGRect,
        notchFrame: CGRect?,
        maxWidth: CGFloat = 560,
        maxHeight: CGFloat = 340
    ) {
        self.displayID = displayID
        self.screenFrame = screenFrame
        self.notchFrame = notchFrame
        let centerX = notchFrame?.midX ?? screenFrame.midX
        let width = min(maxWidth, screenFrame.width)
        let height = min(maxHeight, screenFrame.height)
        self.panelFrame = CGRect(
            x: centerX - width / 2,
            y: screenFrame.maxY - height,
            width: width,
            height: height
        )
        self.maxWidth = width
    }

    static let fallback = IslandScreenGeometry(
        displayID: 0,
        screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        notchFrame: nil
    )

    @MainActor
    static func geometry(for screen: NSScreen) -> IslandScreenGeometry {
        let frame = screen.frame
        let safeTop = screen.safeAreaInsets.top
        var notch: CGRect?
        if safeTop > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea
        {
            let width = right.minX - left.maxX
            if width > 20 {
                notch = CGRect(
                    x: left.maxX,
                    y: frame.maxY - safeTop,
                    width: width,
                    height: safeTop
                )
            }
        }
        return IslandScreenGeometry(
            displayID: screen.openDiveDisplayID,
            screenFrame: frame,
            notchFrame: notch
        )
    }

    @MainActor
    static func current(preferredDisplayID: CGDirectDisplayID = 0) -> IslandScreenGeometry? {
        let screen = NSScreen.screen(forDisplayID: preferredDisplayID)
            ?? NSScreen.main
            ?? NSScreen.screens.first(where: { $0.frame.origin == .zero })
            ?? NSScreen.screens.first
        guard let screen else { return nil }
        return geometry(for: screen)
    }

    var hasNotch: Bool { notchFrame != nil }
    var islandCenterXGlobal: CGFloat { notchFrame?.midX ?? screenFrame.midX }
    var compactBottomY: CGFloat { hasNotch ? (notchFrame?.height ?? 37) : (10 + 36) }

    func layout(
        for presentation: IslandPresentation,
        hasTranscript: Bool = false,
        hasConfirmation: Bool = false
    ) -> IslandLayout {
        let notchWidth = notchFrame?.width ?? 0
        let notchHeight = notchFrame?.height ?? 0
        let hasNotch = notchFrame != nil
        let size: CGSize
        let topInset: CGFloat

        switch presentation {
        case .idle:
            if hasNotch {
                size = CGSize(width: max(1, notchWidth + 12), height: max(1, notchHeight))
                topInset = 0
            } else {
                // Subtle floating pill indicator on non-notched / external displays.
                size = CGSize(width: 96, height: 8)
                topInset = 6
            }
        case .compact:
            // Plan B: compact listening state stays wings-only on notched displays
            // and a clean single-line pill on external displays — never drops down
            // into the assistant caption area.
            if hasNotch {
                size = CGSize(
                    width: notchWidth + 112,
                    height: notchHeight
                )
                topInset = 0
            } else {
                size = CGSize(width: 224, height: 36)
                topInset = 10
            }
        case .expanded:
            let bodyHeight: CGFloat = hasConfirmation ? 150 : (hasTranscript ? 176 : 134)
            if hasNotch {
                size = CGSize(
                    width: min(panelFrame.width - 20, max(notchWidth + 230, 436)),
                    height: notchHeight + bodyHeight
                )
                topInset = 0
            } else {
                size = CGSize(
                    width: min(panelFrame.width - 20, 428),
                    height: 34 + bodyHeight
                )
                topInset = 10
            }
        }

        let localCenterX = islandCenterXGlobal - panelFrame.minX
        let localX = localCenterX - size.width / 2
        let globalTopY = panelFrame.maxY - topInset
        let visible = CGRect(
            x: panelFrame.minX + localX,
            y: globalTopY - size.height,
            width: size.width,
            height: size.height
        )
        let hover: CGRect
        if presentation == .idle {
            if hasNotch {
                hover = visible.insetBy(dx: -14, dy: -6)
            } else {
                hover = CGRect(
                    x: panelFrame.minX + localCenterX - 110,
                    y: screenFrame.maxY - 30,
                    width: 220,
                    height: 30
                )
            }
        } else {
            hover = visible.insetBy(dx: -8, dy: -6)
        }

        return IslandLayout(
            panelSize: panelFrame.size,
            islandSize: size,
            islandTopInset: topInset,
            islandCenterX: localCenterX,
            notchWidth: notchWidth,
            notchHeight: notchHeight,
            hasNotch: hasNotch,
            visibleGlobalRect: visible,
            hoverGlobalRect: hover,
            interactiveGlobalRect: visible
        )
    }
}

@MainActor
final class IslandPresentationModel: ObservableObject {
    @Published var presentation: IslandPresentation
    @Published var layout: IslandLayout
    @Published var isHovering: Bool = false
    @Published var isTyping: Bool = false
    @Published var isDragging: Bool = false
    @Published var dragTargetName: String? = nil
    @Published var draftText: String = ""

    init(presentation: IslandPresentation, layout: IslandLayout) {
        self.presentation = presentation
        self.layout = layout
    }
}

/// SwiftUI's hosting view normally swallows the first click in a non-key
/// window. The island panel is deliberately non-key, so accept the first mouse
/// down while moving the pointer to the control instead of activating OpenDive.
private final class IslandHostingView: NSHostingView<DynamicIslandView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class IslandContextMenuTarget: NSObject {
    var onSelectMode: ((IslandDisplayMode) -> Void)?
    var onMoveToDisplay: ((CGDirectDisplayID) -> Void)?

    @objc func selectFollowClick(_ sender: NSMenuItem) {
        onSelectMode?(.followClick)
    }

    @objc func selectManualPin(_ sender: NSMenuItem) {
        onSelectMode?(.manualPin)
    }

    @objc func moveToDisplay(_ sender: NSMenuItem) {
        let id = CGDirectDisplayID(sender.tag)
        if id != 0 {
            onMoveToDisplay?(id)
        }
    }
}

/// A resident transparent NSPanel. Its frame stays docked to the top-center of
/// the active display and morphs smoothly inside it. Supports cross-display
/// drag-to-snap (drop anywhere on another monitor to magnetically dock at its
/// top edge and adapt notch/pill automatically) as well as conflict-free
/// active-click screen following.
@MainActor
final class FloatingCapsuleController {
    private let store: OverlayHUDStore
    private let callbacks: OverlayCallbacks
    private let displayModeProvider: @MainActor () -> IslandDisplayMode
    private let preferredDisplayIDProvider: @MainActor () -> UInt32
    private let onDisplayModeChange: (@MainActor (IslandDisplayMode) -> Void)?
    private let onScreenChange: (@MainActor (CGDirectDisplayID) -> Void)?

    private var geometry: IslandScreenGeometry
    private let model: IslandPresentationModel
    private let panel: DynamicIslandPanel
    private let hostingView: IslandHostingView
    private let menuTarget = IslandContextMenuTarget()
    private var cancellables = Set<AnyCancellable>()

    private var isShown = false
    private var activeNow = false
    private var lingerActive = false
    private var needsAttention = false
    private var attentionLingerActive = false
    private var isHoverExpanded = false
    private var transcriptLingerActive = false
    private var lastTranscriptSignature = ""
    private var modeFlashUntil: Date?
    private var lastMode: ExecutionMode?

    // Cross-display drag & conflict prevention state
    private var potentialDrag = false
    private var isDragging = false
    private var pendingIdleWake = false
    private var dragStartMouse = NSPoint.zero
    private var dragAnchorOffset = NSPoint.zero
    private var manualDragGraceUntil: Date = .distantPast

    private var hoverDebounceTask: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var attentionLingerTask: Task<Void, Never>?
    private var modeFlashTask: Task<Void, Never>?
    private var transcriptLingerTask: Task<Void, Never>?

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var globalDragMonitor: Any?
    private var localDragMonitor: Any?
    private var globalUpMonitor: Any?
    private var localUpMonitor: Any?
    private var globalRightClickMonitor: Any?
    private var localRightClickMonitor: Any?

    var currentDisplayID: CGDirectDisplayID {
        geometry.displayID
    }

    init(
        store: OverlayHUDStore,
        callbacks: OverlayCallbacks = OverlayCallbacks(),
        displayModeProvider: @escaping @MainActor () -> IslandDisplayMode = { .followClick },
        preferredDisplayIDProvider: @escaping @MainActor () -> UInt32 = { 0 },
        onDisplayModeChange: (@MainActor (IslandDisplayMode) -> Void)? = nil,
        onScreenChange: (@MainActor (CGDirectDisplayID) -> Void)? = nil
    ) {
        self.displayModeProvider = displayModeProvider
        self.preferredDisplayIDProvider = preferredDisplayIDProvider
        self.onDisplayModeChange = onDisplayModeChange
        self.onScreenChange = onScreenChange

        let preferredID = preferredDisplayIDProvider()
        let geometry = IslandScreenGeometry.current(preferredDisplayID: preferredID) ?? .fallback
        let model = IslandPresentationModel(
            presentation: .idle,
            layout: geometry.layout(for: .idle)
        )
        self.store = store
        self.callbacks = callbacks
        self.geometry = geometry
        self.model = model
        let panel = DynamicIslandPanel(
            contentRect: NSRect(origin: .zero, size: geometry.panelFrame.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.panel = panel
        self.hostingView = IslandHostingView(
            rootView: DynamicIslandView(
                store: store,
                model: model,
                callbacks: callbacks,
                onRequestTextFocus: { [weak panel, weak model] shouldFocus in
                    guard let panel, let model else { return }
                    model.isTyping = shouldFocus
                    panel.allowsKeyFocus = shouldFocus
                    if shouldFocus {
                        panel.ignoresMouseEvents = false
                        panel.makeKeyAndOrderFront(nil)
                    } else {
                        panel.resignKey()
                    }
                }
            )
        )

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = hostingView
        panel.setFrame(geometry.panelFrame, display: false)

        menuTarget.onSelectMode = { [weak self] mode in
            self?.onDisplayModeChange?(mode)
        }
        menuTarget.onMoveToDisplay = { [weak self] displayID in
            guard let self, let target = NSScreen.screen(forDisplayID: displayID) else { return }
            self.manualDragGraceUntil = Date().addingTimeInterval(2.5)
            self.switchToScreen(target, animated: true)
        }

        store.$hud
            .sink { [weak self] hud in
                Task { @MainActor [weak self] in self?.hudDidChange(hud) }
            }
            .store(in: &cancellables)
        store.$confirmation
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncNeedsAttention()
                    self?.refreshPresentation()
                }
            }
            .store(in: &cancellables)
    }

    func show() {
        isShown = true
        installMouseMonitors()
        refreshPresentation()
        panel.orderFrontRegardless()
    }

    func close() {
        isShown = false
        removeMouseMonitors()
        cancelTimers()
        cancellables.removeAll()
        panel.allowsKeyFocus = false
        panel.ignoresMouseEvents = true
        panel.orderOut(nil)
    }

    func ensureOnScreen() {
        guard !isDragging else { return }
        let targetID = geometry.displayID != 0 ? geometry.displayID : preferredDisplayIDProvider()
        if let refreshed = IslandScreenGeometry.current(preferredDisplayID: targetID) {
            let changedDisplay = refreshed.displayID != geometry.displayID
            geometry = refreshed
            panel.setFrame(refreshed.panelFrame, display: false)
            if changedDisplay {
                onScreenChange?(refreshed.displayID)
            }
        }
        refreshPresentation()
    }

    /// Smoothly docks the Dynamic Island to the top-center of `screen`,
    /// automatically adapting between concave notch fusion and floating pill.
    private func switchToScreen(_ screen: NSScreen, animated: Bool) {
        let targetGeometry = IslandScreenGeometry.geometry(for: screen)
        let targetChanged = targetGeometry.displayID != geometry.displayID
        geometry = targetGeometry

        let desired = desiredPresentation()
        let newLayout = targetGeometry.layout(
            for: desired,
            hasTranscript: hasVisibleTranscript(store.hud),
            hasConfirmation: store.confirmation != nil || store.hud.pendingConfirmation != nil
        )

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetGeometry.panelFrame, display: true)
            }
        } else {
            panel.setFrame(targetGeometry.panelFrame, display: true)
        }

        model.presentation = desired
        model.layout = newLayout
        let visibleBottom = newLayout.islandTopInset + newLayout.islandSize.height
        if store.islandVisibleHeight != visibleBottom {
            store.islandVisibleHeight = visibleBottom
        }
        if store.islandCompactBottom != targetGeometry.compactBottomY {
            store.islandCompactBottom = targetGeometry.compactBottomY
        }
        panel.orderFrontRegardless()
        if targetChanged {
            onScreenChange?(targetGeometry.displayID)
        }
        if isShown {
            updateMouseInteractivity()
        }
    }

    // MARK: - State machine

    private static func isActivityActive(_ hud: HUDState) -> Bool {
        if hud.isSpeaking || !hud.partialTranscript.isEmpty { return true }
        if hud.taskMode != nil { return true }
        switch hud.state {
        case .listening, .speculating, .executing, .waitingConfirm:
            return true
        default:
            return false
        }
    }

    private func hasVisibleTranscript(_ hud: HUDState) -> Bool {
        let partial = hud.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let final = hud.finalTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        return !partial.isEmpty || (transcriptLingerActive && !final.isEmpty)
    }

    private func hudDidChange(_ hud: HUDState) {
        if let old = lastMode, old != hud.mode {
            triggerModeFlash()
        }
        lastMode = hud.mode

        let active = Self.isActivityActive(hud)
        if active != activeNow {
            activeNow = active
            if active {
                lingerActive = true
                idleTask?.cancel()
                idleTask = nil
            } else if lingerActive {
                scheduleIdleDelay()
            }
        } else if active {
            lingerActive = true
        }

        updateTranscriptLinger(for: hud)
        syncNeedsAttention()
        refreshPresentation()
    }

    private func updateTranscriptLinger(for hud: HUDState) {
        let partial = hud.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let final = hud.finalTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let signature = partial + "|" + final
        guard signature != lastTranscriptSignature else { return }
        lastTranscriptSignature = signature
        transcriptLingerTask?.cancel()
        transcriptLingerTask = nil
        if partial.isEmpty && final.isEmpty {
            transcriptLingerActive = false
            return
        }
        transcriptLingerActive = true
        transcriptLingerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(3_200))
            guard let self, !Task.isCancelled else { return }
            self.transcriptLingerActive = false
            self.transcriptLingerTask = nil
            self.refreshPresentation()
        }
    }

    private func syncNeedsAttention() {
        let newValue = store.confirmation != nil || store.hud.pendingConfirmation != nil
        guard newValue != needsAttention else { return }
        needsAttention = newValue
        if newValue {
            attentionLingerActive = true
            attentionLingerTask?.cancel()
            attentionLingerTask = nil
        } else if attentionLingerActive {
            attentionLingerTask?.cancel()
            attentionLingerTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(1_200))
                guard let self, !Task.isCancelled else { return }
                self.attentionLingerActive = false
                self.attentionLingerTask = nil
                self.refreshPresentation()
            }
        }
    }

    private func scheduleIdleDelay() {
        guard idleTask == nil else { return }
        idleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1_500))
            guard let self, !Task.isCancelled else { return }
            self.lingerActive = false
            self.idleTask = nil
            self.refreshPresentation()
        }
    }

    private func triggerModeFlash() {
        modeFlashUntil = Date().addingTimeInterval(1.4)
        modeFlashTask?.cancel()
        modeFlashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1_400))
            guard let self, !Task.isCancelled else { return }
            self.modeFlashUntil = nil
            self.modeFlashTask = nil
            self.refreshPresentation()
        }
        refreshPresentation()
    }

    private var modeFlashActive: Bool {
        guard let until = modeFlashUntil else { return false }
        return Date() < until
    }

    private func desiredPresentation() -> IslandPresentation {
        if needsAttention || attentionLingerActive || isHoverExpanded || modeFlashActive || model.isTyping {
            return .expanded
        }
        if activeNow || lingerActive || transcriptLingerActive {
            return .compact
        }
        return .idle
    }

    private func refreshPresentation() {
        if let until = modeFlashUntil, Date() >= until {
            modeFlashUntil = nil
        }
        let desired = desiredPresentation()
        let layout = geometry.layout(
            for: desired,
            hasTranscript: hasVisibleTranscript(store.hud),
            hasConfirmation: store.confirmation != nil || store.hud.pendingConfirmation != nil
        )
        if desired != .expanded && model.isTyping {
            model.isTyping = false
            panel.allowsKeyFocus = false
            panel.resignKey()
        }
        if model.presentation != desired {
            model.presentation = desired
        }
        if model.layout != layout {
            model.layout = layout
        }
        let visibleBottom = layout.islandTopInset + layout.islandSize.height
        if store.islandVisibleHeight != visibleBottom {
            store.islandVisibleHeight = visibleBottom
        }
        if store.islandCompactBottom != geometry.compactBottomY {
            store.islandCompactBottom = geometry.compactBottomY
        }
        if isShown {
            updateMouseInteractivity()
        }
    }

    // MARK: - Pointer, Drag-to-Snap & Active-Click Following

    private func installMouseMonitors() {
        guard globalMouseMonitor == nil else { return }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlePointerMoved() }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            Task { @MainActor [weak self] in self?.handlePointerMoved() }
            return event
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            let isSynthetic = Self.isSyntheticEvent(event)
            Task { @MainActor [weak self] in self?.handleMouseDown(isSynthetic: isSynthetic) }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            let isSynthetic = Self.isSyntheticEvent(event)
            Task { @MainActor [weak self] in self?.handleMouseDown(isSynthetic: isSynthetic) }
            return event
        }
        globalDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleMouseDragged() }
        }
        localDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] event in
            Task { @MainActor [weak self] in self?.handleMouseDragged() }
            return event
        }
        globalUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleMouseUp() }
        }
        localUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            Task { @MainActor [weak self] in self?.handleMouseUp() }
            return event
        }
        globalRightClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleRightClick() }
        }
        localRightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            Task { @MainActor [weak self] in self?.handleRightClick() }
            return event
        }
    }

    private func removeMouseMonitors() {
        let monitors: [Any?] = [
            globalMouseMonitor, localMouseMonitor,
            globalClickMonitor, localClickMonitor,
            globalDragMonitor, localDragMonitor,
            globalUpMonitor, localUpMonitor,
            globalRightClickMonitor, localRightClickMonitor,
        ]
        for monitor in monitors {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        globalMouseMonitor = nil
        localMouseMonitor = nil
        globalClickMonitor = nil
        localClickMonitor = nil
        globalDragMonitor = nil
        localDragMonitor = nil
        globalUpMonitor = nil
        localUpMonitor = nil
        globalRightClickMonitor = nil
        localRightClickMonitor = nil
    }

    private nonisolated static func isSyntheticEvent(_ event: NSEvent) -> Bool {
        guard let cgEvent = event.cgEvent else { return false }
        return cgEvent.getIntegerValueField(.eventSourceUserData) == SyntheticEventMarker.magic
    }

    private var islandHitRect: CGRect {
        model.presentation == .idle
            ? model.layout.hoverGlobalRect
            : model.layout.interactiveGlobalRect
    }

    private func handleMouseDown(isSynthetic: Bool) {
        guard isShown, !isSynthetic else { return }
        let point = NSEvent.mouseLocation

        if islandHitRect.contains(point) {
            potentialDrag = true
            pendingIdleWake = (model.presentation == .idle)
            dragStartMouse = point
            dragAnchorOffset = NSPoint(
                x: point.x - panel.frame.minX,
                y: point.y - panel.frame.minY
            )
            return
        }

        // Clicking outside the expanded island dismisses typing focus cleanly.
        if model.isTyping {
            model.isTyping = false
            panel.allowsKeyFocus = false
            panel.resignKey()
            isHoverExpanded = false
            refreshPresentation()
        }

        // Conflict-free click-to-follow-screen across multiple displays.
        guard displayModeProvider() == .followClick,
              NSScreen.screens.count > 1,
              !isDragging,
              !model.isTyping,
              !needsAttention,
              Date() >= manualDragGraceUntil,
              let clickedScreen = NSScreen.screen(containing: point),
              clickedScreen.openDiveDisplayID != geometry.displayID
        else {
            return
        }
        switchToScreen(clickedScreen, animated: true)
    }

    private func handleMouseDragged() {
        guard isShown, potentialDrag || isDragging else { return }
        let point = NSEvent.mouseLocation

        if !isDragging {
            let distance = hypot(point.x - dragStartMouse.x, point.y - dragStartMouse.y)
            guard distance >= 6 else { return }
            isDragging = true
            pendingIdleWake = false
            model.isDragging = true
            hoverDebounceTask?.cancel()
            hoverDebounceTask = nil
            collapseTask?.cancel()
            collapseTask = nil
            if model.isTyping {
                model.isTyping = false
                panel.allowsKeyFocus = false
                panel.resignKey()
            }
            if panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = false
            }
        }

        panel.setFrameOrigin(NSPoint(
            x: point.x - dragAnchorOffset.x,
            y: point.y - dragAnchorOffset.y
        ))
        model.dragTargetName = NSScreen.screen(containing: point)?.openDiveDisplayName
    }

    private func handleMouseUp() {
        guard isShown else { return }
        if isDragging {
            isDragging = false
            potentialDrag = false
            pendingIdleWake = false
            model.isDragging = false
            model.dragTargetName = nil
            // Brief grace window prevents immediate auto-follow bounce-back
            // right after a manual drag.
            manualDragGraceUntil = Date().addingTimeInterval(2.5)

            let dropPoint = NSEvent.mouseLocation
            let targetScreen = NSScreen.screen(containing: dropPoint)
                ?? NSScreen.screen(forDisplayID: geometry.displayID)
                ?? NSScreen.main
                ?? NSScreen.screens.first
            if let targetScreen {
                switchToScreen(targetScreen, animated: true)
            }
            return
        }

        if potentialDrag {
            potentialDrag = false
            if pendingIdleWake {
                pendingIdleWake = false
                callbacks.onWake?()
            }
        }
    }

    private func handleRightClick() {
        guard isShown, !isDragging else { return }
        let point = NSEvent.mouseLocation
        guard islandHitRect.contains(point) else { return }

        let menu = NSMenu(title: "灵动岛位置")
        let currentMode = displayModeProvider()

        let followItem = NSMenuItem(
            title: IslandDisplayMode.followClick.displayName,
            action: #selector(IslandContextMenuTarget.selectFollowClick(_:)),
            keyEquivalent: ""
        )
        followItem.target = menuTarget
        followItem.state = currentMode == .followClick ? .on : .off
        menu.addItem(followItem)

        let pinItem = NSMenuItem(
            title: IslandDisplayMode.manualPin.displayName,
            action: #selector(IslandContextMenuTarget.selectManualPin(_:)),
            keyEquivalent: ""
        )
        pinItem.target = menuTarget
        pinItem.state = currentMode == .manualPin ? .on : .off
        menu.addItem(pinItem)

        let screens = NSScreen.screens
        if screens.count > 1 {
            menu.addItem(.separator())
            for screen in screens {
                let displayID = screen.openDiveDisplayID
                let isCurrent = displayID == geometry.displayID
                let item = NSMenuItem(
                    title: isCurrent ? "当前：\(screen.openDiveDisplayName)" : "移动到：\(screen.openDiveDisplayName)",
                    action: #selector(IslandContextMenuTarget.moveToDisplay(_:)),
                    keyEquivalent: ""
                )
                item.target = menuTarget
                item.tag = Int(displayID)
                item.state = isCurrent ? .on : .off
                item.isEnabled = !isCurrent
                menu.addItem(item)
            }
        }

        let localPoint = NSPoint(
            x: point.x - panel.frame.minX,
            y: point.y - panel.frame.minY
        )
        menu.popUp(positioning: nil, at: localPoint, in: hostingView)
    }

    private func cancelTimers() {
        hoverDebounceTask?.cancel()
        collapseTask?.cancel()
        idleTask?.cancel()
        attentionLingerTask?.cancel()
        modeFlashTask?.cancel()
        transcriptLingerTask?.cancel()
        hoverDebounceTask = nil
        collapseTask = nil
        idleTask = nil
        attentionLingerTask = nil
        modeFlashTask = nil
        transcriptLingerTask = nil
    }

    private func handlePointerMoved() {
        guard isShown, !isDragging else { return }
        let point = NSEvent.mouseLocation
        let hoveringNow = model.layout.hoverGlobalRect.contains(point)
        if model.isHovering != hoveringNow {
            model.isHovering = hoveringNow
        }

        if model.presentation == .expanded {
            if model.layout.interactiveGlobalRect.contains(point) || model.isTyping {
                collapseTask?.cancel()
                collapseTask = nil
                if !isHoverExpanded && !model.isTyping {
                    isHoverExpanded = true
                    refreshPresentation()
                }
            } else {
                scheduleCollapse()
            }
        } else if hoveringNow {
            collapseTask?.cancel()
            collapseTask = nil
            if !isHoverExpanded, hoverDebounceTask == nil {
                hoverDebounceTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(220))
                    guard let self, !Task.isCancelled else { return }
                    self.hoverDebounceTask = nil
                    guard !self.isDragging,
                          self.model.presentation != .expanded,
                          self.model.layout.hoverGlobalRect.contains(NSEvent.mouseLocation)
                    else { return }
                    self.isHoverExpanded = true
                    self.collapseTask?.cancel()
                    self.collapseTask = nil
                    self.refreshPresentation()
                }
            }
        } else {
            hoverDebounceTask?.cancel()
            hoverDebounceTask = nil
            collapseTask?.cancel()
            collapseTask = nil
        }
        updateMouseInteractivity()
    }

    private func scheduleCollapse() {
        guard collapseTask == nil else { return }
        collapseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, !Task.isCancelled else { return }
            self.collapseTask = nil
            if self.model.isTyping || self.isDragging { return }
            if self.model.presentation == .expanded,
               self.model.layout.interactiveGlobalRect.contains(NSEvent.mouseLocation)
            {
                return
            }
            self.isHoverExpanded = false
            self.refreshPresentation()
        }
    }

    private func updateMouseInteractivity() {
        guard isShown else { return }
        if model.isTyping || isDragging {
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            return
        }
        let interactive = model.presentation == .idle
            ? CGRect.null
            : model.layout.interactiveGlobalRect
        let inside = interactive.contains(NSEvent.mouseLocation)
        let shouldIgnore = !inside
        if panel.ignoresMouseEvents != shouldIgnore {
            panel.ignoresMouseEvents = shouldIgnore
        }
    }
}

private final class DynamicIslandPanel: NSPanel {
    var allowsKeyFocus: Bool = false
    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }
}

/// True concave-eared notch silhouette inspired by boring.notch & NotchKit.
/// Top corners flare *outward* into the screen bezel with G1-continuous
/// concave curves, while bottom corners round smoothly inward.
private struct NotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let topR = min(topCornerRadius, min(w / 4, h / 2))
        let botR = min(bottomCornerRadius, min((w - topR * 2) / 2, max(0, h - topR)))

        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addQuadCurve(
            to: CGPoint(x: topR, y: topR),
            control: CGPoint(x: topR, y: 0)
        )
        path.addLine(to: CGPoint(x: topR, y: h - botR))
        path.addQuadCurve(
            to: CGPoint(x: topR + botR, y: h),
            control: CGPoint(x: topR, y: h)
        )
        path.addLine(to: CGPoint(x: w - topR - botR, y: h))
        path.addQuadCurve(
            to: CGPoint(x: w - topR, y: h - botR),
            control: CGPoint(x: w - topR, y: h)
        )
        path.addLine(to: CGPoint(x: w - topR, y: topR))
        path.addQuadCurve(
            to: CGPoint(x: w, y: 0),
            control: CGPoint(x: w - topR, y: 0)
        )
        path.closeSubpath()
        return path
    }
}

private struct DynamicIslandView: View {
    @ObservedObject var store: OverlayHUDStore
    @ObservedObject var model: IslandPresentationModel
    let callbacks: OverlayCallbacks
    let onRequestTextFocus: (Bool) -> Void

    @FocusState private var textFieldFocused: Bool

    private var hud: HUDState { store.hud }
    private let morphSpring = Animation.spring(response: 0.34, dampingFraction: 0.82)

    private var effectiveHasNotch: Bool {
        model.layout.hasNotch && !model.isDragging
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            islandBody
                .frame(width: displaySize.width, height: displaySize.height)
                .position(
                    x: model.layout.islandCenterX,
                    y: model.layout.islandTopInset + displaySize.height / 2
                )
        }
        .frame(width: model.layout.panelSize.width, height: model.layout.panelSize.height)
        .animation(morphSpring, value: model.presentation)
        .animation(morphSpring, value: model.layout.islandSize)
        .animation(morphSpring, value: model.layout.islandTopInset)
        .animation(morphSpring, value: model.isDragging)
        .onChange(of: textFieldFocused) { _, focused in
            if !focused && model.isTyping {
                onRequestTextFocus(false)
            }
        }
    }

    private var displaySize: CGSize {
        if model.isDragging {
            return CGSize(width: 240, height: 42)
        }
        return model.layout.islandSize
    }

    private var earInset: CGFloat {
        effectiveHasNotch ? topCornerRadius : 0
    }

    @ViewBuilder
    private var islandBody: some View {
        ZStack(alignment: .top) {
            backgroundSurface
            if model.isDragging {
                draggingPillContent
            } else {
                contentLayer
                    .padding(.horizontal, earInset)
            }
            rimHighlight
        }
        .clipShape(islandClipShape)
        .scaleEffect(model.isDragging ? 0.97 : 1.0)
        .shadow(
            color: model.isDragging
                ? Color.black.opacity(0.45)
                : (effectiveHasNotch
                    ? Color.black.opacity(model.presentation == .expanded ? 0.42 : 0.22)
                    : Color.black.opacity(model.presentation == .idle ? 0.16 : 0.36)),
            radius: model.isDragging ? 22 : (model.presentation == .expanded ? 24 : 12),
            y: model.isDragging ? 10 : (model.presentation == .expanded ? 10 : 4)
        )
    }

    private var draggingPillContent: some View {
        HStack(spacing: 8) {
            Image(systemName: "display")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(red: 0.34, green: 0.78, blue: 1.0))
            Text(model.dragTargetName.map { "松手停靠 · \($0)" } ?? "松手停靠到屏幕顶部")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var islandClipShape: AnyShape {
        if effectiveHasNotch {
            return AnyShape(
                NotchShape(
                    topCornerRadius: topCornerRadius,
                    bottomCornerRadius: bottomCornerRadius
                )
            )
        }
        return AnyShape(
            RoundedRectangle(
                cornerRadius: model.isDragging ? 21 : pillCornerRadius,
                style: .continuous
            )
        )
    }

    @ViewBuilder
    private var backgroundSurface: some View {
        if effectiveHasNotch {
            Color.black
        } else {
            ZStack {
                Color(white: 0.05).opacity(model.presentation == .idle && !model.isDragging ? 0.72 : 0.96)
                LinearGradient(
                    colors: [Color.white.opacity(0.06), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }

    @ViewBuilder
    private var rimHighlight: some View {
        let showGlow = isActivelyGlowing || model.isDragging
        if model.presentation != .idle || model.isDragging {
            if effectiveHasNotch {
                NotchShape(
                    topCornerRadius: topCornerRadius,
                    bottomCornerRadius: bottomCornerRadius
                )
                .stroke(
                    showGlow ? activeGlowGradient : subtleBorderGradient,
                    lineWidth: showGlow ? 1.1 : 0.6
                )
                .opacity(showGlow ? 0.85 : 0.5)
            } else {
                RoundedRectangle(cornerRadius: model.isDragging ? 21 : pillCornerRadius, style: .continuous)
                    .strokeBorder(
                        showGlow ? activeGlowGradient : subtleBorderGradient,
                        lineWidth: showGlow ? 1.15 : 0.65
                    )
                    .opacity(showGlow ? 0.9 : 0.55)
            }
        } else if !effectiveHasNotch {
            RoundedRectangle(cornerRadius: pillCornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
        }
    }

    private var isActivelyGlowing: Bool {
        hud.isSpeaking
            || hud.state == .speculating
            || hud.state == .executing
            || hud.state == .waitingConfirm
            || store.audioLevel > 0.04
    }

    private var activeGlowGradient: AnyShapeStyle {
        let colors: [Color]
        switch hud.state {
        case .waitingConfirm:
            colors = [
                Color(red: 1.0, green: 0.42, blue: 0.36),
                Color(red: 1.0, green: 0.68, blue: 0.28),
                Color(red: 1.0, green: 0.42, blue: 0.36),
            ]
        case .speculating, .executing:
            colors = [
                Color(red: 0.34, green: 0.72, blue: 1.0),
                Color(red: 0.64, green: 0.48, blue: 1.0),
                Color(red: 0.26, green: 0.86, blue: 0.82),
                Color(red: 0.34, green: 0.72, blue: 1.0),
            ]
        default:
            colors = [
                Color(red: 0.32, green: 0.76, blue: 1.0),
                Color(red: 0.48, green: 0.88, blue: 0.96),
                Color(red: 0.32, green: 0.76, blue: 1.0),
            ]
        }
        return AnyShapeStyle(
            LinearGradient(
                colors: colors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    private var subtleBorderGradient: AnyShapeStyle {
        AnyShapeStyle(
            LinearGradient(
                colors: [Color.white.opacity(0.22), Color.white.opacity(0.06)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    @ViewBuilder
    private var contentLayer: some View {
        switch model.presentation {
        case .idle:
            EmptyView()
        case .compact:
            compactContent
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        case .expanded:
            expandedContent
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
        }
    }

    private var topCornerRadius: CGFloat {
        switch model.presentation {
        case .idle: return 6
        case .compact: return 11
        case .expanded: return 16
        }
    }

    private var bottomCornerRadius: CGFloat {
        switch model.presentation {
        case .idle: return min(10, model.layout.islandSize.height / 2)
        case .compact: return 16
        case .expanded: return 24
        }
    }

    private var pillCornerRadius: CGFloat {
        switch model.presentation {
        case .idle: return 4
        case .compact: return min(model.layout.islandSize.height / 2, 22)
        case .expanded: return 26
        }
    }

    private var statusColor: Color {
        if hud.state == .waitingConfirm {
            return Color(red: 1.0, green: 0.44, blue: 0.38)
        }
        if hud.isSpeaking {
            return Color(red: 1.0, green: 0.80, blue: 0.46)
        }
        switch hud.state {
        case .executing, .speculating:
            return Color(red: 0.62, green: 0.56, blue: 1.0)
        case .listening:
            return Color(red: 0.34, green: 0.78, blue: 1.0)
        case .waitingConfirm:
            return Color(red: 1.0, green: 0.44, blue: 0.38)
        case .paused, .idle:
            return Color.white.opacity(0.45)
        }
    }

    private var speechTranscript: String {
        let partial = hud.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partial.isEmpty { return partial }
        return hud.finalTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isTaskActive: Bool {
        hud.taskMode != nil || hud.state == .executing || hud.state == .speculating
    }

    // MARK: - Compact header & wings

    private var leftWing: some View {
        IslandWaveform(
            color: statusColor,
            level: store.audioLevel,
            animated: hud.state == .listening || hud.state == .speculating || hud.state == .executing || hud.isSpeaking
        )
    }

    @ViewBuilder
    private var rightWing: some View {
        if isTaskActive {
            Button {
                callbacks.onStop?()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(
                        Circle()
                            .fill(Color(red: 0.92, green: 0.28, blue: 0.26).opacity(0.9))
                    )
            }
            .buttonStyle(.plain)
            .help("停止当前任务（双击 Esc）")
        } else {
            HStack(spacing: 4) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
                    .shadow(color: statusColor.opacity(0.7), radius: 3)
            }
        }
    }

    private var compactContent: some View {
        VStack(spacing: 0) {
            if effectiveHasNotch {
                let innerWidth = max(0, model.layout.islandSize.width - earInset * 2)
                let wing = max(0, (innerWidth - model.layout.notchWidth) / 2)
                HStack(spacing: 0) {
                    leftWing.frame(width: wing)
                    Color.clear.frame(width: model.layout.notchWidth)
                    rightWing.frame(width: wing)
                }
                .frame(width: innerWidth, height: model.layout.notchHeight)
            } else {
                HStack(spacing: 10) {
                    leftWing
                    Text(compactPillTitle)
                        .font(.system(size: 12.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.90))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    rightWing
                }
                .padding(.horizontal, 15)
                .frame(height: 36)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var compactPillTitle: String {
        if hud.state == .waitingConfirm { return "需要确认" }
        if hud.state == .executing { return "正在执行" }
        if hud.state == .speculating { return "思考中…" }
        if hud.isSpeaking { return "播报中" }
        return "正在听你说话"
    }

    // MARK: - Expanded interactive panel

    private var expandedContent: some View {
        VStack(spacing: 0) {
            if effectiveHasNotch {
                let innerWidth = max(0, model.layout.islandSize.width - earInset * 2)
                let wing = max(0, (innerWidth - model.layout.notchWidth) / 2)
                HStack(spacing: 0) {
                    leftWing.frame(width: wing)
                    Color.clear.frame(width: model.layout.notchWidth)
                    rightWing.frame(width: wing)
                }
                .frame(width: innerWidth, height: model.layout.notchHeight)
            } else {
                HStack(spacing: 8) {
                    leftWing
                    Text("OpenDive")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.94))
                    Spacer(minLength: 0)
                    rightWing
                }
                .padding(.horizontal, 16)
                .frame(height: 34)
            }

            expandedDetails
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var expandedDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let confirmation = store.confirmation ?? hud.pendingConfirmation {
                confirmationCard(confirmation)
            } else {
                statusRow
                if !speechTranscript.isEmpty {
                    transcriptPill
                }
                inlineCommandInput
                bottomControlBar
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusRow: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(hud.state.title)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            if !hud.statusMessage.isEmpty && hud.statusMessage != hud.state.title {
                Text("·")
                    .foregroundStyle(.white.opacity(0.35))
                Text(hud.statusMessage)
                    .font(.system(size: 12.5, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let goal = hud.taskGoal, !goal.isEmpty {
                Text("第 \(hud.taskStep) 步")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.60))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
            }
            Button {
                callbacks.onToggleAnnotation?()
            } label: {
                Image(systemName: store.isAnnotating ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.isAnnotating ? Color(red: 1.0, green: 0.36, blue: 0.30) : Color.white.opacity(0.72))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.white.opacity(store.isAnnotating ? 0.16 : 0.08)))
            }
            .buttonStyle(.plain)
            .help(store.isAnnotating ? "退出屏幕批注模式（⌥D / Esc）" : "屏幕手绘批注（⌥D，画圈后直接说话）")

            Button {
                callbacks.onToggleVoiceReply?()
            } label: {
                Image(systemName: store.voiceReplyEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(store.voiceReplyEnabled ? Color(red: 0.34, green: 0.78, blue: 1.0) : Color.white.opacity(0.42))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.white.opacity(store.voiceReplyEnabled ? 0.12 : 0.06)))
            }
            .buttonStyle(.plain)
            .help(store.voiceReplyEnabled ? "AI 语音回复已开启（点击静音）" : "AI 语音回复已静音（点击开启）")
        }
    }

    private var transcriptPill: some View {
        HStack(spacing: 7) {
            Image(systemName: "waveform")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(statusColor.opacity(0.88))
            Text(speechTranscript)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.94))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.09))
        )
    }

    private var inlineCommandInput: some View {
        HStack(spacing: 9) {
            Image(systemName: "keyboard")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))

            TextField("输入指令或追问，回车执行…", text: $model.draftText)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5, design: .rounded))
                .foregroundStyle(.white)
                .focused($textFieldFocused)
                .onSubmit {
                    submitDraft()
                }
                .onTapGesture {
                    onRequestTextFocus(true)
                    textFieldFocused = true
                }

            if !model.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    submitDraft()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color(red: 0.34, green: 0.78, blue: 1.0))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8.5)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(model.isTyping ? 0.15 : 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    model.isTyping ? statusColor.opacity(0.70) : Color.white.opacity(0.10),
                    lineWidth: 0.85
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onRequestTextFocus(true)
            textFieldFocused = true
        }
    }

    private var bottomControlBar: some View {
        HStack(spacing: 7) {
            ForEach(ExecutionMode.allCases) { mode in
                let selected = hud.mode == mode
                Button {
                    callbacks.onModeChange?(mode)
                } label: {
                    Text(mode.compactTitle)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5.5)
                        .foregroundStyle(selected ? Color.black : Color.white.opacity(0.82))
                        .background(
                            Capsule(style: .continuous)
                                .fill(selected ? Color.white : Color.white.opacity(0.11))
                        )
                }
                .buttonStyle(.plain)
                .help(mode.summary)
            }

            Spacer(minLength: 0)

            if isTaskActive {
                Button {
                    callbacks.onStop?()
                } label: {
                    Label("停止", systemImage: "stop.fill")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color(red: 0.90, green: 0.26, blue: 0.24))
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func confirmationCard(_ confirmation: ConfirmationRequest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.56, blue: 0.30))
                Text(confirmation.source == .safetyGuard ? "安全规则拦截 · 等待确认" : "需要你的确认")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
            }

            Text(confirmation.message)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text("说出“确认”或“取消”")
                    .font(.system(size: 11.5, design: .rounded))
                    .foregroundStyle(.white.opacity(0.52))
                Spacer(minLength: 0)
                Button {
                    callbacks.onCancel?()
                } label: {
                    Text("取消")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Capsule(style: .continuous).fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(.plain)

                Button {
                    callbacks.onConfirm?()
                } label: {
                    Text("确认执行")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color(red: 0.92, green: 0.28, blue: 0.26))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
    }

    private func submitDraft() {
        let text = model.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        model.draftText = ""
        textFieldFocused = false
        onRequestTextFocus(false)
        guard !text.isEmpty else { return }
        callbacks.onSubmitText?(text)
    }
}

/// 4-bar Apple-style audio waveform. Suspends its TimelineView completely when
/// idle so it burns 0% CPU while nothing is happening.
private struct IslandWaveform: View {
    let color: Color
    let level: Float
    let animated: Bool

    private var shouldAnimate: Bool {
        animated || level > 0.015
    }

    var body: some View {
        if shouldAnimate {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                bars(at: timeline.date.timeIntervalSinceReferenceDate)
            }
        } else {
            bars(at: 0)
        }
    }

    private func bars(at time: TimeInterval) -> some View {
        let normalized = CGFloat(min(1, max(0, level)))
        let weights: [CGFloat] = [0.65, 1.0, 0.85, 0.55]
        return HStack(spacing: 2.5) {
            ForEach(0..<4, id: \.self) { index in
                let wave = shouldAnimate
                    ? CGFloat(0.45 + 0.55 * abs(sin(time * 7.4 + Double(index) * 1.15)))
                    : 0.35
                let energy = max(normalized, animated ? 0.24 : 0.12)
                let height = 3.5 + energy * wave * weights[index] * 11.5
                Capsule(style: .continuous)
                    .fill(color)
                    .frame(width: 2.4, height: height)
            }
        }
        .frame(width: 18, height: 15)
    }
}
