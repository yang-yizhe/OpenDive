import CoreGraphics
import Foundation

public enum HotkeyParseError: Error, LocalizedError, Equatable, Sendable {
    case missingMainKey
    case unsupportedKey(String)
    case multipleMainKeys

    public var errorDescription: String? {
        switch self {
        case .missingMainKey:
            return "快捷键缺少主键（例如 cmd+c 中的 c）"
        case .unsupportedKey(let key):
            return "不支持的快捷键按键：\(key)"
        case .multipleMainKeys:
            return "快捷键只能包含一个非修饰键"
        }
    }
}

public struct HotkeyChord: Sendable, Equatable {
    public let keyCode: CGKeyCode
    public let flags: CGEventFlags
    public let normalizedTokens: [String]

    public init(keyCode: CGKeyCode, flags: CGEventFlags, normalizedTokens: [String]) {
        self.keyCode = keyCode
        self.flags = flags
        self.normalizedTokens = normalizedTokens
    }
}

public enum HotkeyParser {
    public static func normalizedTokens(from keys: [String]) -> [String] {
        var tokens: [String] = []
        for raw in keys {
            for part in raw.split(separator: "+") {
                let normalized = normalizeToken(String(part))
                if !normalized.isEmpty {
                    tokens.append(normalized)
                }
            }
        }
        return tokens
    }

    public static func parse(_ keys: [String]) throws -> HotkeyChord {
        let tokens = normalizedTokens(from: keys)
        var flags: CGEventFlags = []
        var mainKey: String?

        for token in tokens {
            switch token {
            case "cmd":
                flags.insert(.maskCommand)
            case "shift":
                flags.insert(.maskShift)
            case "option":
                flags.insert(.maskAlternate)
            case "control":
                flags.insert(.maskControl)
            case "fn":
                flags.insert(.maskSecondaryFn)
            default:
                guard let code = keyCode(for: token) else {
                    throw HotkeyParseError.unsupportedKey(token)
                }
                _ = code
                if mainKey != nil {
                    throw HotkeyParseError.multipleMainKeys
                }
                mainKey = token
            }
        }

        guard let mainKey else {
            throw HotkeyParseError.missingMainKey
        }
        guard let code = keyCode(for: mainKey) else {
            throw HotkeyParseError.unsupportedKey(mainKey)
        }
        return HotkeyChord(keyCode: code, flags: flags, normalizedTokens: tokens)
    }

    public static func keyCode(for token: String) -> CGKeyCode? {
        let normalized = normalizeToken(token)
        return keyMap[normalized]
    }

    private static func normalizeToken(_ token: String) -> String {
        let lower = token
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch lower {
        case "command", "cmd", "meta", "super", "⌘":
            return "cmd"
        case "ctrl", "control", "⌃":
            return "control"
        case "opt", "option", "alt", "altoption", "⌥":
            return "option"
        case "shift", "⇧":
            return "shift"
        case "enter", "return", "↵":
            return "return"
        case "delete", "backspace", "⌫":
            return "backspace"
        case "forwarddelete", "forward_delete", "del":
            return "forwarddelete"
        case "esc", "escape":
            return "escape"
        case "space", "spacebar":
            return "space"
        case "tab":
            return "tab"
        case "left", "arrowleft", "leftarrow":
            return "left"
        case "right", "arrowright", "rightarrow":
            return "right"
        case "up", "arrowup", "uparrow":
            return "up"
        case "down", "arrowdown", "downarrow":
            return "down"
        case "pgup", "pageup":
            return "pageup"
        case "pgdn", "pagedown":
            return "pagedown"
        case "home":
            return "home"
        case "end":
            return "end"
        default:
            return lower
        }
    }

    private static let keyMap: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24,
        "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30,
        "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "return": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "tab": 48, "space": 49, "`": 50, "backspace": 51, "escape": 53,
        "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
        "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]
}
