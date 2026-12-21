import Foundation

/// A 2D point in either normalized window coordinates (`0...1`) or global
/// Quartz screen coordinates (`> 1`).
public struct ActionPoint: Sendable, Codable, Equatable, Hashable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(from decoder: Decoder) throws {
        if var array = try? decoder.unkeyedContainer(),
           let x = try? array.decode(Double.self),
           let y = try? array.decode(Double.self)
        {
            self.x = x
            self.y = y
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.x = try container.decode(Double.self, forKey: .x)
        self.y = try container.decode(Double.self, forKey: .y)
    }

    private enum CodingKeys: String, CodingKey {
        case x, y
    }
}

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
    case drawCircle = "draw_circle"
    case drawArrow = "draw_arrow"
    case drawShape = "draw_shape"
    case drawStroke = "draw_stroke"
    case clearInk = "clear_ink"
    case dragPath = "drag_path"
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
public enum AgentAction: Sendable, Equatable, Hashable {
    case click(id: Int?, x: Double?, y: Double?)
    case doubleClick(id: Int?, x: Double?, y: Double?)
    case rightClick(id: Int?, x: Double?, y: Double?)
    case type(text: String, submit: Bool)
    case hotkey(keys: [String])
    case scroll(dx: Double, dy: Double, x: Double?, y: Double?)
    case inspectScreen(reason: String?)
    case drawHint(id: Int?, x: Double?, y: Double?, label: String)
    /// Circles an AX element (`id`) or a screen/normalized region on the
    /// fullscreen overlay without touching the underlying app.
    case drawCircle(
        id: Int?,
        x: Double?,
        y: Double?,
        width: Double?,
        height: Double?,
        color: String?,
        label: String?
    )
    /// Draws a hand-drawn arrow on the fullscreen overlay.
    case drawArrow(
        fromX: Double,
        fromY: Double,
        toX: Double,
        toY: Double,
        color: String?,
        label: String?
    )
    /// Draws a parametric shape or digit (`circle`, `rect`, `check`, `cross`,
    /// `underline`, `star`, `0`–`9` such as `"8"`) on the fullscreen overlay.
    case drawShape(
        shape: String,
        x: Double,
        y: Double,
        size: Double?,
        color: String?,
        label: String?
    )
    /// Draws a freehand polyline on the fullscreen overlay.
    case drawStroke(
        points: [ActionPoint],
        color: String?,
        width: Double?,
        label: String?
    )
    /// Clears all screen ink annotations.
    case clearInk
    /// Performs a real mouse drag along `points` inside the active app
    /// (Freeform, drawing boards, sliders, text selection).
    case dragPath(points: [ActionPoint], durationMs: Int?)
    case askConfirm(message: String)
    case speak(text: String)
    case find(query: String)
    case listWindows
    case focusApp(bundleID: String?, appName: String?, windowTitle: String?)
    case openApp(name: String)
    case openUrl(url: String)
    case spotlightLaunch(query: String)
    case adjustVolume(operation: VolumeOperation)
    case visualClick(x: Double, y: Double)
    case yield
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
        case .drawCircle: .drawCircle
        case .drawArrow: .drawArrow
        case .drawShape: .drawShape
        case .drawStroke: .drawStroke
        case .clearInk: .clearInk
        case .dragPath: .dragPath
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

    /// True for actions that change desktop state. Overlay-only drawing ops
    /// never mutate the underlying app and remain available in Dry-run.
    public var isSideEffecting: Bool {
        switch self {
        case .click, .doubleClick, .rightClick, .type, .hotkey, .scroll,
             .dragPath, .find, .focusApp, .visualClick, .openApp, .openUrl,
             .spotlightLaunch, .adjustVolume:
            return true
        case .inspectScreen, .drawHint, .drawCircle, .drawArrow, .drawShape,
             .drawStroke, .clearInk, .askConfirm, .speak,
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
        case .drawCircle(let id, let x, let y, _, _, _, let label):
            let suffix = label.map { " \"\($0)\"" } ?? ""
            return "draw_circle \(Self.targetDescription(id: id, x: x, y: y))\(suffix)"
        case .drawArrow(let fx, let fy, let tx, let ty, _, let label):
            let suffix = label.map { " \"\($0)\"" } ?? ""
            return "draw_arrow (\(Int(fx)),\(Int(fy)))→(\(Int(tx)),\(Int(ty)))\(suffix)"
        case .drawShape(let shape, _, _, _, _, let label):
            let suffix = label.map { " \"\($0)\"" } ?? ""
            return "draw_shape \"\(shape)\"\(suffix)"
        case .drawStroke(let points, _, _, let label):
            let suffix = label.map { " \"\($0)\"" } ?? ""
            return "draw_stroke (\(points.count) pts)\(suffix)"
        case .clearInk:
            return "clear_ink"
        case .dragPath(let points, _):
            return "drag_path (\(points.count) pts)"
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
        var width: Double?
        var height: Double?
        var radius: Double?
        var size: Double?
        var from_x: Double?
        var from_y: Double?
        var to_x: Double?
        var to_y: Double?
        var shape: String?
        var color: String?
        var points: [ActionPoint]?
        var duration_ms: Int?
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
        case .drawCircle:
            try Self.requireTarget(op: rawOp, id: wire.id, x: wire.x, y: wire.y)
            let w = wire.width ?? wire.radius.map { $0 * 2 }
            let h = wire.height ?? wire.radius.map { $0 * 2 }
            self = .drawCircle(
                id: wire.id,
                x: wire.x,
                y: wire.y,
                width: w,
                height: h,
                color: wire.color,
                label: wire.label
            )
        case .drawArrow:
            guard let fx = wire.from_x, let fy = wire.from_y,
                  let tx = wire.to_x, let ty = wire.to_y
            else {
                throw AgentActionParseError.missingField(op: rawOp, field: "from_x/from_y/to_x/to_y")
            }
            self = .drawArrow(
                fromX: fx,
                fromY: fy,
                toX: tx,
                toY: ty,
                color: wire.color,
                label: wire.label
            )
        case .drawShape:
            guard let shape = wire.shape?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !shape.isEmpty
            else {
                throw AgentActionParseError.missingField(op: rawOp, field: "shape")
            }
            guard let x = wire.x, let y = wire.y else {
                throw AgentActionParseError.missingField(op: rawOp, field: "x/y")
            }
            self = .drawShape(
                shape: shape,
                x: x,
                y: y,
                size: wire.size ?? wire.width ?? wire.radius.map { $0 * 2 },
                color: wire.color,
                label: wire.label
            )
        case .drawStroke:
            guard let points = wire.points, points.count >= 2 else {
                throw AgentActionParseError.missingField(op: rawOp, field: "points (至少 2 个点)")
            }
            self = .drawStroke(
                points: points,
                color: wire.color,
                width: wire.width,
                label: wire.label
            )
        case .clearInk:
            self = .clearInk
        case .dragPath:
            guard let points = wire.points, points.count >= 2 else {
                throw AgentActionParseError.missingField(op: rawOp, field: "points (至少 2 个点)")
            }
            self = .dragPath(points: points, durationMs: wire.duration_ms)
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
        case .drawCircle(let id, let x, let y, let width, let height, let color, let label):
            wire.id = id
            wire.x = x
            wire.y = y
            wire.width = width
            wire.height = height
            wire.color = color
            wire.label = label
        case .drawArrow(let fx, let fy, let tx, let ty, let color, let label):
            wire.from_x = fx
            wire.from_y = fy
            wire.to_x = tx
            wire.to_y = ty
            wire.color = color
            wire.label = label
        case .drawShape(let shape, let x, let y, let size, let color, let label):
            wire.shape = shape
            wire.x = x
            wire.y = y
            wire.size = size
            wire.color = color
            wire.label = label
        case .drawStroke(let points, let color, let width, let label):
            wire.points = points
            wire.color = color
            wire.width = width
            wire.label = label
        case .clearInk:
            break
        case .dragPath(let points, let durationMs):
            wire.points = points
            wire.duration_ms = durationMs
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
    public static func parse(line: String) -> Result<AgentAction, AgentActionParseError>? {
        var cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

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
