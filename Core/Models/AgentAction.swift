import Foundation

/// Operation names used by the NDJSON wire protocol.
public enum ActionOp: String, Codable, Sendable, CaseIterable {
    case click
    case doubleClick = "double_click"
    case rightClick = "right_click"
    case type
    case hotkey
    case scroll
    case inspectScreen = "inspect_screen"
    case drawHint = "draw_hint"
    case askConfirm = "ask_confirm"
    case speak
    case find
    case listWindows = "list_windows"
    case focusApp = "focus_app"
    case visualClick = "visual_click"
    case openApp = "open_app"
    case openUrl = "open_url"
    case spotlightLaunch = "spotlight_launch"
    case adjustVolume = "adjust_volume"
    case yield
    case finish
}

public enum VolumeOperation: String, Codable, Sendable, CaseIterable {
    case up
    case down
    case mute
    case unmute
}

public enum AgentActionParseError: Error, LocalizedError, Sendable, Equatable {
    case invalidJSON(String)
    case missingOperation
    case unknownOperation(String)
    case missingField(op: String, field: String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail):
            return "动作 JSON 无法解析：\(detail)"
        case .missingOperation:
            return "动作缺少 op 字段"
        case .unknownOperation(let op):
            return "未知动作类型：\(op)"
        case .missingField(let op, let field):
            return "动作 \(op) 缺少字段：\(field)"
        case .unsupported(let message):
            return "不支持的动作：\(message)"
        }
    }
}

/// Atomic action primitive streamed from the cloud brain.
///
/// The first three cases accept either an AX node id or absolute screen
/// coordinates. Coordinates use the global Quartz screen space (origin at the
/// top-left of the primary display), matching `AXUIElement` frames.
public enum AgentAction: Sendable, Equatable, Hashable {
    case click(id: Int?, x: Double?, y: Double?)
    case doubleClick(id: Int?, x: Double?, y: Double?)
    case rightClick(id: Int?, x: Double?, y: Double?)
    case type(text: String, submit: Bool)
    case hotkey(keys: [String])
    case scroll(dx: Double, dy: Double, x: Double?, y: Double?)
    case inspectScreen(reason: String?)
    case drawHint(id: Int?, x: Double?, y: Double?, label: String)
    case askConfirm(message: String)
    case speak(text: String)
    case find(query: String)
    case listWindows
    case focusApp(bundleID: String?, appName: String?, windowTitle: String?)
    case openApp(name: String)
    case openUrl(url: String)
    case spotlightLaunch(query: String)
    case adjustVolume(operation: VolumeOperation)
    /// Normalized left click inside the current window: (0, 0) is its
    /// top-left corner and (1, 1) its bottom-right. Only allowed on a pure
    /// canvas region with no AX / OCR target.
    case visualClick(x: Double, y: Double)
    /// Current batch of micro-actions finished; host re-perceives and
    /// continues the same task.
    case yield
    /// The overall task goal is complete.
    case finish

    public var operation: ActionOp {
        switch self {
        case .click: .click
        case .doubleClick: .doubleClick
        case .rightClick: .rightClick
        case .type: .type
        case .hotkey: .hotkey
        case .scroll: .scroll
        case .inspectScreen: .inspectScreen
        case .drawHint: .drawHint
        case .askConfirm: .askConfirm
        case .speak: .speak
        case .find: .find
        case .listWindows: .listWindows
        case .focusApp: .focusApp
        case .visualClick: .visualClick
        case .openApp: .openApp
        case .openUrl: .openUrl
        case .spotlightLaunch: .spotlightLaunch
        case .adjustVolume: .adjustVolume
        case .yield: .yield
        case .finish: .finish
        }
    }

    /// True for actions that change desktop state. These are downgraded to
    /// annotations in Dry-run mode and must pass the local safety guard.
    public var isSideEffecting: Bool {
        switch self {
        case .click, .doubleClick, .rightClick, .type, .hotkey, .scroll,
             .find, .focusApp, .visualClick, .openApp, .openUrl,
             .spotlightLaunch, .adjustVolume:
            return true
        case .inspectScreen, .drawHint, .askConfirm, .speak,
             .listWindows, .yield, .finish:
            return false
        }
    }

    public var shortDescription: String {
        switch self {
        case .click(let id, let x, let y):
            return "click \(Self.targetDescription(id: id, x: x, y: y))"
        case .doubleClick(let id, let x, let y):
            return "double_click \(Self.targetDescription(id: id, x: x, y: y))"
        case .rightClick(let id, let x, let y):
            return "right_click \(Self.targetDescription(id: id, x: x, y: y))"
        case .type(let text, let submit):
            let preview = text.count > 36 ? String(text.prefix(36)) + "…" : text
            return "type \"\(preview)\"\(submit ? " + return" : "")"
        case .hotkey(let keys):
            return "hotkey \(keys.joined(separator: "+"))"
        case .scroll(let dx, let dy, _, _):
            return "scroll dx=\(Int(dx)) dy=\(Int(dy))"
        case .inspectScreen(let reason):
            return "inspect_screen\(reason.map { " (\($0))" } ?? "")"
        case .drawHint(_, _, _, let label):
            return "draw_hint \"\(label)\""
        case .askConfirm(let message):
            return "ask_confirm \"\(message)\""
        case .speak(let text):
            return "speak \"\(text)\""
        case .find(let query):
            return "find \"\(query)\""
        case .listWindows:
            return "list_windows"
        case .focusApp(let bundleID, let appName, let windowTitle):
            let target = appName ?? bundleID ?? windowTitle ?? "(missing target)"
            return "focus_app \"\(target)\""
        case .openApp(let name):
            return "open_app \"\(name)\""
        case .openUrl(let url):
            return "open_url \"\(url)\""
        case .spotlightLaunch(let query):
            return "spotlight_launch \"\(query)\""
        case .adjustVolume(let operation):
            return "adjust_volume \(operation.rawValue)"
        case .visualClick(let x, let y):
            return "visual_click (\(String(format: "%.3f", x)), \(String(format: "%.3f", y)))"
        case .yield:
            return "yield"
        case .finish:
            return "finish"
        }
    }

    private static func targetDescription(id: Int?, x: Double?, y: Double?) -> String {
        if let id {
            return "#\(id)"
        }
        if let x, let y {
            return "(\(Int(x)), \(Int(y)))"
        }
        return "(missing target)"
    }
}

// MARK: - Codable

extension AgentAction: Codable {
    private struct Wire: Codable {
        var op: String?
        var id: Int?
        var x: Double?
        var y: Double?
        var text: String?
        var submit: Bool?
        var keys: [String]?
        var dx: Double?
        var dy: Double?
        var reason: String?
        var label: String?
        var message: String?
        var query: String?
        var bundle_id: String?
        var app_name: String?
        var window_title: String?
        var name: String?
        var url: String?
        var direction: String?
    }

    public init(from decoder: Decoder) throws {
        let wire: Wire
        do {
            wire = try decoder.singleValueContainer().decode(Wire.self)
        } catch {
            throw AgentActionParseError.invalidJSON(error.localizedDescription)
        }
        guard let rawOp = wire.op?.trimmingCharacters(in: .whitespacesAndNewlines), !rawOp.isEmpty else {
            throw AgentActionParseError.missingOperation
        }
        guard let op = ActionOp(rawValue: rawOp) else {
            throw AgentActionParseError.unknownOperation(rawOp)
        }

        switch op {
        case .click:
            try Self.requireTarget(op: rawOp, id: wire.id, x: wire.x, y: wire.y)
            self = .click(id: wire.id, x: wire.x, y: wire.y)
        case .doubleClick:
            try Self.requireTarget(op: rawOp, id: wire.id, x: wire.x, y: wire.y)
            self = .doubleClick(id: wire.id, x: wire.x, y: wire.y)
        case .rightClick:
            try Self.requireTarget(op: rawOp, id: wire.id, x: wire.x, y: wire.y)
            self = .rightClick(id: wire.id, x: wire.x, y: wire.y)
        case .type:
            guard let text = wire.text else {
                throw AgentActionParseError.missingField(op: rawOp, field: "text")
            }
            self = .type(text: text, submit: wire.submit ?? false)
        case .hotkey:
            guard let keys = wire.keys, !keys.isEmpty else {
                throw AgentActionParseError.missingField(op: rawOp, field: "keys")
            }
            self = .hotkey(keys: keys)
        case .scroll:
            self = .scroll(dx: wire.dx ?? 0, dy: wire.dy ?? 0, x: wire.x, y: wire.y)
        case .inspectScreen:
            self = .inspectScreen(reason: wire.reason)
        case .drawHint:
            guard let label = wire.label, !label.isEmpty else {
                throw AgentActionParseError.missingField(op: rawOp, field: "label")
            }
            self = .drawHint(id: wire.id, x: wire.x, y: wire.y, label: label)
        case .askConfirm:
            guard let message = wire.message, !message.isEmpty else {
                throw AgentActionParseError.missingField(op: rawOp, field: "message")
            }
            self = .askConfirm(message: message)
        case .speak:
            guard let text = wire.text, !text.isEmpty else {
                throw AgentActionParseError.missingField(op: rawOp, field: "text")
            }
            self = .speak(text: text)
        case .find:
            guard let query = wire.query?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !query.isEmpty
            else {
                throw AgentActionParseError.missingField(op: rawOp, field: "query")
            }
            self = .find(query: query)
        case .listWindows:
            self = .listWindows
        case .focusApp:
            let bundleID = wire.bundle_id?.trimmingCharacters(in: .whitespacesAndNewlines)
            let appName = wire.app_name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let windowTitle = wire.window_title?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (bundleID?.isEmpty == false)
                || (appName?.isEmpty == false)
                || (windowTitle?.isEmpty == false)
            else {
                throw AgentActionParseError.missingField(op: rawOp, field: "bundle_id 或 app_name")
            }
            self = .focusApp(
                bundleID: bundleID?.isEmpty == true ? nil : bundleID,
                appName: appName?.isEmpty == true ? nil : appName,
                windowTitle: windowTitle?.isEmpty == true ? nil : windowTitle
            )
        case .visualClick:
            guard let x = wire.x, let y = wire.y else {
                throw AgentActionParseError.missingField(op: rawOp, field: "x/y")
            }
            guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else {
                throw AgentActionParseError.unsupported("visual_click 的 x/y 必须是 0...1 的归一化坐标")
            }
            self = .visualClick(x: x, y: y)
        case .openApp:
            guard let name = wire.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty
            else {
                throw AgentActionParseError.missingField(op: rawOp, field: "name")
            }
            self = .openApp(name: name)
        case .openUrl:
            guard let url = wire.url?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !url.isEmpty
            else {
                throw AgentActionParseError.missingField(op: rawOp, field: "url")
            }
            self = .openUrl(url: url)
        case .spotlightLaunch:
            guard let query = wire.query?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !query.isEmpty
            else {
                throw AgentActionParseError.missingField(op: rawOp, field: "query")
            }
            self = .spotlightLaunch(query: query)
        case .adjustVolume:
            guard let direction = wire.direction,
                  let operation = VolumeOperation(rawValue: direction)
            else {
                throw AgentActionParseError.missingField(op: rawOp, field: "direction")
            }
            self = .adjustVolume(operation: operation)
        case .yield:
            self = .yield
        case .finish:
            self = .finish
        }
    }

    public func encode(to encoder: Encoder) throws {
        var wire = Wire()
        wire.op = operation.rawValue
        switch self {
        case .click(let id, let x, let y),
             .doubleClick(let id, let x, let y),
             .rightClick(let id, let x, let y):
            wire.id = id
            wire.x = x
            wire.y = y
        case .type(let text, let submit):
            wire.text = text
            wire.submit = submit
        case .hotkey(let keys):
            wire.keys = keys
        case .scroll(let dx, let dy, let x, let y):
            wire.dx = dx
            wire.dy = dy
            wire.x = x
            wire.y = y
        case .inspectScreen(let reason):
            wire.reason = reason
        case .drawHint(let id, let x, let y, let label):
            wire.id = id
            wire.x = x
            wire.y = y
            wire.label = label
        case .askConfirm(let message):
            wire.message = message
        case .speak(let text):
            wire.text = text
        case .find(let query):
            wire.query = query
        case .listWindows:
            break
        case .focusApp(let bundleID, let appName, let windowTitle):
            wire.bundle_id = bundleID
            wire.app_name = appName
            wire.window_title = windowTitle
        case .visualClick(let x, let y):
            wire.x = x
            wire.y = y
        case .openApp(let name):
            wire.name = name
        case .openUrl(let url):
            wire.url = url
        case .spotlightLaunch(let query):
            wire.query = query
        case .adjustVolume(let operation):
            wire.direction = operation.rawValue
        case .yield, .finish:
            break
        }
        var container = encoder.singleValueContainer()
        try container.encode(wire)
    }

    private static func requireTarget(op: String, id: Int?, x: Double?, y: Double?) throws {
        if id != nil { return }
        if x != nil, y != nil { return }
        throw AgentActionParseError.missingField(op: op, field: "id 或 x/y")
    }
}

/// One completed action, attached to conversation history for follow-up turns.
public struct ActionRecord: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let intent: String
    public let action: AgentAction
    public let outcome: String
    public let success: Bool

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        intent: String,
        action: AgentAction,
        outcome: String,
        success: Bool
    ) {
        self.id = id
        self.timestamp = timestamp
        self.intent = intent
        self.action = action
        self.outcome = outcome
        self.success = success
    }
}

/// Extracts NDJSON action objects from streamed content chunks.
public enum ActionStreamParser {
    /// Attempts to decode a single cleaned line as an action.
    /// Returns nil for blank lines and explanatory text so mistyped chatter does
    /// not tear down an otherwise valid stream.
    public static func parse(line: String) -> Result<AgentAction, AgentActionParseError>? {
        var cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        // Models occasionally leak a Markdown fence despite the prompt.
        if cleaned.hasPrefix("```") {
            cleaned = cleaned.drop(while: { $0 == "`" }).trimmingCharacters(in: .whitespaces)
            if cleaned.lowercased().hasPrefix("json") {
                cleaned = String(cleaned.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3)).trimmingCharacters(in: .whitespaces)
            }
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
        guard !cleaned.isEmpty else { return nil }
        guard cleaned.hasPrefix("{") else { return nil }
        // Be forgiving if a model emitted prose before an otherwise valid object.
        if let brace = cleaned.firstIndex(of: "{") {
            cleaned = String(cleaned[brace...])
        }
        if let lastBrace = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[...lastBrace])
        }
        guard let data = cleaned.data(using: .utf8) else {
            return nil
        }
        do {
            let action = try JSONDecoder().decode(AgentAction.self, from: data)
            return .success(action)
        } catch let error as AgentActionParseError {
            return .failure(error)
        } catch {
            return .failure(.invalidJSON(error.localizedDescription))
        }
    }
}
