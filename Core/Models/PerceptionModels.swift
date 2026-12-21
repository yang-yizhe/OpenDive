import AXorcist
import AppKit
import CoreGraphics
import Foundation

public struct ActiveApplicationInfo: Sendable, Equatable {
    public let pid: pid_t
    public let bundleID: String?
    public let name: String

    public init(pid: pid_t, bundleID: String?, name: String) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
    }

    @MainActor
    public static func currentFrontmost() -> ActiveApplicationInfo? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return ActiveApplicationInfo(
            pid: app.processIdentifier,
            bundleID: app.bundleIdentifier,
            name: app.localizedName ?? app.bundleIdentifier ?? "Unknown"
        )
    }
}

/// Flattened, sendable description of one accessible UI element.
///
/// `element` keeps the underlying AX reference so the executor can perform
/// native actions without re-walking the tree. Only the perception and
/// executor layers touch it.
public struct AXElementSnapshot: Sendable {
    public let id: Int
    public let role: String
    public let title: String
    public let value: String
    public let identifier: String
    public let frame: CGRect
    public let isInteractable: Bool
    public let isSecure: Bool
    public let isEnabled: Bool
    public let element: Element?

    public init(
        id: Int,
        role: String,
        title: String = "",
        value: String = "",
        identifier: String = "",
        frame: CGRect,
        isInteractable: Bool = true,
        isSecure: Bool = false,
        isEnabled: Bool = true,
        element: Element? = nil
    ) {
        self.id = id
        self.role = role
        self.title = title
        self.value = value
        self.identifier = identifier
        self.frame = frame
        self.isInteractable = isInteractable
        self.isSecure = isSecure
        self.isEnabled = isEnabled
        self.element = element
    }

    public var displayText: String {
        let prefersValue = ["TextField", "TextArea", "SearchField", "ComboBox"].contains(role)
        let primary: String
        if prefersValue, !value.isEmpty {
            primary = value
        } else if !title.isEmpty {
            primary = title
        } else if !value.isEmpty {
            primary = value
        } else {
            primary = identifier
        }
        let clean = primary
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\"", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = clean.count > 120 ? String(clean.prefix(120)) + "…" : clean
        return clipped
    }

    /// Compact line consumed by the cloud model, e.g.
    /// `#12 [Button] "New issue" (1280, 142, 98x32)`.
    public func promptLine(prefix: String? = nil) -> String {
        let label = displayText.isEmpty ? (isSecure ? "[安全输入框内容已隐藏]" : "(无标题)") : displayText
        let x = Int(frame.minX.rounded())
        let y = Int(frame.minY.rounded())
        let w = max(0, Int(frame.width.rounded()))
        let h = max(0, Int(frame.height.rounded()))
        let body = "#\(id) [\(role)] \"\(label)\" (\(x), \(y), \(w)x\(h))"
        return prefix.map { "\($0) \(body)" } ?? body
    }

    /// True when the element is a secure text field. Its value must never be
    /// read into the model context.
    public static func isSecureRole(_ rawRole: String) -> Bool {
        rawRole == "AXSecureTextField" || rawRole == "SecureTextField"
    }
}

public enum AXDiffKind: String, Codable, Sendable {
    case added = "ADDED"
    case removed = "REMOVED"
    case modified = "MODIFIED"
}

public struct AXDiffEntry: Sendable {
    public let kind: AXDiffKind
    public let snapshot: AXElementSnapshot

    public init(kind: AXDiffKind, snapshot: AXElementSnapshot) {
        self.kind = kind
        self.snapshot = snapshot
    }
}

public enum PerceptionStatus: String, Codable, Sendable, Equatable {
    case ok
    case privacyBlocked = "privacy_blocked"
    case accessibilityDenied = "accessibility_denied"
    case noFocusedWindow = "no_focused_window"
    case captureUnavailable = "capture_unavailable"
}

/// Result of one AX tree extraction plus diff against the previous snapshot.
public struct AXDiffPayload: Sendable {
    public let status: PerceptionStatus
    public let appName: String
    public let bundleID: String
    public let windowTitle: String
    public let windowFrame: CGRect
    public let viewportSize: CGSize
    public let entries: [AXDiffEntry]
    public let nodeMap: [Int: AXElementSnapshot]
    public let activeNodeCount: Int
    public let didSuppressScrollShift: Bool
    public let isFirstSnapshot: Bool
    public let privacyBlocked: Bool

    public init(
        status: PerceptionStatus,
        appName: String = "",
        bundleID: String = "",
        windowTitle: String = "",
        windowFrame: CGRect = .zero,
        viewportSize: CGSize = .zero,
        entries: [AXDiffEntry] = [],
        nodeMap: [Int: AXElementSnapshot] = [:],
        activeNodeCount: Int = 0,
        didSuppressScrollShift: Bool = false,
        isFirstSnapshot: Bool = false,
        privacyBlocked: Bool = false
    ) {
        self.status = status
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.windowFrame = windowFrame
        self.viewportSize = viewportSize
        self.entries = entries
        self.nodeMap = nodeMap
        self.activeNodeCount = activeNodeCount
        self.didSuppressScrollShift = didSuppressScrollShift
        self.isFirstSnapshot = isFirstSnapshot
        self.privacyBlocked = privacyBlocked
    }

    public var currentNodes: [AXElementSnapshot] {
        nodeMap.values.sorted { $0.id < $1.id }
    }

    /// Formats the diff as a compact text block. The first snapshot is a full
    /// snapshot, so every node is marked ADDED.
    public var formattedText: String {
        guard status == .ok else {
            return "[Perception: \(status.rawValue)]"
        }
        guard !entries.isEmpty else {
            var lines = [
                "[App: \(appName) | Window: \(windowTitle) | Viewport: \(Int(viewportSize.width))x\(Int(viewportSize.height))]",
            ]
            if didSuppressScrollShift {
                lines.append("[scroll: uniform vertical shift detected; coordinate-only noise suppressed]")
            }
            lines.append("(no interactive changes)")
            return lines.joined(separator: "\n")
        }
        var lines: [String] = [
            "[App: \(appName) | Window: \(windowTitle) | Viewport: \(Int(viewportSize.width))x\(Int(viewportSize.height))]",
        ]
        if didSuppressScrollShift {
            lines.append("[scroll: uniform vertical shift detected; coordinate-only noise suppressed]")
        }
        for entry in entries {
            lines.append(entry.snapshot.promptLine(prefix: entry.kind.rawValue))
        }
        return lines.joined(separator: "\n")
    }
}

public struct PerceptionRequest: Sendable, Equatable {
    /// Set by an `inspect_screen` action or a failure fallback.
    public var forceScreenshot: Bool
    /// Number of consecutive actions that produced neither AX nor visual change.
    public var consecutiveNoChange: Int
    /// Ignore cached diff matching and emit the full snapshot.
    public var bypassDiff: Bool
    /// Optional user-drawn ink strokes to composite onto the captured screenshot.
    public var userAnnotationStrokes: [OverlayInkStroke]

    public init(
        forceScreenshot: Bool = false,
        consecutiveNoChange: Int = 0,
        bypassDiff: Bool = false,
        userAnnotationStrokes: [OverlayInkStroke] = []
    ) {
        self.forceScreenshot = forceScreenshot
        self.consecutiveNoChange = consecutiveNoChange
        self.bypassDiff = bypassDiff
        self.userAnnotationStrokes = userAnnotationStrokes
    }
}

/// Fine-grained latency breakdown for a single perception capture.
public struct PerceptionTimings: Codable, Sendable, Equatable {
    public var axMs: Double
    public var captureMs: Double
    public var ocrMs: Double
    public var somMs: Double
    public var fromStreamCache: Bool

    public init(
        axMs: Double = 0,
        captureMs: Double = 0,
        ocrMs: Double = 0,
        somMs: Double = 0,
        fromStreamCache: Bool = false
    ) {
        self.axMs = axMs
        self.captureMs = captureMs
        self.ocrMs = ocrMs
        self.somMs = somMs
        self.fromStreamCache = fromStreamCache
    }
}

/// Complete perception payload sent to the brain.
public struct PerceptionPayload: Sendable {
    public let status: PerceptionStatus
    public let appName: String
    public let bundleID: String
    public let windowTitle: String
    public let viewportSize: CGSize
    public let windowFrame: CGRect
    /// Exact global Quartz frame of the captured screenshot (when attached).
    /// All visual/overlay normalized coordinates map against `resolvedCaptureFrame`
    /// so screenshot, OCR, clicks, and ink strokes share one coordinate frame.
    public let captureFrame: CGRect
    public let diffText: String
    public let nodeMap: [Int: AXElementSnapshot]
    public let nodeCount: Int
    public let screenshotJPEG: Data?
    public let screenshotReason: String?
    public let privacyBlocked: Bool
    public let capturedAt: Date
    public let isFullSnapshot: Bool
    /// True when the window is a canvas / game / video or has very sparse AX
    /// coverage. The visual pipeline forces a screenshot every step.
    public let isVisualContext: Bool
    /// Stable fingerprint of the latest screenshot (used to detect visual
    /// change between steps without re-sending old images to the model).
    public let visualFingerprint: String?
    /// Per-stage timing breakdown for diagnostics telemetry.
    public let timings: PerceptionTimings?
    /// Structured summary of user-drawn ink annotations (bounding rect + overlapping #IDs).
    public let userAnnotationSummary: String?

    public init(
        status: PerceptionStatus,
        appName: String = "",
        bundleID: String = "",
        windowTitle: String = "",
        viewportSize: CGSize = .zero,
        windowFrame: CGRect = .zero,
        captureFrame: CGRect? = nil,
        diffText: String,
        nodeMap: [Int: AXElementSnapshot] = [:],
        nodeCount: Int = 0,
        screenshotJPEG: Data? = nil,
        screenshotReason: String? = nil,
        privacyBlocked: Bool = false,
        capturedAt: Date = Date(),
        isFullSnapshot: Bool = true,
        isVisualContext: Bool = false,
        visualFingerprint: String? = nil,
        timings: PerceptionTimings? = nil,
        userAnnotationSummary: String? = nil
    ) {
        self.status = status
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.viewportSize = viewportSize
        self.windowFrame = windowFrame
        if let captureFrame, captureFrame.width > 0, captureFrame.height > 0 {
            self.captureFrame = captureFrame
        } else {
            self.captureFrame = windowFrame
        }
        self.diffText = diffText
        self.nodeMap = nodeMap
        self.nodeCount = nodeCount
        self.screenshotJPEG = screenshotJPEG
        self.screenshotReason = screenshotReason
        self.privacyBlocked = privacyBlocked
        self.capturedAt = capturedAt
        self.isFullSnapshot = isFullSnapshot
        self.isVisualContext = isVisualContext
        self.visualFingerprint = visualFingerprint
        self.timings = timings
        self.userAnnotationSummary = userAnnotationSummary
    }

    /// Unified reference frame for normalized coordinate mapping.
    public var resolvedCaptureFrame: CGRect {
        if captureFrame.width > 0, captureFrame.height > 0 {
            return captureFrame
        }
        return windowFrame
    }

    public var elements: [AXElementSnapshot] {
        nodeMap.values.sorted { $0.id < $1.id }
    }

    /// All visible controls the model may click: interactive AX nodes plus
    /// Vision-OCR synthetic targets (role `OCR`). The full list is sent on
    /// every inference so unchanged controls never disappear from context.
    public var interactiveNodes: [AXElementSnapshot] {
        elements.filter { $0.isInteractable || $0.role == "OCR" }
    }

    public func screenshotBase64() -> String? {
        screenshotJPEG?.base64EncodedString()
    }

    public static func blocked(_ status: PerceptionStatus) -> PerceptionPayload {
        PerceptionPayload(
            status: status,
            diffText: "[Perception: \(status.rawValue)]",
            privacyBlocked: status == .privacyBlocked
        )
    }
}
