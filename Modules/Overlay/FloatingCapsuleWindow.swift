import AppKit
import Combine
import SwiftUI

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
/// layouts. The outer panel is anchored to the top edge of the main screen.
struct IslandScreenGeometry: Sendable, Equatable {
    let screenFrame: CGRect
    let notchFrame: CGRect?
    let panelFrame: CGRect
    let maxWidth: CGFloat

    init(
        screenFrame: CGRect,
        notchFrame: CGRect?,
        maxWidth: CGFloat = 520,
        maxHeight: CGFloat = 300
    ) {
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
        screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        notchFrame: nil
    )

    @MainActor
    static func current() -> IslandScreenGeometry? {
        let screen = NSScreen.main
            ?? NSScreen.screens.first(where: { $0.frame.origin == .zero })
            ?? NSScreen.screens.first
        guard let screen else { return nil }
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
        return IslandScreenGeometry(screenFrame: frame, notchFrame: notch)
    }

    var hasNotch: Bool { notchFrame != nil }
    var islandCenterXGlobal: CGFloat { notchFrame?.midX ?? screenFrame.midX }

    func layout(for presentation: IslandPresentation) -> IslandLayout {
        let notchWidth = notchFrame?.width ?? 0
        let notchHeight = notchFrame?.height ?? 0
        let hasNotch = notchFrame != nil
        let size: CGSize
        let topInset: CGFloat
        switch presentation {
        case .idle:
            if hasNotch {
                size = CGSize(width: max(1, notchWidth), height: max(1, notchHeight))
                topInset = 0
            } else {
                size = CGSize(width: 120, height: 6)
                topInset = 0
            }
        case .compact:
            if hasNotch {
                size = CGSize(width: notchWidth + 96, height: notchHeight + 36)
                topInset = 0
            } else {
                size = CGSize(width: 260, height: 62)
                topInset = 8
            }
        case .expanded:
            if hasNotch {
                size = CGSize(
                    width: min(panelFrame.width - 16, notchWidth + 176),
                    height: notchHeight + 142
                )
                topInset = 0
            } else {
                size = CGSize(width: min(panelFrame.width - 16, 380), height: 156)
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
                hover = visible.insetBy(dx: -10, dy: -4)
            } else {
                hover = CGRect(
                    x: panelFrame.minX + localCenterX - 100,
                    y: screenFrame.maxY - 28,
                    width: 200,
                    height: 28
                )
            }
        } else {
            hover = visible.insetBy(dx: -4, dy: -4)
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

/// A resident transparent NSPanel. Its frame never changes while presenting;
/// the island and caption shapes animate inside it. It cannot become key or
/// main, and only the currently visible island rectangle ever accepts pointer
/// events (the rest of the panel remains click-through).
@MainActor
final class FloatingCapsuleController {
    private let store: OverlayHUDStore
    private let callbacks: OverlayCallbacks
    private var geometry: IslandScreenGeometry
    private let model: IslandPresentationModel
    private let panel: DynamicIslandPanel
    private let hostingView: IslandHostingView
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

    init(
        store: OverlayHUDStore,
        callbacks: OverlayCallbacks = OverlayCallbacks()
    ) {
        let geometry = IslandScreenGeometry.current() ?? .fallback
        let model = IslandPresentationModel(
            presentation: .idle,
            layout: geometry.layout(for: .idle)
        )
        self.store = store
        self.callbacks = callbacks
        self.geometry = geometry
        self.model = model
        self.hostingView = IslandHostingView(
            rootView: DynamicIslandView(store: store, model: model, callbacks: callbacks)
        )
        let panel = DynamicIslandPanel(
            contentRect: NSRect(origin: .zero, size: geometry.panelFrame.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.panel = panel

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
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = hostingView
        panel.setFrame(geometry.panelFrame, display: false)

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

    /// Only used when the overlay manager itself is being torn down.
    func close() {
        isShown = false
        removeMouseMonitors()
        cancelTimers()
        cancellables.removeAll()
        panel.ignoresMouseEvents = true
        panel.orderOut(nil)
    }

    func ensureOnScreen() {
        if let refreshed = IslandScreenGeometry.current() {
            geometry = refreshed
            panel.setFrame(refreshed.panelFrame, display: false)
        }
        refreshPresentation()
    }

    // MARK: - State machine

    private static func isActivityActive(_ hud: HUDState) -> Bool {
        if hud.isSpeaking || !hud.partialTranscript.isEmpty { return true }
        if hud.taskMode != nil { return true }
        switch hud.state {
        case .speculating, .executing, .waitingConfirm:
            return true
        default:
            return false
        }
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
            try? await Task.sleep(for: .milliseconds(3_000))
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
                try? await Task.sleep(for: .milliseconds(1_500))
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
        modeFlashUntil = Date().addingTimeInterval(1.5)
        modeFlashTask?.cancel()
        modeFlashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1_500))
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
        if needsAttention || attentionLingerActive || isHoverExpanded || modeFlashActive {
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
        let layout = geometry.layout(for: desired)
        if model.presentation != desired {
            model.presentation = desired
        }
        if model.layout != layout {
            model.layout = layout
        }
        if store.islandVisibleHeight != layout.islandSize.height {
            store.islandVisibleHeight = layout.islandSize.height
        }
        if isShown {
            updateMouseInteractivity()
        }
    }

    // MARK: - Hover / pointer

    private func installMouseMonitors() {
        guard globalMouseMonitor == nil else { return }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlePointerMoved() }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            Task { @MainActor [weak self] in self?.handlePointerMoved() }
            return event
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleNotchClick() }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            Task { @MainActor [weak self] in self?.handleNotchClick() }
            return event
        }
    }

    private func removeMouseMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
    }

    /// Idle means "sleeping hidden inside the notch". A click on that area is
    /// the physical wake gesture for the live voice front-end; the click still
    /// passes through to anything underneath.
    private func handleNotchClick() {
        guard isShown, model.presentation == .idle else { return }
        let point = NSEvent.mouseLocation
        if model.layout.hoverGlobalRect.contains(point) {
            callbacks.onWake?()
        }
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
        guard isShown else { return }
        let point = NSEvent.mouseLocation
        if model.presentation == .expanded {
            if model.layout.interactiveGlobalRect.contains(point) {
                collapseTask?.cancel()
                collapseTask = nil
                if !isHoverExpanded {
                    isHoverExpanded = true
                    refreshPresentation()
                }
            } else {
                scheduleCollapse()
            }
        } else if model.layout.hoverGlobalRect.contains(point) {
            collapseTask?.cancel()
            collapseTask = nil
            if !isHoverExpanded, hoverDebounceTask == nil {
                hoverDebounceTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(180))
                    guard let self, !Task.isCancelled else { return }
                    self.hoverDebounceTask = nil
                    guard self.model.presentation != .expanded,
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
            try? await Task.sleep(for: .milliseconds(1_500))
            guard let self, !Task.isCancelled else { return }
            self.collapseTask = nil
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
        // Idle is visually hidden inside the notch and stays fully click-through;
        // hover expansion is detected by the global pointer monitor instead.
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
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Concave-eared notch silhouette: the top edge has inward-curving ears and the
/// bottom edge has soft convex corners, closely following boring.notch and
/// DynamicNotchKit's two-radius notch path.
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
        let topR = min(topCornerRadius, min(w, h) / 2)
        let botR = min(bottomCornerRadius, min(w, h) / 2)
        let earDepth = topR * 0.35

        var path = Path()
        path.move(to: CGPoint(x: topR, y: 0))
        path.addLine(to: CGPoint(x: w - topR, y: 0))

        path.addCurve(
            to: CGPoint(x: w, y: topR),
            control1: CGPoint(x: w - earDepth, y: 0),
            control2: CGPoint(x: w, y: earDepth)
        )
        path.addLine(to: CGPoint(x: w, y: h - botR))

        path.addCurve(
            to: CGPoint(x: w - botR, y: h),
            control1: CGPoint(x: w, y: h - botR * 0.45),
            control2: CGPoint(x: w - botR * 0.45, y: h)
        )
        path.addLine(to: CGPoint(x: botR, y: h))

        path.addCurve(
            to: CGPoint(x: 0, y: h - botR),
            control1: CGPoint(x: botR * 0.45, y: h),
            control2: CGPoint(x: 0, y: h - botR * 0.45)
        )
        path.addLine(to: CGPoint(x: 0, y: topR))

        path.addCurve(
            to: CGPoint(x: topR, y: 0),
            control1: CGPoint(x: 0, y: earDepth),
            control2: CGPoint(x: earDepth, y: 0)
        )
        path.closeSubpath()
        return path
    }
}

private struct DynamicIslandView: View {
    @ObservedObject var store: OverlayHUDStore
    @ObservedObject var model: IslandPresentationModel
    let callbacks: OverlayCallbacks

    private var hud: HUDState { store.hud }
    private let spring = Animation.spring(response: 0.32, dampingFraction: 0.84)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            islandBody
                .frame(width: model.layout.islandSize.width, height: model.layout.islandSize.height)
                .position(
                    x: model.layout.islandCenterX,
                    y: model.layout.islandTopInset + model.layout.islandSize.height / 2
                )
        }
        .frame(width: model.layout.panelSize.width, height: model.layout.panelSize.height)
        .animation(spring, value: model.presentation)
        .animation(spring, value: model.layout.islandSize)
        .animation(spring, value: model.layout.islandTopInset)
    }

    @ViewBuilder
    private var islandBody: some View {
        ZStack(alignment: .top) {
            backgroundShape
            switch model.presentation {
            case .idle:
                EmptyView()
            case .compact:
                compactContent
            case .expanded:
                expandedContent
            }
            if model.presentation == .expanded {
                if model.layout.hasNotch {
                    NotchShape(
                        topCornerRadius: topCornerRadius,
                        bottomCornerRadius: bottomCornerRadius
                    )
                    .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
                } else {
                    RoundedRectangle(cornerRadius: fallbackCornerRadius, style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
                }
            }
        }
    }

    @ViewBuilder
    private var backgroundShape: some View {
        if model.layout.hasNotch {
            NotchShape(
                topCornerRadius: topCornerRadius,
                bottomCornerRadius: bottomCornerRadius
            )
            .fill(Color.black)
        } else {
            RoundedRectangle(
                cornerRadius: fallbackCornerRadius,
                style: .continuous
            )
            .fill(Color.black)
        }
    }

    private var topCornerRadius: CGFloat {
        switch model.presentation {
        case .idle: return 0
        case .compact: return 10
        case .expanded: return 18
        }
    }

    private var bottomCornerRadius: CGFloat {
        switch model.presentation {
        case .idle: return min(12, model.layout.islandSize.height / 2)
        case .compact: return 18
        case .expanded: return 26
        }
    }

    private var fallbackCornerRadius: CGFloat {
        switch model.presentation {
        case .idle, .compact: return model.layout.islandSize.height / 2
        case .expanded: return 26
        }
    }

    private var statusColor: Color {
        if hud.state == .waitingConfirm {
            return Color(red: 1.0, green: 0.45, blue: 0.40)
        }
        if hud.isSpeaking {
            return Color(red: 1.0, green: 0.82, blue: 0.58)
        }
        if hud.statusMessage.contains("唤醒") {
            return Color(red: 0.72, green: 0.68, blue: 1.0)
        }
        switch hud.state {
        case .executing, .speculating:
            return Color(red: 0.62, green: 0.55, blue: 0.95)
        case .listening:
            return Color(red: 0.36, green: 0.78, blue: 0.95)
        case .waitingConfirm:
            return Color(red: 1.0, green: 0.45, blue: 0.40)
        case .paused:
            return Color.white.opacity(0.42)
        case .idle:
            return Color.white.opacity(0.42)
        }
    }

    private var statusSymbol: String {
        switch hud.state {
        case .executing: return "bolt.fill"
        case .speculating: return "sparkles"
        case .listening: return "waveform"
        case .waitingConfirm: return "exclamationmark.triangle.fill"
        case .paused: return "pause.fill"
        case .idle: return "moon.fill"
        }
    }

    private var leftAccessory: some View {
        HStack(spacing: 4) {
            IslandWaveform(color: statusColor, level: store.audioLevel)
            Image(systemName: statusSymbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(statusColor)
        }
    }

    private var rightAccessory: some View {
        stopButton
    }

    private var speechTranscript: String {
        let partial = hud.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partial.isEmpty { return partial }
        return hud.finalTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var transcriptRow: some View {
        let text = speechTranscript.isEmpty ? hud.statusMessage : speechTranscript
        return HStack(spacing: 5) {
            Image(systemName: "quote.opening")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
            Text(text)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
    }

    private var compactContent: some View {
        VStack(spacing: 0) {
            if model.layout.hasNotch {
                let wing = max(0, (model.layout.islandSize.width - model.layout.notchWidth) / 2)
                HStack(spacing: 0) {
                    leftAccessory.frame(width: wing)
                    Color.clear.frame(width: model.layout.notchWidth)
                    rightAccessory.frame(width: wing)
                }
                .frame(width: model.layout.islandSize.width, height: model.layout.notchHeight)
            } else {
                HStack(spacing: 8) {
                    leftAccessory
                    Spacer(minLength: 0)
                    rightAccessory
                }
                .padding(.horizontal, 14)
                .frame(width: model.layout.islandSize.width, height: 32)
            }
            transcriptRow
                .frame(maxWidth: .infinity, alignment: .center)
                .frame(height: model.layout.hasNotch ? 36 : 30)
        }
        .frame(width: model.layout.islandSize.width, height: model.layout.islandSize.height, alignment: .top)
    }

    private var expandedContent: some View {
        VStack(spacing: 0) {
            if model.layout.hasNotch {
                let wing = max(0, (model.layout.islandSize.width - model.layout.notchWidth) / 2)
                HStack(spacing: 0) {
                    leftAccessory.frame(width: wing)
                    Color.clear.frame(width: model.layout.notchWidth)
                    rightAccessory.frame(width: wing)
                }
                .frame(width: model.layout.islandSize.width, height: model.layout.notchHeight)
            } else {
                HStack(spacing: 8) {
                    leftAccessory
                    Text("OpenDive")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.9))
                    Spacer(minLength: 0)
                    rightAccessory
                }
                .padding(.horizontal, 16)
                .frame(width: model.layout.islandSize.width, height: 32)
            }

            expandedDetails
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .frame(width: model.layout.islandSize.width)
        }
        .frame(width: model.layout.islandSize.width, height: model.layout.islandSize.height, alignment: .top)
    }

    private var expandedDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
                Text(hud.state.title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text(hud.statusMessage)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            if !speechTranscript.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "quote.opening")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                    Text(speechTranscript)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )
            }

            if let confirmation = store.confirmation ?? hud.pendingConfirmation {
                VStack(alignment: .leading, spacing: 6) {
                    Text(confirmation.message)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        capsuleButton("取消", fill: Color.white.opacity(0.14), foreground: .white) {
                            callbacks.onCancel?()
                        }
                        capsuleButton("确认", fill: OpenDiveTheme.danger, foreground: .white) {
                            callbacks.onConfirm?()
                        }
                    }
                }
            } else {
                modeButtons
                if let goal = hud.taskGoal {
                    HStack(spacing: 6) {
                        Text("第 \(hud.taskStep) 步")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                        Text(goal)
                            .font(.system(size: 9.5, design: .rounded))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(.top, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var modeButtons: some View {
        HStack(spacing: 6) {
            ForEach(ExecutionMode.allCases) { mode in
                let selected = hud.mode == mode
                Button {
                    callbacks.onModeChange?(mode)
                } label: {
                    Text(mode.compactTitle)
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .foregroundStyle(selected ? Color.black : Color.white.opacity(0.82))
                        .background(
                            Capsule(style: .continuous)
                                .fill(selected ? Color.white : Color.white.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)
                .help(mode.summary)
            }
            Spacer(minLength: 0)
        }
    }

    private func capsuleButton(
        _ title: String,
        fill: Color,
        foreground: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(foreground)
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .background(Capsule(style: .continuous).fill(fill))
        }
        .buttonStyle(.plain)
    }

    private var stopButton: some View {
        Button {
            callbacks.onStop?()
        } label: {
            Image(systemName: "stop.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(OpenDiveTheme.danger))
        }
        .buttonStyle(.plain)
        .help("立即停止（双击 Esc 等效）")
    }
}

private struct IslandWaveform: View {
    let color: Color
    let level: Float

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let normalized = CGFloat(min(1, max(0, level)))
            HStack(spacing: 2.2) {
                ForEach(0..<5, id: \.self) { index in
                    let phase = sin(time * 8.2 + Double(index) * 0.92)
                    let energy = normalized > 0.015 ? normalized : 0.12
                    let height = 3 + energy * (0.55 + 0.45 * CGFloat(abs(phase))) * 11
                    Capsule()
                        .fill(color)
                        .frame(width: 2.2, height: height)
                }
            }
            .frame(width: 20, height: 14)
        }
    }
}
