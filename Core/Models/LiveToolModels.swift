import Foundation

public struct LiveToolDeclaration: Sendable, Equatable, Codable {
    public let name: String
    public let description: String
    public let parameters: JSONValue

    public init(name: String, description: String, parameters: JSONValue = .object(["type": .string("object"), "properties": .object([:])])) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }

    public var dictionary: [String: Any] {
        [
            "name": name,
            "description": description,
            "parameters": jsonAny(parameters),
        ]
    }

    private func jsonAny(_ value: JSONValue) -> Any {
        switch value {
        case .null: return NSNull()
        case .bool(let v): return v
        case .number(let v): return v
        case .string(let v): return v
        case .array(let v): return v.map(jsonAny)
        case .object(let v): return v.mapValues(jsonAny)
        }
    }
}

public enum LiveToolCatalog {
    private static func schema(
        properties: [String: JSONValue],
        required: [String] = []
    ) -> JSONValue {
        var object: [String: JSONValue] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            object["required"] = .array(required.map { .string($0) })
        }
        return .object(object)
    }

    private static let stringProperty: JSONValue = .object(["type": .string("string")])

    public static func desktopTools() -> [LiveToolDeclaration] {
        [
            LiveToolDeclaration(
                name: "open_app",
                description: "打开或激活已安装的 macOS 应用。仅用于应用名称，不用于页面链接、按钮或文件项。",
                parameters: schema(properties: ["name": stringProperty], required: ["name"])
            ),
            LiveToolDeclaration(
                name: "open_url",
                description: "用系统默认浏览器打开 http/https 网址。",
                parameters: schema(properties: ["url": stringProperty], required: ["url"])
            ),
            LiveToolDeclaration(
                name: "spotlight_launch",
                description: "仅当用户明确要求搜索本地文件/系统项，或确认要打开某个应用但 open_app 未命中时使用；绝不可用于页面链接/按钮。",
                parameters: schema(properties: ["query": stringProperty], required: ["query"])
            ),
            LiveToolDeclaration(
                name: "list_windows",
                description: "列出当前可见普通窗口。",
                parameters: schema(properties: [:])
            ),
            LiveToolDeclaration(
                name: "focus_app",
                description: "聚焦栈顶应用中的窗口。",
                parameters: schema(properties: [
                    "bundle_id": stringProperty,
                    "app_name": stringProperty,
                    "window_title": stringProperty,
                ])
            ),
            LiveToolDeclaration(
                name: "click_element",
                description: "点击当前 [Visible controls] 中的元素编号 id。",
                parameters: schema(properties: ["id": .object(["type": .string("integer")])], required: ["id"])
            ),
            LiveToolDeclaration(
                name: "click_point",
                description: "纯画布/游戏区域兜底点击，x/y 为当前窗口 0...1 的归一化坐标。",
                parameters: schema(properties: [
                    "x": .object(["type": .string("number")]),
                    "y": .object(["type": .string("number")]),
                ], required: ["x", "y"])
            ),
            LiveToolDeclaration(
                name: "type_text",
                description: "输入文本；submit=true 时输入后回车。",
                parameters: schema(properties: [
                    "text": stringProperty,
                    "submit": .object(["type": .string("boolean")]),
                ], required: ["text"])
            ),
            LiveToolDeclaration(
                name: "press_key",
                description: "发送快捷键或方向键，如 [\"cmd\",\"c\"]、[\"down\"]。",
                parameters: schema(properties: [
                    "keys": .object([
                        "type": .string("array"),
                        "items": .object(["type": .string("string")]),
                    ]),
                ], required: ["keys"])
            ),
            LiveToolDeclaration(
                name: "scroll",
                description: "滚动窗口；dy 负值向下。",
                parameters: schema(properties: [
                    "dx": .object(["type": .string("number")]),
                    "dy": .object(["type": .string("number")]),
                ])
            ),
            LiveToolDeclaration(
                name: "get_screen_elements",
                description: "读取当前窗口可交互 AX/OCR 元素摘要与最新视觉画面。",
                parameters: schema(properties: [:])
            ),
        ]
    }

}
