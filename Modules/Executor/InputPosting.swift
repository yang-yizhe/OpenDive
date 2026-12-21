import CoreGraphics
import Foundation

public enum MouseClickKind: Sendable, Equatable {
    case left
    case doubleLeft
    case right
}

/// Keyboard, mouse and scroll synthesis boundary. The production
/// implementation posts CGEvents with an OpenDive marker; self-tests inject a
/// recording implementation to verify strategy selection without touching the
/// desktop.
@MainActor
public protocol InputPosting: AnyObject {
    func moveMouse(to point: CGPoint)
    func click(at point: CGPoint, kind: MouseClickKind)
    func dragPath(points: [CGPoint], durationMs: Int)
    func scroll(dx: Double, dy: Double, at point: CGPoint?)
    func sendHotkey(keys: [String]) throws
    func sendUnicodeText(_ text: String)
    func sendPasteShortcut()
    func sendReturn()
    func releaseAllModifiers()
}

public extension InputPosting {
    func dragPath(points: [CGPoint], durationMs: Int) {}
}

public struct ClipboardPayload: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let type: String
        public let data: Data

        public init(type: String, data: Data) {
            self.type = type
            self.data = data
        }
    }

    public struct Item: Sendable, Equatable {
        public let entries: [Entry]

        public init(entries: [Entry]) {
            self.entries = entries
        }
    }

    public let items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    public var isEmpty: Bool { items.isEmpty }
}

/// Clipboard access boundary so self-tests can prove non-destructive paste
/// without touching the user's real pasteboard.
@MainActor
public protocol ClipboardAccess: AnyObject {
    func backup() -> ClipboardPayload
    func writeText(_ text: String)
    func restore(_ payload: ClipboardPayload)
}
