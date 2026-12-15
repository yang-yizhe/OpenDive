import AppKit
import Combine
import SwiftUI

/// Native AppKit material behind the SwiftUI capsule. `NSVisualEffectView`
/// keeps the glass truly system-native and never participates in key focus.
private struct CaptionVisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
    }
}

/// State rendered by the assistant caption bubble.
@MainActor
final class AssistantCaptionModel: ObservableObject {
    @Published var text: String = ""
    @Published var badge: String?
    @Published var footnote: String?
    @Published var isVisible: Bool = false
    @Published var position: CaptionPosition = .belowIsland
}

/// A centered, self-sizing capsule inside a fixed full-height transparent
/// panel. Width changes are animated around the horizontal center, so the
/// capsule appears to grow symmetrically from the screen's center line.
private struct AssistantCaptionView: View {
    @ObservedObject var model: AssistantCaptionModel
    @ObservedObject var store: OverlayHUDStore

    private let spring = Animation.spring(response: 0.32, dampingFraction: 0.84)

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                if model.position == .belowIsland {
                    captionBubble
                        .padding(.top, store.islandVisibleHeight + 10)
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                    captionBubble
                        .padding(.bottom, 64)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.84), value: store.islandVisibleHeight)
        .animation(spring, value: model.text)
        .animation(spring, value: model.isVisible)
        .animation(spring, value: model.position)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var captionBubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .padding(.top, 1)

                Text(model.text)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .lineSpacing(3)
                    .contentTransition(.opacity)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(
                        width: CaptionTextMetrics.width(for: model.text, maxWidth: 442),
                        alignment: .leading
                    )
            }

            if model.badge != nil || model.footnote != nil {
                HStack(spacing: 8) {
                    if let badge = model.badge {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.15))
                            )
                    }
                    if let footnote = model.footnote {
                        Text(footnote)
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            ZStack {
                CaptionVisualEffectView(material: .hudWindow)
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.48))
            }
            .clipShape(Capsule(style: .continuous))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.36), radius: 18, y: 8)
        .frame(maxWidth: 520, alignment: .center)
        .scaleEffect(x: model.isVisible ? 1 : 0.32, y: 1, anchor: .center)
        .opacity(model.isVisible ? 1 : 0)
        .offset(y: model.isVisible ? 0 : 5)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Measures the natural single-line width of an answer so short captions stay
/// compact and centered; long answers are capped and wrap to at most two lines.
@MainActor
private enum CaptionTextMetrics {
    private static let font: NSFont = {
        let base = NSFont.systemFont(ofSize: 14, weight: .medium)
        let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        return NSFont(descriptor: descriptor, size: 14) ?? base
    }()

    static func width(for text: String, maxWidth: CGFloat) -> CGFloat {
        guard !text.isEmpty else { return 1 }
        let measured = NSAttributedString(
            string: text,
            attributes: [.font: font]
        ).size().width
        return min(maxWidth, max(24, ceil(measured) + 2))
    }
}

/// Borderless, nonactivating panel used as a click-through subtitle surface.
private final class AssistantCaptionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns the translucent answer bubble.
///
/// The window is a fixed-size, full-height transparent canvas. It is shown
/// once at launch and never re-ordered or resized for answer updates; only the
/// SwiftUI text, offset and opacity animate. This keeps Spotlight, context
/// menus and the active application's focus untouched.
@MainActor
final class AssistantCaptionController {
    private let store: OverlayHUDStore
    private let model: AssistantCaptionModel
    private let positionProvider: @MainActor () -> CaptionPosition
    private let panel: AssistantCaptionPanel
    private let hostingView: NSHostingView<AssistantCaptionView>
    private var hideTask: Task<Void, Never>?

    init(
        store: OverlayHUDStore = OverlayHUDStore(),
        positionProvider: @escaping @MainActor () -> CaptionPosition = { .belowIsland }
    ) {
        let model = AssistantCaptionModel()
        self.store = store
        self.model = model
        self.positionProvider = positionProvider
        self.hostingView = NSHostingView(
            rootView: AssistantCaptionView(model: model, store: store)
        )
        let panel = AssistantCaptionPanel(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 800),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.panel = panel

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = hostingView
        panel.level = .statusBar
        panel.alphaValue = 1
        layoutAndPosition()
        // Resident from launch. Later display/update/voice paths only change
        // SwiftUI content and opacity; they never order the panel or activate
        // the application.
        panel.orderFrontRegardless()
    }

    /// Shows a short answer for `duration` seconds, then fades it away.
    func show(text: String, duration: TimeInterval) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        hideTask?.cancel()
        hideTask = nil
        model.position = positionProvider()
        model.text = trimmed
        model.badge = nil
        model.footnote = nil
        model.isVisible = true

        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.hide(animated: true)
        }
    }

    /// Shows/attaches a stop reason badge and step statistics without dropping
    /// the final answer when it is still visible.
    func showStopSummary(_ summary: StopSummary, duration: TimeInterval = 5) {
        let hasVisibleAnswer = model.isVisible
            && !model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !hasVisibleAnswer {
            model.position = positionProvider()
            model.text = summary.message
        }
        model.badge = summary.badge
        model.footnote = summary.statisticsLine
        model.isVisible = true
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.hide(animated: true)
        }
    }

    func hide(animated: Bool = false) {
        hideTask?.cancel()
        hideTask = nil
        model.isVisible = false
    }

    /// Restarts the auto-dismiss timer, typically after TTS finishes.
    func hold(duration: TimeInterval) {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.hide(animated: true)
        }
    }

    func ensureOnScreen() {
        layoutAndPosition()
    }

    /// Only called when the whole overlay is being torn down, never for normal
    /// answer/status updates.
    func close() {
        hideTask?.cancel()
        hideTask = nil
        model.isVisible = false
        panel.orderOut(nil)
    }

    private func layoutAndPosition() {
        let screen = NSScreen.main
            ?? NSScreen.screens.first(where: { $0.frame.origin == .zero })
            ?? NSScreen.screens.first
        guard let frame = screen?.frame else { return }
        let width = min(620, frame.width)
        panel.setFrame(
            NSRect(x: frame.midX - width / 2, y: frame.minY, width: width, height: frame.height),
            display: true
        )
    }
}
