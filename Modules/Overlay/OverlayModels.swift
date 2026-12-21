import Combine
import CoreGraphics
import Foundation


public struct OverlayRipple: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let frame: CGRect
    public let createdAt: Date
    public let duration: TimeInterval

    public init(
        id: UUID = UUID(),
        frame: CGRect,
        createdAt: Date = Date(),
        duration: TimeInterval = 0.38
    ) {
        self.id = id
        self.frame = frame
        self.createdAt = createdAt
        self.duration = duration
    }
}

public struct OverlayHint: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let frame: CGRect
    public let label: String
    public let createdAt: Date
    public let persistent: Bool

    public init(
        id: UUID = UUID(),
        frame: CGRect,
        label: String,
        createdAt: Date = Date(),
        persistent: Bool
    ) {
        self.id = id
        self.frame = frame
        self.label = label
        self.createdAt = createdAt
        self.persistent = persistent
    }
}

@MainActor
public final class OverlayCanvasModel: ObservableObject {
    @Published public var ripple: OverlayRipple?
    @Published public var hint: OverlayHint?
    @Published public var inkStrokes: [OverlayInkStroke] = []
    @Published public var activeUserStroke: OverlayInkStroke?
    @Published public var isAnnotating: Bool = false
    @Published public var activeInkColor: OverlayInkColor = .red
    @Published public var activeInkStyle: OverlayInkStyle = .pen
    /// Display ID where the bottom annotation toolbar currently appears
    /// (dynamically follows the mouse cursor across monitors).
    @Published public var toolbarDisplayID: UInt32 = 0

    public init() {}

    public func clearAll() {
        ripple = nil
        hint = nil
        inkStrokes.removeAll()
        activeUserStroke = nil
    }

    public func clearInk(userOnly: Bool) {
        if userOnly {
            inkStrokes.removeAll { $0.isUserAuthored }
            activeUserStroke = nil
        } else {
            inkStrokes.removeAll()
            activeUserStroke = nil
        }
    }

    public func undoLastUserStroke() {
        if let idx = inkStrokes.lastIndex(where: { $0.isUserAuthored }) {
            inkStrokes.remove(at: idx)
        }
    }
}

/// Shared state for the interactive floating capsule.
@MainActor
public final class OverlayHUDStore: ObservableObject {
    @Published public var hud: HUDState
    @Published public var confirmation: ConfirmationRequest?
    /// Current visible height of the dynamic island.
    @Published public var islandVisibleHeight: CGFloat = 37
    /// Fixed bottom coordinate of the compact/idle island so the assistant
    /// caption stays stably anchored below the notch without jumping on hover.
    @Published public var islandCompactBottom: CGFloat = 37
    @Published public var voiceReplyEnabled: Bool = false
    @Published public var isAnnotating: Bool = false
    @Published public var audioLevel: Float = 0

    public init(hud: HUDState = HUDState()) {
        self.hud = hud
    }
}

@MainActor
public struct OverlayCallbacks {
    public var onModeChange: ((ExecutionMode) -> Void)?
    public var onStop: (() -> Void)?
    public var onConfirm: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onWake: (() -> Void)?
    public var onSubmitText: ((String) -> Void)?
    public var onToggleVoiceReply: (() -> Void)?
    public var onToggleAnnotation: (() -> Void)?

    public init(
        onModeChange: ((ExecutionMode) -> Void)? = nil,
        onStop: (() -> Void)? = nil,
        onConfirm: (() -> Void)? = nil,
        onCancel: (() -> Void)? = nil,
        onWake: (() -> Void)? = nil,
        onSubmitText: ((String) -> Void)? = nil,
        onToggleVoiceReply: (() -> Void)? = nil,
        onToggleAnnotation: (() -> Void)? = nil
    ) {
        self.onModeChange = onModeChange
        self.onStop = onStop
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        self.onWake = onWake
        self.onSubmitText = onSubmitText
        self.onToggleVoiceReply = onToggleVoiceReply
        self.onToggleAnnotation = onToggleAnnotation
    }
}

/// Converts between global Quartz/AX top-left screen coordinates and SwiftUI's
/// top-left local coordinates for a specific NSScreen window.
public enum OverlayGeometry {
    public static func localRect(
        forGlobalRect rect: CGRect,
        screenFrame: CGRect,
        primaryHeight: CGFloat
    ) -> CGRect {
        let x = rect.minX - screenFrame.minX
        let y = rect.minY - (primaryHeight - screenFrame.maxY)
        return CGRect(x: x, y: y, width: rect.width, height: rect.height)
    }

    public static func localPoint(
        forGlobalPoint point: CGPoint,
        screenFrame: CGRect,
        primaryHeight: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: point.x - screenFrame.minX,
            y: point.y - (primaryHeight - screenFrame.maxY)
        )
    }

    public static func globalPoint(
        forLocalPoint point: CGPoint,
        screenFrame: CGRect,
        primaryHeight: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: point.x + screenFrame.minX,
            y: point.y + (primaryHeight - screenFrame.maxY)
        )
    }

    public static func isVisible(_ localRect: CGRect, screenSize: CGSize) -> Bool {
        guard !localRect.isNull,
              !localRect.isInfinite,
              localRect.width > 0,
              localRect.height > 0
        else {
            return false
        }
        let bounds = CGRect(origin: .zero, size: screenSize)
        return localRect.intersects(bounds)
    }
}
