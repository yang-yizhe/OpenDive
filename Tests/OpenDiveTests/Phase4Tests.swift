import CoreGraphics
import Foundation
@testable import OpenDiveKit

private final class RequestCaptureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: MockHTTPRequest?

    func set(_ request: MockHTTPRequest) {
        lock.lock()
        stored = request
        lock.unlock()
    }

    var request: MockHTTPRequest? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

private func sseData(_ object: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: object),
          let text = String(data: data, encoding: .utf8)
    else {
        return "data: {}\n\n"
    }
    return "data: \(text)\n\n"
}

private func contentChunk(_ content: String) -> String {
    sseData([
        "choices": [
            ["delta": ["content": content]],
        ],
    ])
}

private func testPerception(
    diffText: String = "#2 [Button] \"Go\" (10, 10, 80x30)",
    screenshotJPEG: Data? = nil
) -> PerceptionPayload {
    PerceptionPayload(
        status: .ok,
        appName: "Finder",
        bundleID: "com.apple.finder",
        windowTitle: "Test",
        viewportSize: CGSize(width: 1440, height: 900),
        windowFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        diffText: diffText,
        nodeMap: [:],
        nodeCount: 1,
        screenshotJPEG: screenshotJPEG,
        screenshotReason: screenshotJPEG == nil ? nil : "model_request",
        privacyBlocked: false,
        capturedAt: Date(),
        isFullSnapshot: true
    )
}

@MainActor
func runPhase4Tests(reporter: TestReporter) async {
    await reporter.test("System Prompt 资源可加载且锁定前缀无动态占位符") {
        let prompt = try BrainPrompt.loadSystemPrompt()
        try TestReporter.expect(prompt.contains("NDJSON"))
        try TestReporter.expect(prompt.contains(#"{"op":"yield"}"#))
        try TestReporter.expect(prompt.contains(#"{"op":"finish"}"#))
        try TestReporter.expect(prompt.contains("inspect_screen"))
        try TestReporter.expect(prompt.contains("字幕气泡"))
        try TestReporter.expect(prompt.contains("speak"))
        try TestReporter.expect(!prompt.contains("{{"))
        let again = try BrainPrompt.loadSystemPrompt()
        try TestReporter.expectEqual(again, prompt)
    }

    await reporter.test("请求构造：system 前缀固定、动态上下文尾部追加、截图走 image_url") {
        let prompt = try BrainPrompt.loadSystemPrompt()
        let config = BrainConfiguration(
            preset: .openRouter,
            baseURL: "https://openrouter.ai/api/v1",
            modelID: "test-model",
            apiKey: "sk-test"
        )
        let history = [
            ActionRecord(
                intent: "测试",
                action: .click(id: 3, x: nil, y: nil),
                outcome: "click #3 via AXPress",
                success: true
            ),
        ]
        let request = try DeepSeekRequestBuilder.makeRequest(
            configuration: config,
            systemPrompt: prompt,
            intent: "点一下 Go 按钮",
            perception: testPerception(),
            history: history
        )
        try TestReporter.expectEqual(
            request.url?.absoluteString,
            "https://openrouter.ai/api/v1/chat/completions"
        )
        try TestReporter.expectEqual(
            request.value(forHTTPHeaderField: "Authorization"),
            "Bearer sk-test"
        )
        try TestReporter.expectEqual(request.value(forHTTPHeaderField: "X-Title"), "OpenDive")
        let body = try TestReporter.require(request.httpBody)
        let json = try TestReporter.require(
            try JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        let messages = try TestReporter.require(json["messages"] as? [[String: Any]])
        try TestReporter.expectEqual(messages.count, 2)
        try TestReporter.expectEqual(messages[0]["role"] as? String, "system")
        try TestReporter.expectEqual(messages[0]["content"] as? String, prompt)
        try TestReporter.expectEqual(messages[1]["role"] as? String, "user")
        let userText = try TestReporter.require(messages[1]["content"] as? String)
        try TestReporter.expect(userText.contains("点一下 Go 按钮"))
        try TestReporter.expect(userText.contains("Perception diff"))
        try TestReporter.expect(userText.contains("#2 [Button] \"Go\""))
        try TestReporter.expect(userText.contains("Recent actions"))
        try TestReporter.expect(userText.contains("click #3 via AXPress"))
        try TestReporter.expect(userText.contains("WindowFrame: (0, 0, 1440x900)"))
        try TestReporter.expect(userText.contains("[Reply language]"))
        try TestReporter.expect(userText.contains("Simplified Chinese"))
        try TestReporter.expectEqual(json["stream"] as? Bool, true)
        try TestReporter.expectEqual(json["model"] as? String, "test-model")
        try TestReporter.expectEqual(json["max_tokens"] as? Int, 1024)
        try TestReporter.expect(json["stream_options"] != nil)

        // A different intent/perception must not change the fixed system prefix.
        let second = try DeepSeekRequestBuilder.makeRequest(
            configuration: config,
            systemPrompt: prompt,
            intent: "另一个完全不同的意图",
            perception: testPerception(diffText: "#9 [Link] \"Docs\" (1, 2, 30x10)"),
            history: []
        )
        let secondJSON = try TestReporter.require(
            try JSONSerialization.jsonObject(with: TestReporter.require(second.httpBody)) as? [String: Any]
        )
        let secondMessages = try TestReporter.require(secondJSON["messages"] as? [[String: Any]])
        try TestReporter.expectEqual(secondMessages[0]["content"] as? String, prompt)

        let withImage = try DeepSeekRequestBuilder.makeRequest(
            configuration: config,
            systemPrompt: prompt,
            intent: "看看画面",
            perception: testPerception(screenshotJPEG: Data([1, 2, 3])),
            history: []
        )
        let imageJSON = try TestReporter.require(
            try JSONSerialization.jsonObject(with: TestReporter.require(withImage.httpBody)) as? [String: Any]
        )
        let imageMessages = try TestReporter.require(imageJSON["messages"] as? [[String: Any]])
        let parts = try TestReporter.require(imageMessages[1]["content"] as? [[String: Any]])
        try TestReporter.expectEqual(parts.count, 2)
        try TestReporter.expectEqual(parts[0]["type"] as? String, "text")
        try TestReporter.expectEqual(parts[1]["type"] as? String, "image_url")
        let imageURL = try TestReporter.require(parts[1]["image_url"] as? [String: Any])
        let url = try TestReporter.require(imageURL["url"] as? String)
        try TestReporter.expect(url.hasPrefix("data:image/jpeg;base64,AQID"))

        let englishConfig = BrainConfiguration(
            preset: .openRouter,
            baseURL: "https://openrouter.ai/api/v1",
            modelID: "test-model",
            apiKey: "sk-test",
            replyLanguage: .english
        )
        let englishRequest = try DeepSeekRequestBuilder.makeRequest(
            configuration: englishConfig,
            systemPrompt: prompt,
            intent: "What can you see?",
            perception: testPerception(),
            history: []
        )
        let englishJSON = try TestReporter.require(
            try JSONSerialization.jsonObject(with: TestReporter.require(englishRequest.httpBody)) as? [String: Any]
        )
        let englishMessages = try TestReporter.require(englishJSON["messages"] as? [[String: Any]])
        let englishUserText = try TestReporter.require(englishMessages[1]["content"] as? String)
        try TestReporter.expect(englishUserText.contains("Reply in English."))

        let autoEnglish = AssistantReplyLanguage.automatic.promptInstruction(forIntent: "What can you see?")
        try TestReporter.expect(autoEnglish.contains("English"))
        let autoChinese = AssistantReplyLanguage.automatic.promptInstruction(forIntent: "你能看到什么？")
        try TestReporter.expect(autoChinese.contains("Simplified Chinese"))
    }

    await reporter.test("完整交互摘要、任务上下文与可见对话记忆进入动态尾部") {
        let prompt = try BrainPrompt.loadSystemPrompt()
        let config = BrainConfiguration(
            preset: .openRouter,
            baseURL: "https://openrouter.ai/api/v1",
            modelID: "test-model",
            apiKey: "sk-test"
        )
        let save = AXElementSnapshot(
            id: 11,
            role: "Button",
            title: "保存",
            frame: CGRect(x: 100, y: 100, width: 80, height: 30)
        )
        let cancel = AXElementSnapshot(
            id: 12,
            role: "Button",
            title: "取消",
            frame: CGRect(x: 200, y: 100, width: 80, height: 30)
        )
        let map = [11: save, 12: cancel]
        let perception = PerceptionPayload(
            status: .ok,
            appName: "Finder",
            bundleID: "com.apple.finder",
            windowTitle: "Test",
            viewportSize: CGSize(width: 1000, height: 700),
            windowFrame: CGRect(x: 0, y: 0, width: 1000, height: 700),
            diffText: "MODIFIED #12 [Button] \"取消\" (200, 100, 80x30)",
            nodeMap: map,
            nodeCount: 2,
            capturedAt: Date(),
            isFullSnapshot: false,
            isVisualContext: true
        )
        let task = TaskPromptContext(
            goal: "一直玩 2048 到我说停",
            mode: .continuous,
            step: 4,
            stopCondition: "用户说停",
            steering: "往左一步",
            milestones: ["已执行：按下方向键 left"],
            lastVerification: "界面已变化",
            consecutiveNoChange: 0,
            consecutiveFailures: 0,
            strategyHint: "不要重复失败动作"
        )
        let request = try DeepSeekRequestBuilder.makeRequest(
            configuration: config,
            systemPrompt: prompt,
            intent: "一直玩 2048 到我说停",
            perception: perception,
            history: [],
            taskContext: task,
            conversation: [
                ConversationTurn(user: "打开游戏", assistant: "已经打开 2048。"),
                ConversationTurn(user: "继续", assistant: "好的。"),
            ]
        )
        let json = try TestReporter.require(
            try JSONSerialization.jsonObject(with: TestReporter.require(request.httpBody)) as? [String: Any]
        )
        let messages = try TestReporter.require(json["messages"] as? [[String: Any]])
        let userText = try TestReporter.require(messages[1]["content"] as? String)
        try TestReporter.expect(userText.contains("[Visible controls]"))
        try TestReporter.expect(userText.contains("保存"))
        try TestReporter.expect(userText.contains("取消"))
        try TestReporter.expect(userText.contains("[Task]"))
        try TestReporter.expect(userText.contains("goal: 一直玩 2048 到我说停"))
        try TestReporter.expect(userText.contains("steering (apply from this round): 往左一步"))
        try TestReporter.expect(userText.contains("[Conversation memory"))
        try TestReporter.expect(userText.contains("assistant: 已经打开 2048。"))
        try TestReporter.expect(userText.contains("strategy_hint"))
        // The system prefix must remain byte-identical.
        try TestReporter.expectEqual(messages[0]["content"] as? String, prompt)
    }

    await reporter.test("响应速度：极速直出关闭思考，标准/卡住升档开启思考") {
        let prompt = try BrainPrompt.loadSystemPrompt()
        let deepSeekFast = BrainConfiguration(
            preset: .deepSeekOfficial,
            baseURL: "https://api.deepseek.com/v1",
            modelID: "deepseek-v4.1-flash-1214",
            apiKey: "sk-test"
        )
        let fastBody = try JSONSerialization.jsonObject(
            with: TestReporter.require(
                DeepSeekRequestBuilder.makeRequestBody(
                    configuration: deepSeekFast,
                    systemPrompt: prompt,
                    intent: "打开 Edge",
                    perception: testPerception(),
                    history: []
                )
            )
        ) as? [String: Any]
        let fastThinking = try TestReporter.require(fastBody?["thinking"] as? [String: Any])
        try TestReporter.expectEqual(fastThinking["type"] as? String, "disabled")

        var deepSeekStandard = deepSeekFast
        deepSeekStandard.reasoningMode = .standard
        let standardBody = try JSONSerialization.jsonObject(
            with: TestReporter.require(
                DeepSeekRequestBuilder.makeRequestBody(
                    configuration: deepSeekStandard,
                    systemPrompt: prompt,
                    intent: "复杂任务",
                    perception: testPerception(),
                    history: []
                )
            )
        ) as? [String: Any]
        let standardThinking = try TestReporter.require(standardBody?["thinking"] as? [String: Any])
        try TestReporter.expectEqual(standardThinking["type"] as? String, "enabled")

        // A stuck task can temporarily override the global fast setting.
        let overrideBody = try JSONSerialization.jsonObject(
            with: TestReporter.require(
                DeepSeekRequestBuilder.makeRequestBody(
                    configuration: deepSeekFast,
                    systemPrompt: prompt,
                    intent: "卡住的任务",
                    perception: testPerception(),
                    history: [],
                    reasoningModeOverride: .standard
                )
            )
        ) as? [String: Any]
        let overrideThinking = try TestReporter.require(overrideBody?["thinking"] as? [String: Any])
        try TestReporter.expectEqual(overrideThinking["type"] as? String, "enabled")

        let openRouter = BrainConfiguration(
            preset: .openRouter,
            baseURL: "https://openrouter.ai/api/v1",
            modelID: "test-model",
            apiKey: "sk-test"
        )
        let openRouterBody = try JSONSerialization.jsonObject(
            with: TestReporter.require(
                DeepSeekRequestBuilder.makeRequestBody(
                    configuration: openRouter,
                    systemPrompt: prompt,
                    intent: "打开 Edge",
                    perception: testPerception(),
                    history: []
                )
            )
        ) as? [String: Any]
        try TestReporter.expectEqual(openRouterBody?["reasoning_effort"] as? String, "low")
    }

    await reporter.test("流式 brain：边收边解析 NDJSON、清洗围栏/闲聊、TTFT 与 token 账本") {
        let capture = RequestCaptureBox()
        let server = try MockHTTPServer { request in
            capture.set(request)
            return .sse(
                [
                    contentChunk("```json\n{\"op\":\"click\",\"id\":2}\n提示：马上继续\n{\"op\":\"type\",\"text\":\"你"),
                    contentChunk("好\",\"submit\":true}\n"),
                    sseData([
                        "choices": [],
                        "usage": [
                            "prompt_tokens": 100,
                            "prompt_cache_hit_tokens": 80,
                            "completion_tokens": 20,
                        ],
                    ]),
                    "data: [DONE]\n\n",
                ],
                delayMilliseconds: 110
            )
        }
        defer { server.stop() }
        let config = BrainConfiguration(
            preset: .openRouter,
            baseURL: server.baseURL + "/v1",
            modelID: "mock-model",
            apiKey: "sk-test"
        )
        let telemetry = TelemetryTracker(pricing: .default)
        let recordID = await telemetry.begin(intent: "测试流式", model: "mock-model", provider: "openrouter")
        let brain = try DeepSeekStreamBrain(
            configurationProvider: { config },
            telemetry: telemetry
        )
        let clock = ContinuousClock()
        let start = clock.now
        var actions: [AgentAction] = []
        var firstActionAt: ContinuousClock.Instant?
        for try await action in brain.streamActions(
            intent: "点击 Go 并输入你好",
            perception: testPerception(),
            history: [],
            telemetryRecordID: recordID
        ) {
            if firstActionAt == nil {
                firstActionAt = clock.now
            }
            actions.append(action)
        }
        let finishedAt = clock.now
        try TestReporter.expectEqual(
            actions,
            [.click(id: 2, x: nil, y: nil), .type(text: "你好", submit: true)]
        )
        let first = try TestReporter.require(firstActionAt)
        let firstLatency = start.duration(to: first)
        let tailDuration = first.duration(to: finishedAt)
        try TestReporter.expect(firstLatency < .milliseconds(1200), "首动作延迟 \(firstLatency)")
        try TestReporter.expect(
            tailDuration >= .milliseconds(150),
            "首动作未在流结束前提前产出，tail=\(tailDuration)"
        )

        let maybeRecord = await telemetry.record(for: recordID)
        let record = try TestReporter.require(maybeRecord)
        let ttft = try TestReporter.require(record.t3ms, "TTFT 未记录")
        try TestReporter.expect(ttft > 0 && ttft < 1200, "TTFT=\(ttft)")
        let usage = try TestReporter.require(record.usage)
        try TestReporter.expectEqual(usage.promptTokens, 100)
        try TestReporter.expectEqual(usage.cacheHitTokens, 80)
        try TestReporter.expectEqual(usage.completionTokens, 20)
        try TestReporter.expectNear(usage.cacheHitRate, 0.8)
        let recordedCost = try TestReporter.require(record.costUSD)
        try TestReporter.expectNear(recordedCost, PricingConfig.default.cost(for: usage), tolerance: 1e-9)

        let captured = try TestReporter.require(capture.request)
        try TestReporter.expect(captured.path.hasSuffix("/v1/chat/completions"))
        try TestReporter.expectEqual(captured.headers["authorization"], "Bearer sk-test")
        let requestJSON = captured.jsonBody
        let messages = try TestReporter.require(requestJSON["messages"] as? [[String: Any]])
        let system = try TestReporter.require(messages[0]["content"] as? String)
        try TestReporter.expectEqual(system, brain.systemPrompt)
        let user = try TestReporter.require(messages[1]["content"] as? String)
        try TestReporter.expect(user.contains("测试流式") == false)
        try TestReporter.expect(user.contains("点击 Go 并输入你好"))
    }

    await reporter.test("流式 brain：HTTP 401 返回明确错误") {
        let server = try MockHTTPServer { _ in
            .json(#"{"error":{"message":"Invalid API key provided"}}"#, statusCode: 401)
        }
        defer { server.stop() }
        let config = BrainConfiguration(
            preset: .openRouter,
            baseURL: server.baseURL + "/v1",
            modelID: "mock-model",
            apiKey: "sk-wrong"
        )
        let brain = try DeepSeekStreamBrain(configurationProvider: { config })
        do {
            for try await _ in brain.streamActions(
                intent: "测试",
                perception: testPerception(),
                history: []
            ) {}
            throw TestFailure(message: "expected HTTP error", file: #filePath, line: #line)
        } catch let error as BrainError {
            try TestReporter.expectEqual(
                error,
                .httpError(statusCode: 401, message: "Invalid API key provided")
            )
            try TestReporter.expect(error.localizedDescription.contains("认证失败"))
            try TestReporter.expect(error.localizedDescription.contains("Invalid API key provided"))
        }
    }

    await reporter.test("流式 brain：取消消费 Task 会立即中断网络流且不泄漏后续动作") {
        let server = try MockHTTPServer { _ in
            let chunks = (0..<10).map { index in
                contentChunk("{\"op\":\"speak\",\"text\":\"step\(index)\"}\n")
            } + ["data: [DONE]\n\n"]
            return .sse(chunks, delayMilliseconds: 100)
        }
        defer { server.stop() }
        let config = BrainConfiguration(
            preset: .openRouter,
            baseURL: server.baseURL + "/v1",
            modelID: "mock-model",
            apiKey: "sk-test"
        )
        let brain = try DeepSeekStreamBrain(configurationProvider: { config })
        let received = ReceiveBox()
        let consumer = Task { @MainActor in
            do {
                for try await action in brain.streamActions(
                    intent: "一直说话",
                    perception: testPerception(),
                    history: []
                ) {
                    received.append(action)
                }
            } catch {
                // Expected on cancellation.
            }
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while received.actions.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        try TestReporter.expect(!received.actions.isEmpty, "未收到首个动作")
        let cancelStart = ContinuousClock.now
        consumer.cancel()
        _ = await consumer.value
        let cancelDuration = cancelStart.duration(to: ContinuousClock.now)
        try TestReporter.expect(cancelDuration < .milliseconds(500), "取消耗时 \(cancelDuration)")
        try? await Task.sleep(for: .milliseconds(250))
        try TestReporter.expectEqual(
            received.actions,
            [.speak(text: "step0")]
        )
    }

    await reporter.test("ScriptedStreamBrain 按顺序流式产出，可取消") {
        let brain = ScriptedStreamBrain(
            actions: [.click(id: 1, x: nil, y: nil), .finish],
            chunkDelayMilliseconds: 5
        )
        var actions: [AgentAction] = []
        for try await action in brain.streamActions(
            intent: "测试",
            perception: testPerception(),
            history: []
        ) {
            actions.append(action)
        }
        try TestReporter.expectEqual(actions, [.click(id: 1, x: nil, y: nil), .finish])
    }
}

@MainActor
private final class ReceiveBox {
    private(set) var actions: [AgentAction] = []

    func append(_ action: AgentAction) {
        actions.append(action)
    }
}
