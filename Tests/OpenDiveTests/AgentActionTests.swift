import Foundation
@testable import OpenDiveKit

@MainActor
func runAgentActionTests(reporter: TestReporter) async {
    await reporter.test("AgentAction 解码全部 20 种 NDJSON 动作") {
        let samples: [String: AgentAction] = [
            #"{"op":"click","id":13}"#: .click(id: 13, x: nil, y: nil),
            #"{"op":"double_click","x":10,"y":20}"#: .doubleClick(id: nil, x: 10, y: 20),
            #"{"op":"right_click","id":2}"#: .rightClick(id: 2, x: nil, y: nil),
            #"{"op":"type","text":"你好","submit":true}"#: .type(text: "你好", submit: true),
            #"{"op":"hotkey","keys":["cmd","c"]}"#: .hotkey(keys: ["cmd", "c"]),
            #"{"op":"scroll","dx":0,"dy":-300,"x":720,"y":450}"#: .scroll(dx: 0, dy: -300, x: 720, y: 450),
            #"{"op":"inspect_screen","reason":"确认按钮"}"#: .inspectScreen(reason: "确认按钮"),
            #"{"op":"draw_hint","id":13,"label":"点这里"}"#: .drawHint(id: 13, x: nil, y: nil, label: "点这里"),
            #"{"op":"ask_confirm","message":"确认删除？"}"#: .askConfirm(message: "确认删除？"),
            #"{"op":"speak","text":"好的"}"#: .speak(text: "好的"),
            #"{"op":"find","query":"搜索框"}"#: .find(query: "搜索框"),
            #"{"op":"list_windows"}"#: .listWindows,
            #"{"op":"focus_app","bundle_id":"com.google.Chrome"}"#: .focusApp(
                bundleID: "com.google.Chrome",
                appName: nil,
                windowTitle: nil
            ),
            #"{"op":"visual_click","x":0.5,"y":0.25}"#: .visualClick(x: 0.5, y: 0.25),
            #"{"op":"open_app","name":"Microsoft Edge"}"#: .openApp(name: "Microsoft Edge"),
            #"{"op":"open_url","url":"https://www.deepseek.com"}"#: .openUrl(url: "https://www.deepseek.com"),
            #"{"op":"spotlight_launch","query":"季度报告"}"#: .spotlightLaunch(query: "季度报告"),
            #"{"op":"adjust_volume","direction":"up"}"#: .adjustVolume(operation: .up),
            #"{"op":"adjust_volume","direction":"unmute"}"#: .adjustVolume(operation: .unmute),
            #"{"op":"draw_circle","id":5,"color":"red","label":"重点"}"#: .drawCircle(
                id: 5, x: nil, y: nil, width: nil, height: nil, color: "red", label: "重点"
            ),
            #"{"op":"draw_arrow","from_x":0.2,"from_y":0.2,"to_x":0.6,"to_y":0.5,"color":"blue","label":"看这里"}"#: .drawArrow(
                fromX: 0.2, fromY: 0.2, toX: 0.6, toY: 0.5, color: "blue", label: "看这里"
            ),
            #"{"op":"draw_shape","shape":"8","x":0.5,"y":0.5,"size":100,"color":"orange"}"#: .drawShape(
                shape: "8", x: 0.5, y: 0.5, size: 100, color: "orange", label: nil
            ),
            #"{"op":"draw_stroke","points":[[0.1,0.2],[0.3,0.4],[0.5,0.2]],"color":"green"}"#: .drawStroke(
                points: [ActionPoint(x: 0.1, y: 0.2), ActionPoint(x: 0.3, y: 0.4), ActionPoint(x: 0.5, y: 0.2)],
                color: "green", width: nil, label: nil
            ),
            #"{"op":"clear_ink"}"#: .clearInk,
            #"{"op":"drag_path","points":[[0.2,0.3],[0.5,0.6]],"duration_ms":180}"#: .dragPath(
                points: [ActionPoint(x: 0.2, y: 0.3), ActionPoint(x: 0.5, y: 0.6)],
                durationMs: 180
            ),
            #"{"op":"yield"}"#: .yield,
            #"{"op":"finish"}"#: .finish,
        ]

        for (json, expected) in samples {
            let data = try TestReporter.require(json.data(using: .utf8))
            let decoded = try JSONDecoder().decode(AgentAction.self, from: data)
            try TestReporter.expectEqual(decoded, expected, json)
        }
    }

    await reporter.test("AgentAction 编解码往返") {
        let action = AgentAction.drawHint(id: 7, x: nil, y: nil, label: "在这里")
        let data = try JSONEncoder().encode(action)
        let decoded = try JSONDecoder().decode(AgentAction.self, from: data)
        try TestReporter.expectEqual(decoded, action)
    }

    await reporter.test("NDJSON 解析器清洗围栏并跳过闲聊") {
        try TestReporter.expect(ActionStreamParser.parse(line: "```json") == nil)
        let action = ActionStreamParser.parse(line: #"{"op":"yield"}"#)
        try TestReporter.expectEqual(try action?.get(), .yield)
        try TestReporter.expect(ActionStreamParser.parse(line: "好的，我来帮你。") == nil)
        try TestReporter.expect(ActionStreamParser.parse(line: "```") == nil)
    }

    await reporter.test("未知动作返回明确错误") {
        let data = try TestReporter.require(#"{"op":"teleport","id":1}"#.data(using: .utf8))
        try TestReporter.expectThrows(AgentActionParseError.unknownOperation("teleport")) {
            _ = try JSONDecoder().decode(AgentAction.self, from: data)
        }
    }

    await reporter.test("Token 计价公式") {
        let usage = TokenUsage(promptTokens: 1_000_000, cacheHitTokens: 500_000, completionTokens: 100_000)
        let cost = PricingConfig.default.cost(for: usage)
        try TestReporter.expectNear(cost, 0.27 * 0.5 + 0.07 * 0.5 + 1.10 * 0.1, tolerance: 0.000_001)
        try TestReporter.expectNear(usage.cacheHitRate, 0.5)
    }
}
