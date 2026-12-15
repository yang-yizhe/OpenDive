import CoreGraphics
import Foundation

public enum SyntheticEventMarker {
    /// "OPENDIVE" encoded as an integer, written into
    /// `CGEventField.eventSourceUserData` so the emergency monitor can tell
    /// synthesized input from physical human input.
    public static let magic: Int64 = 0x4F50_454E_4449_5645
}

public enum SyntheticInput {
    public static let escapeKeyCode: CGKeyCode = 53

    public static let modifierKeyCodes: [CGKeyCode] = [
        54, // right command
        55, // left command
        56, // left shift
        58, // left option
        59, // left control
        60, // right shift
        61, // right option
        62, // right control
    ]

    public static func mark(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: SyntheticEventMarker.magic)
    }

    public static func postKey(
        code: CGKeyCode,
        isDown: Bool,
        flags: CGEventFlags,
        source: CGEventSource?
    ) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown) else {
            return
        }
        event.flags = flags
        mark(event)
        event.post(tap: .cghidEventTap)
    }

    /// Forces key-up and modifier-flag-cleared events for both left/right
    /// variants of Cmd, Ctrl, Option and Shift. Called from the event-tap
    /// callback on emergency stop and human takeover, and after cancelling.
    public static func releaseAllModifiers() {
        let source = CGEventSource(stateID: .hidSystemState)
        for code in modifierKeyCodes {
            postKey(code: code, isDown: false, flags: [], source: source)
        }
        if let flagsEvent = CGEvent(source: source) {
            flagsEvent.type = .flagsChanged
            flagsEvent.flags = []
            mark(flagsEvent)
            flagsEvent.post(tap: .cghidEventTap)
        }
    }
}
