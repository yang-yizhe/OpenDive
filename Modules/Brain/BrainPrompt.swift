import CoreGraphics
import Foundation

public enum BrainError: Error, LocalizedError, Equatable, Sendable {
    case missingSystemPrompt
    case invalidRequest(String)
    case invalidResponse(String)
    case httpError(statusCode: Int, message: String)
    case serverError(String)

    public var errorDescription: String? {
        switch self {
        case .missingSystemPrompt:
            return "缺少 system_prompt.txt 资源，无法构造推理请求。"
        case .invalidRequest(let detail):
            return "无法构造推理请求：\(detail)"
        case .invalidResponse(let detail):
            return "模型响应格式异常：\(detail)"
        case .httpError(let statusCode, let message):
            switch statusCode {
            case 401, 403:
                return "认证失败（HTTP \(statusCode)）：\(message)"
            case 404:
                return "端点不存在（HTTP 404）：\(message)"
            case 429:
                return "请求过于频繁或额度不足（HTTP 429）：\(message)"
            default:
                return "服务端错误（HTTP \(statusCode)）：\(message)"
            }
        case .serverError(let message):
            return "模型服务返回错误：\(message)"
        }
    }
}

public enum BrainPrompt {
    /// Fixed prefix locked at the front of every request so Prompt Caching can
    /// hit 100%. Never interpolate dates, window titles or user text here.
    public static func loadSystemPrompt() throws -> String {
        #if SWIFT_PACKAGE
        let resourceBundle = Bundle.module
        #else
        let resourceBundle = Bundle.main
        #endif
        let url = resourceBundle.url(
            forResource: "system_prompt",
            withExtension: "txt",
            subdirectory: "Prompts"
        ) ?? resourceBundle.url(forResource: "system_prompt", withExtension: "txt")
        guard let url else {
            throw BrainError.missingSystemPrompt
        }
        let prompt = try String(contentsOf: url, encoding: .utf8)
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BrainError.missingSystemPrompt
        }
        return prompt
    }

    /// Builds the dynamic (cache-tail) user message.
    public static func userMessage(
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord],
        replyLanguage: AssistantReplyLanguage = .automatic,
        taskContext: TaskPromptContext? = nil,
        conversation: [ConversationTurn] = []
    ) -> String {
        var sections: [String] = []
        sections.append("[User intent]\n\(intent)")
        sections.append("[Reply language]\n\(replyLanguage.promptInstruction(forIntent: intent))")

        if perception.status != .ok || perception.privacyBlocked {
            sections.append("[Perception status]\n\(perception.status.rawValue)")
        } else {
            let viewport = "\(Int(perception.viewportSize.width.rounded()))x\(Int(perception.viewportSize.height.rounded()))"
            var appLine = "[Active app] \(perception.appName) (\(perception.bundleID))"
                + " | Window: \(perception.windowTitle.isEmpty ? "(untitled)" : perception.windowTitle)"
                + " | Viewport: \(viewport)"
            let frame = perception.windowFrame
            if frame.width > 0, frame.height > 0 {
                appLine += " | WindowFrame: (\(Int(frame.minX.rounded())), \(Int(frame.minY.rounded())), "
                    + "\(Int(frame.width.rounded()))x\(Int(frame.height.rounded())))"
            }
            sections.append(appLine)
            sections.append("[Visible controls]\n\(visibleControlsText(perception))")
            sections.append("[Perception diff — highlight only]\n\(perception.diffText)")
        }

        if let taskContext {
            var taskLines: [String] = [
                "[Task]",
                "mode: \(taskContext.mode.rawValue)",
                "goal: \(taskContext.goal)",
                "next_step: \(taskContext.step)",
            ]
            if let stopCondition = taskContext.stopCondition, !stopCondition.isEmpty {
                taskLines.append("stop_condition: \(stopCondition)")
            }
            if let steering = taskContext.steering, !steering.isEmpty {
                taskLines.append("steering (apply from this round): \(steering)")
            }
            if !taskContext.milestones.isEmpty {
                taskLines.append("recent_milestones:")
                taskLines.append(contentsOf: taskContext.milestones.map { "  - \($0)" })
            }
            if let verification = taskContext.lastVerification, !verification.isEmpty {
                taskLines.append("last_verification: \(verification)")
            }
            taskLines.append("consecutive_no_change: \(taskContext.consecutiveNoChange)")
            taskLines.append("consecutive_failures: \(taskContext.consecutiveFailures)")
            if let hint = taskContext.strategyHint, !hint.isEmpty {
                taskLines.append("strategy_hint: \(hint)")
            }
            sections.append(taskLines.joined(separator: "\n"))
        }

        if !conversation.isEmpty {
            var memoryLines = ["[Conversation memory — visible replies only]"]
            for turn in conversation.suffix(4) {
                memoryLines.append("- user: \(turn.user)")
                if !turn.assistant.isEmpty {
                    memoryLines.append("  assistant: \(turn.assistant)")
                }
            }
            sections.append(memoryLines.joined(separator: "\n"))
        }

        let recent = history.suffix(12)
        if !recent.isEmpty {
            var lines = ["[Recent actions]"]
            for record in recent {
                lines.append(
                    "- \(record.action.shortDescription) => "
                        + "\(record.success ? "ok" : "failed"): \(record.outcome)"
                )
            }
            sections.append(lines.joined(separator: "\n"))
        }

        if let annotationSummary = perception.userAnnotationSummary, !annotationSummary.isEmpty {
            sections.append("[User screen annotation]\n\(annotationSummary)")
        }

        if perception.screenshotJPEG != nil, !perception.privacyBlocked {
            sections.append(
                "[Screenshot]\nNumbered Set-of-Mark boxes are drawn on the current window. "
                    + "Box numbers equal the #ids in [Visible controls] (cyan = AX, yellow = OCR). "
                    + "If the user drew ink on screen, those strokes are also composited onto the image. "
                    + "Prefer click(id) for a numbered target, or find(query) for a semantic target. "
                    + "Use visual_click with normalized x/y in 0...1 only on a pure canvas region "
                    + "where there is no AX or OCR target. A screenshot is included only in this latest request."
            )
        } else if perception.status == .ok {
            let forceNote = perception.isVisualContext
                ? "Visual context detected, but a screenshot could not be attached. Do not guess pixel positions; use AX ids or request inspect_screen."
                : "If visual detail is required, emit inspect_screen."
            sections.append(
                "[Screenshot] None attached. Prefer AX/OCR ids. \(forceNote)"
            )
        }

        return sections.joined(separator: "\n\n")
    }

    private static let maxPromptControls = 120

    private static func visibleControlsText(_ perception: PerceptionPayload) -> String {
        let nodes = perception.interactiveNodes
        guard !nodes.isEmpty else {
            return "(no AX or OCR targets on screen; pure canvas regions may use visual_click with normalized x/y)"
        }
        let selected: [AXElementSnapshot]
        if nodes.count <= maxPromptControls {
            selected = nodes
        } else {
            // Prefer labeled controls and OCR targets so dense web pages do not
            // inflate prompt token count and prefill latency.
            let labeled = nodes.filter {
                !$0.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !$0.identifier.isEmpty
                    || $0.role == "OCR"
            }
            if labeled.count >= maxPromptControls {
                selected = Array(labeled.prefix(maxPromptControls))
            } else {
                let pickedIDs = Set(labeled.map { $0.id })
                let extras = nodes.filter { !pickedIDs.contains($0.id) }
                    .prefix(maxPromptControls - labeled.count)
                selected = (labeled + extras).sorted { $0.id < $1.id }
            }
        }
        var lines = selected.map { $0.promptLine() }
        if nodes.count > selected.count {
            lines.append("... (\(nodes.count - selected.count) unlabeled controls omitted; use find/inspect_screen if needed)")
        }
        return lines.joined(separator: "\n")
    }
}

public enum DeepSeekRequestBuilder {
    public static func makeRequestBody(
        configuration: BrainConfiguration,
        systemPrompt: String,
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord],
        taskContext: TaskPromptContext? = nil,
        conversation: [ConversationTurn] = [],
        reasoningModeOverride: ReasoningMode? = nil
    ) throws -> Data {
        let userText = BrainPrompt.userMessage(
            intent: intent,
            perception: perception,
            history: history,
            replyLanguage: configuration.replyLanguage,
            taskContext: taskContext,
            conversation: conversation
        )
        let userContent: Any
        if let jpeg = perception.screenshotJPEG, !perception.privacyBlocked {
            let dataURL = "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
            userContent = [
                ["type": "text", "text": userText],
                ["type": "image_url", "image_url": ["url": dataURL]],
            ] as [[String: Any]]
        } else {
            userContent = userText
        }

        let messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt],
            ["role": "user", "content": userContent],
        ]
        let reasoningMode = reasoningModeOverride ?? configuration.reasoningMode
        var body: [String: Any] = [
            "model": configuration.modelID,
            "messages": messages,
            "stream": true,
            "temperature": 0,
            "max_tokens": reasoningMode == .fast ? 384 : 768,
        ]
        if configuration.preset != .custom {
            body["stream_options"] = ["include_usage": true]
        }
        switch configuration.preset {
        case .deepSeekOfficial:
            if reasoningMode == .fast {
                body["thinking"] = ["type": "disabled"]
            } else {
                // Explicit low effort prevents DeepSeek Flash from defaulting to
                // high-effort multi-second reasoning chains on desktop steps.
                body["thinking"] = ["type": "enabled"]
                body["reasoning_effort"] = "low"
            }
        case .openRouter, .custom:
            body["reasoning_effort"] = reasoningMode == .fast ? "none" : "low"
        }
        do {
            return try JSONSerialization.data(withJSONObject: body)
        } catch {
            throw BrainError.invalidRequest(error.localizedDescription)
        }
    }

    public static func makeRequest(
        configuration: BrainConfiguration,
        systemPrompt: String,
        intent: String,
        perception: PerceptionPayload,
        history: [ActionRecord],
        taskContext: TaskPromptContext? = nil,
        conversation: [ConversationTurn] = [],
        reasoningModeOverride: ReasoningMode? = nil
    ) throws -> URLRequest {
        let validated = try configuration.validated()
        let url = try BrainEndpoint.chatCompletionsURL(baseURL: validated.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let apiKey = validated.apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        if validated.preset == .openRouter {
            request.setValue("OpenDive", forHTTPHeaderField: "X-Title")
        }
        request.httpBody = try makeRequestBody(
            configuration: validated,
            systemPrompt: systemPrompt,
            intent: intent,
            perception: perception,
            history: history,
            taskContext: taskContext,
            conversation: conversation,
            reasoningModeOverride: reasoningModeOverride
        )
        return request
    }
}
