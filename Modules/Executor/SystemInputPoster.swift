import AppKit
import CoreGraphics
import Foundation

@MainActor
public final class SystemInputPoster: InputPosting {
    public init() {}

    public func moveMouse(to point: CGPoint) {
        postMouseMove(to: point)
    }

    public func click(at point: CGPoint, kind: MouseClickKind) {
        let source = CGEventSource(stateID: .hidSystemState)
        postMouseMove(to: point, source: source)
        switch kind {
        case .left:
            postMouseButton(
                at: point,
                down: .leftMouseDown,
                up: .leftMouseUp,
                button: .left,
                clickState: 1,
                source: source
            )
        case .doubleLeft:
            postMouseButton(
                at: point,
                down: .leftMouseDown,
                up: .leftMouseUp,
                button: .left,
                clickState: 1,
                source: source
            )
            usleep(20_000)
            postMouseButton(
                at: point,
                down: .leftMouseDown,
                up: .leftMouseUp,
                button: .left,
                clickState: 2,
                source: source
            )
        case .right:
            postMouseButton(
                at: point,
                down: .rightMouseDown,
                up: .rightMouseUp,
                button: .right,
                clickState: 1,
                source: source
            )
        }
    }

    /// High-speed continuous left-mouse drag along `points` for drawing inside
    /// canvas apps (Freeform, Preview, Figma), sliders, or text selection.
    public func dragPath(points: [CGPoint], durationMs: Int) {
        let sampled = OverlayInkEngine.resample(points: points, spacing: 6)
        guard let start = sampled.first, let end = sampled.last, sampled.count >= 2 else {
            return
        }
        let source = CGEventSource(stateID: .hidSystemState)
        postMouseMove(to: start, source: source)
        guard let down = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseDown,
            mouseCursorPosition: start,
            mouseButton: .left
        ) else {
            return
        }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        SyntheticInput.mark(down)
        down.post(tap: .cghidEventTap)
        usleep(4_000)

        let totalUs = max(30_000, min(600_000, durationMs * 1_000))
        let stepCount = max(1, sampled.count - 1)
        let perStepUs = UInt32(max(1_200, min(8_000, totalUs / stepCount)))
        for point in sampled.dropFirst() {
            guard let drag = CGEvent(
                mouseEventSource: source,
                mouseType: .leftMouseDragged,
                mouseCursorPosition: point,
                mouseButton: .left
            ) else {
                continue
            }
            SyntheticInput.mark(drag)
            drag.post(tap: .cghidEventTap)
            usleep(perStepUs)
        }

        if let up = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseUp,
            mouseCursorPosition: end,
            mouseButton: .left
        ) {
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            SyntheticInput.mark(up)
            up.post(tap: .cghidEventTap)
        }
    }

    public func scroll(dx: Double, dy: Double, at point: CGPoint?) {
        let source = CGEventSource(stateID: .hidSystemState)
        if let point {
            postMouseMove(to: point, source: source)
        }
        let vertical = Int32(clamping: Int(dy.rounded()))
        let horizontal = Int32(clamping: Int(dx.rounded()))
        guard let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 2,
            wheel1: vertical,
            wheel2: horizontal,
            wheel3: 0
        ) else {
            return
        }
        SyntheticInput.mark(event)
        event.post(tap: .cghidEventTap)
    }

    public func sendHotkey(keys: [String]) throws {
        let chord = try HotkeyParser.parse(keys)
        let source = CGEventSource(stateID: .hidSystemState)
        SyntheticInput.postKey(code: chord.keyCode, isDown: true, flags: chord.flags, source: source)
        SyntheticInput.postKey(code: chord.keyCode, isDown: false, flags: chord.flags, source: source)
    }

    public func sendUnicodeText(_ text: String) {
        guard !text.isEmpty else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        let utf16 = Array(text.utf16)
        var index = 0
        while index < utf16.count {
            var count = min(20, utf16.count - index)
            // Do not split a UTF-16 surrogate pair across two keyboard events.
            if index + count < utf16.count,
               utf16[index + count - 1] >= 0xD800, utf16[index + count - 1] <= 0xDBFF
            {
                count = max(1, count - 1)
            }
            let chunk = Array(utf16[index..<(index + count)])
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            else {
                index += count
                continue
            }
            SyntheticInput.mark(down)
            SyntheticInput.mark(up)
            chunk.withUnsafeBufferPointer { buffer in
                if let base = buffer.baseAddress {
                    down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: base)
                }
            }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            index += count
            usleep(1_500)
        }
    }

    public func sendPasteShortcut() {
        let source = CGEventSource(stateID: .hidSystemState)
        SyntheticInput.postKey(code: 9, isDown: true, flags: .maskCommand, source: source)
        SyntheticInput.postKey(code: 9, isDown: false, flags: .maskCommand, source: source)
    }

    public func sendReturn() {
        let source = CGEventSource(stateID: .hidSystemState)
        SyntheticInput.postKey(code: 36, isDown: true, flags: [], source: source)
        SyntheticInput.postKey(code: 36, isDown: false, flags: [], source: source)
    }

    public func releaseAllModifiers() {
        SyntheticInput.releaseAllModifiers()
    }

    private func postMouseMove(to point: CGPoint, source: CGEventSource? = nil) {
        guard let event = CGEvent(
            mouseEventSource: source ?? CGEventSource(stateID: .hidSystemState),
            mouseType: .mouseMoved,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else {
            return
        }
        SyntheticInput.mark(event)
        event.post(tap: .cghidEventTap)
    }

    private func postMouseButton(
        at point: CGPoint,
        down: CGEventType,
        up: CGEventType,
        button: CGMouseButton,
        clickState: Int64,
        source: CGEventSource?
    ) {
        guard let downEvent = CGEvent(
            mouseEventSource: source,
            mouseType: down,
            mouseCursorPosition: point,
            mouseButton: button
        ),
            let upEvent = CGEvent(
                mouseEventSource: source,
                mouseType: up,
                mouseCursorPosition: point,
                mouseButton: button
            )
        else {
            return
        }
        downEvent.setIntegerValueField(.mouseEventClickState, value: clickState)
        upEvent.setIntegerValueField(.mouseEventClickState, value: clickState)
        SyntheticInput.mark(downEvent)
        SyntheticInput.mark(upEvent)
        downEvent.post(tap: .cghidEventTap)
        usleep(8_000)
        upEvent.post(tap: .cghidEventTap)
    }
}

@MainActor
public final class SystemClipboardAccess: ClipboardAccess {
    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public func backup() -> ClipboardPayload {
        let items = (pasteboard.pasteboardItems ?? []).map { item in
            let entries = item.types.compactMap { type -> ClipboardPayload.Entry? in
                guard let data = item.data(forType: type) else { return nil }
                return ClipboardPayload.Entry(type: type.rawValue, data: data)
            }
            return ClipboardPayload.Item(entries: entries)
        }
        return ClipboardPayload(items: items.filter { !$0.entries.isEmpty })
    }

    public func writeText(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    public func restore(_ payload: ClipboardPayload) {
        pasteboard.clearContents()
        guard !payload.items.isEmpty else { return }
        let items = payload.items.map { item -> NSPasteboardItem in
            let pasteboardItem = NSPasteboardItem()
            for entry in item.entries {
                pasteboardItem.setData(entry.data, forType: NSPasteboard.PasteboardType(entry.type))
            }
            return pasteboardItem
        }
        pasteboard.writeObjects(items)
    }
}
