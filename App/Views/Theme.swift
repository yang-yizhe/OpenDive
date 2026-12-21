import AppKit
import SwiftUI

enum OpenDiveTheme {
    static let accent = Color.accentColor
    static let accentSecondary = Color(red: 0.22, green: 0.74, blue: 0.84)
    static let success = Color(nsColor: .systemGreen)
    static let warning = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)
    static let cardBackground = Color(nsColor: .controlBackgroundColor)
    static let windowBackground = Color(nsColor: .windowBackgroundColor)
    static let subtleBorder = Color.primary.opacity(0.08)

    static let logoGradient = LinearGradient(
        colors: [
            Color(red: 0.05, green: 0.14, blue: 0.36),
            Color(red: 0.11, green: 0.36, blue: 0.78),
            Color(red: 0.16, green: 0.76, blue: 0.86),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// Native macOS translucent material surface for popovers and floating panels.
struct OpenDiveVisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
    }
}

struct OpenDiveCardModifier: ViewModifier {
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(OpenDiveTheme.cardBackground.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(OpenDiveTheme.subtleBorder, lineWidth: 0.75)
            )
    }
}

extension View {
    func openDiveCard(padding: CGFloat = 14) -> some View {
        modifier(OpenDiveCardModifier(padding: padding))
    }
}

struct OpenDiveLogo: View {
    var size: CGFloat = 34

    private let barHeights: [CGFloat] = [0.24, 0.44, 0.62, 0.44, 0.24]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(OpenDiveTheme.logoGradient)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: max(0.75, size * 0.025))
                )

            HStack(spacing: size * 0.065) {
                ForEach(0..<barHeights.count, id: \.self) { idx in
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(idx == 2 ? 0.98 : 0.90))
                        .frame(width: max(2, size * 0.095), height: size * barHeights[idx])
                }
            }

            Image(systemName: "sparkle")
                .font(.system(size: max(6, size * 0.19), weight: .bold))
                .foregroundStyle(Color(red: 0.84, green: 0.98, blue: 1.0))
                .offset(x: size * 0.27, y: -size * 0.27)
        }
        .frame(width: size, height: size)
        .shadow(color: Color(red: 0.08, green: 0.35, blue: 0.78).opacity(0.32), radius: 5, y: 2)
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Capsule(style: .continuous).fill(color.opacity(0.12)))
    }
}

@MainActor
final class HotkeyRecorderState: ObservableObject {
    @Published var isRecording = false
    private var keyMonitor: Any?

    func startRecording(onCapture: @escaping (String) -> Void) {
        stopRecording()
        isRecording = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                self.stopRecording()
                return nil
            }
            if let chord = Self.formatChord(from: event) {
                onCapture(chord)
                self.stopRecording()
                return nil
            }
            return nil
        }
    }

    func stopRecording() {
        isRecording = false
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private static func formatChord(from event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        guard !flags.isEmpty else { return nil }
        guard let keyToken = keyToken(for: event.keyCode) else { return nil }
        var parts: [String] = []
        if flags.contains(.control) { parts.append("ctrl") }
        if flags.contains(.option) { parts.append("option") }
        if flags.contains(.shift) { parts.append("shift") }
        if flags.contains(.command) { parts.append("cmd") }
        parts.append(keyToken)
        return parts.joined(separator: "+")
    }

    static func prettyDisplay(for raw: String) -> String {
        let tokens = raw
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return "未设置" }
        let mapped = tokens.map { token -> String in
            switch token {
            case "ctrl", "control": return "⌃"
            case "option", "opt", "alt": return "⌥"
            case "shift": return "⇧"
            case "cmd", "command": return "⌘"
            case "space", "spacebar": return "Space"
            case "return", "enter": return "↩"
            case "escape", "esc": return "⎋"
            case "tab": return "⇥"
            case "backspace", "delete": return "⌫"
            default: return token.uppercased()
            }
        }
        return mapped.joined(separator: " ")
    }

    private static func keyToken(for keyCode: UInt16) -> String? {
        let map: [UInt16: String] = [
            0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v",
            11: "b", 12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t",
            18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=",
            25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]",
            31: "o", 32: "u", 33: "[", 34: "i", 35: "p",
            36: "return", 37: "l", 38: "j", 39: "'", 40: "k", 41: ";", 42: "\\",
            43: ",", 44: "/", 45: "n", 46: "m", 47: ".",
            48: "tab", 49: "space", 50: "`", 51: "backspace",
            122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6",
            98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12",
        ]
        return map[keyCode]
    }
}

struct HotkeyRecorderButton: View {
    @Binding var shortcut: String
    @StateObject private var state = HotkeyRecorderState()

    var body: some View {
        Button {
            if state.isRecording {
                state.stopRecording()
            } else {
                state.startRecording { captured in
                    shortcut = captured
                }
            }
        } label: {
            HStack(spacing: 6) {
                if state.isRecording {
                    Circle()
                        .fill(OpenDiveTheme.danger)
                        .frame(width: 7, height: 7)
                    Text("请按下组合键…")
                        .font(.system(size: 12, weight: .medium))
                } else {
                    Text(HotkeyRecorderState.prettyDisplay(for: shortcut))
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(minWidth: 136)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(state.isRecording ? OpenDiveTheme.accent.opacity(0.16) : Color.primary.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(state.isRecording ? OpenDiveTheme.accent : Color.primary.opacity(0.14), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onDisappear {
            state.stopRecording()
        }
    }
}
