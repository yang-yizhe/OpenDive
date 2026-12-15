import AppKit
import Foundation

/// Listens for the user-configurable global wake chord. The monitor never
/// consumes events; it only calls back when the exact chord is pressed.
@MainActor
public final class GlobalWakeShortcutMonitor {
    public var onTrigger: (@MainActor () -> Void)?
    private var chord: HotkeyChord?
    private var globalMonitor: Any?
    private var localMonitor: Any?

    public init() {}

    /// Installs event monitors and parses the current shortcut string.
    public func start(shortcut: String) {
        update(shortcut: shortcut)
        guard globalMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event) }
            return event
        }
    }

    public func update(shortcut: String) {
        let raw = shortcut.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            chord = nil
            return
        }
        let parts = raw.split(separator: "+").map(String.init)
        chord = try? HotkeyParser.parse(parts)
    }

    public func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func handle(_ event: NSEvent) {
        guard let chord, !event.isARepeat else { return }
        if let cgEvent = event.cgEvent,
           cgEvent.getIntegerValueField(.eventSourceUserData) == SyntheticEventMarker.magic
        {
            return
        }
        guard event.keyCode == chord.keyCode else { return }
        var required: NSEvent.ModifierFlags = []
        if chord.flags.contains(.maskCommand) { required.insert(.command) }
        if chord.flags.contains(.maskAlternate) { required.insert(.option) }
        if chord.flags.contains(.maskControl) { required.insert(.control) }
        if chord.flags.contains(.maskShift) { required.insert(.shift) }
        let relevant: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        guard event.modifierFlags.intersection(relevant) == required else { return }
        onTrigger?()
    }
}
