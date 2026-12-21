import AppKit
import Combine
import SwiftUI

/// Native AppKit material behind the SwiftUI caption surface.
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
    @Published var isVisible: Bool = false
    @Published var position: CaptionPosition = .belowIsland
}

/// A centered, self-sizing Liquid Glass capsule inside a fixed full-height
/// transparent panel. Tracks the Dynamic Island height smoothly when anchored
/// below the island.
private struct AssistantCaptionView: View {
    @ObservedObject var model: AssistantCaptionModel
    @ObservedObject var store: OverlayHUDStore

    private let spring = Animation.spring(response: 0.34, dampingFraction: 0.84)

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                if model.position == .belowIsland {
                    captionBubble
                        .padding(.top, store.islandCompactBottom + 10)
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                    captionBubble
                        .padding(.bottom, 64)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .animation(spring, value: store.islandCompactBottom)
        .animation(spring, value: model.text)
        .animation(spring, value: model.isVisible)
        .animation(spring, value: model.position)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var captionBubble: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                Color(red: 0.42, green: 0.78, blue: 1.0),
                                Color(red: 0.72, green: 0.58, blue: 1.0),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .padding(.top, 1)

                Text(model.text)
                    .font(.system(size: 13.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineSpacing(3)
                    .contentTransition(.opacity)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(
                        width: CaptionTextMetrics.width(for: model.text, maxWidth: 446),
                        alignment: .leading
                    )
            }


        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(
            ZStack {
                CaptionVisualEffectView(material: .popover)
                shape.fill(Color.white.opacity(0.04))
            }
            .clipShape(shape)
        )
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.32), Color.white.opacity(0.08)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.65
            )
        )
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        .frame(maxWidth: 520, alignment: .center)
        .scaleEffect(x: model.isVisible ? 1 : 0.88, y: model.isVisible ? 1 : 0.92, anchor: .top)
        .opacity(model.isVisible ? 1 : 0)
        .offset(y: model.isVisible ? 0 : -6)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Measures the natural single-line width of an answer so short captions stay
/// compact and centered; long answers wrap cleanly up to three lines.
@MainActor
private enum CaptionTextMetrics {
    private static let font: NSFont = {
        let base = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        return NSFont(descriptor: descriptor, size: 13.5) ?? base
    }()

    static func width(for text: String, maxWidth: CGFloat) -> CGFloat {
        guard !text.isEmpty else { return 1 }
        let measured = NSAttributedString(
            string: text,
            attributes: [.font: font]
        ).size().width
        return min(maxWidth, max(28, ceil(measured) + 4))
    }
}

/// Borderless, nonactivating panel used as a click-through subtitle surface.
private final class AssistantCaptionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns the translucent answer bubble.
@MainActor
final class AssistantCaptionController {
    private let store: OverlayHUDStore
    private let model: AssistantCaptionModel
    private let positionProvider: @MainActor () -> CaptionPosition
    private let panel: AssistantCaptionPanel
    private let hostingView: NSHostingView<AssistantCaptionView>
    private var activeDisplayID: CGDirectDisplayID = 0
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
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = hostingView
        panel.level = .statusBar
        panel.alphaValue = 1
        layoutAndPosition()
        panel.orderFrontRegardless()
    }

    func show(text: String, duration: TimeInterval) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        hideTask?.cancel()
        hideTask = nil
        model.position = positionProvider()
        model.text = trimmed
        model.isVisible = true

        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.hide(animated: true)
        }
    }

    func showStopSummary(_ summary: StopSummary, duration: TimeInterval = 4) {
        let hasVisibleAnswer = model.isVisible
            && !model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasVisibleAnswer {
            hold(duration: duration)
            return
        }
        let cleanMessage = summary.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMessage.isEmpty else { return }
        show(text: cleanMessage, duration: min(duration, 3.0))
    }

    func hide(animated: Bool = false) {
        hideTask?.cancel()
        hideTask = nil
        model.isVisible = false
    }

    func hold(duration: TimeInterval) {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.hide(animated: true)
        }
    }

    func setDisplayID(_ displayID: CGDirectDisplayID) {
        guard displayID != activeDisplayID else { return }
        activeDisplayID = displayID
        layoutAndPosition()
    }

    func ensureOnScreen() {
        layoutAndPosition()
    }

    func close() {
        hideTask?.cancel()
        hideTask = nil
        model.isVisible = false
        panel.orderOut(nil)
    }

    private func layoutAndPosition() {
        let screen = NSScreen.screen(forDisplayID: activeDisplayID)
            ?? NSScreen.main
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
