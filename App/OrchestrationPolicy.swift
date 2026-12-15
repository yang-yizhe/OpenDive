import Foundation

public struct BrainMetadata: Sendable, Equatable {
    public let provider: String
    public let model: String

    public init(provider: String, model: String) {
        self.provider = provider
        self.model = model
    }
}

public enum SpeculationPolicy {
    public static func normalize(_ text: String) -> String {
        text.lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }

    /// True when a partial transcript is substantive enough to pre-start the
    /// cloud brain before the user finishes speaking.
    public static func isActionable(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return false }
        let normalized = normalize(trimmed)
        if normalized.count >= 8 { return true }
        let cues = [
            "打开", "点击", "搜索", "输入", "关闭", "切换", "新建", "删除",
            "滚动", "复制", "粘贴", "前往", "查找", "帮", "把", "告诉", "停",
            "取消", "确认", "选择", "看", "open", "click", "search", "type",
            "close", "switch", "find", "help", "show", "scroll", "copy",
            "paste", "select", "stop", "cancel", "tell",
        ]
        let lower = trimmed.lowercased()
        return cues.contains { lower.contains($0) }
    }

    /// Significant change means the speculative request should be cancelled
    /// and re-issued with the corrected transcript.
    public static func isSignificantChange(from previous: String, to current: String) -> Bool {
        let a = normalize(previous)
        let b = normalize(current)
        if a == b { return false }
        if a.isEmpty || b.isEmpty { return true }
        if b.hasPrefix(a) || a.hasPrefix(b) {
            return abs(b.count - a.count) >= 4
        }
        return similarity(a, b) < 0.9
    }

    private static func similarity(_ a: String, _ b: String) -> Double {
        let left = Array(a)
        let right = Array(b)
        guard !left.isEmpty || !right.isEmpty else { return 1 }
        var previousRow = Array(0...right.count)
        var currentRow = [Int](repeating: 0, count: right.count + 1)
        for i in 1...left.count {
            currentRow[0] = i
            for j in 1...right.count {
                let cost = left[i - 1] == right[j - 1] ? 0 : 1
                currentRow[j] = min(
                    previousRow[j] + 1,
                    currentRow[j - 1] + 1,
                    previousRow[j - 1] + cost
                )
            }
            swap(&previousRow, &currentRow)
        }
        let distance = previousRow[right.count]
        return 1 - Double(distance) / Double(max(left.count, right.count))
    }
}

/// Routing rules for the new persistent task loop.
public enum TaskIntentPolicy {
    public static func mode(for intent: String) -> TaskExecutionMode {
        let lower = intent.lowercased()
        let continuousCues = [
            "一直", "持续", "直到我", "玩到我说停", "不要停", "别停", "不停地",
            "keep going", "keep playing", "until i say stop", "until i tell you to stop",
            "play until", "don't stop", "do not stop",
        ]
        if continuousCues.contains(where: { lower.contains($0) }) { return .continuous }
        return TaskComplexityPolicy.requiresMultiStep(intent) ? .continuous : .single
    }

    public static func stopCondition(for mode: TaskExecutionMode) -> String? {
        guard mode == .continuous else { return nil }
        return "用户说 停/停止/暂停/stop、点击停止按钮、双击 Esc、模型 finish、或达到安全预算"
    }
}


/// Lightweight, deterministic heuristics for when a request needs multiple
/// cloud rounds (and therefore temporary reasoning). Keep this conservative:
/// single clicks, navigation and app launches must not become "continuous".
public enum TaskComplexityPolicy {
    private static let multiStepCues = [
        "然后", "接着", "之后", "再把", "并把", "并且", "并打开", "并点击", "并输入",
        "并关闭", "并切换", "并搜索", "并保存", "并发送", "并新建", "并删除",
        "并移动", "并滚动", "并整理", "先打开", "先点击", "先进入", "再打开", "再点击", "再输入",
        "再关闭", "再切换", "最后", "整理", "导入", "导出", "复制到", "粘贴到",
        "移动到", "保存到", "下载到", "发送到", "发送给", "分享到", "填写", "提交表单",
        "登录", "注册", "批量", "依次", "逐个", "跨应用", "整理到", "从…到",
        "到底部", "到顶部", "到底", "到顶", "所有", "全部", "几页", "多页", "反复", "多次",
    ]
    private static let actionVerbs = [
        "打开", "点击", "输入", "搜索", "切换", "关闭", "复制", "粘贴", "整理",
        "导出", "导入", "保存", "发送", "填写", "登录", "下载", "新建", "删除",
        "移动", "滚动", "提交", "打开", "切换",
    ]

    public static func requiresMultiStep(_ goal: String) -> Bool {
        let normalized = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }
        if multiStepCues.contains(where: { normalized.contains($0) }) { return true }
        if normalized.contains("从") && normalized.contains("到") { return true }
        if normalized.count >= 32 {
            let verbs = actionVerbs.filter { normalized.contains($0) }
            if verbs.count >= 2 { return true }
        }
        if normalized.count >= 24 && (normalized.contains("备忘录") || normalized.contains("邮件")
            || normalized.contains("表格") || normalized.contains("文件"))
        {
            let verbs = actionVerbs.filter { normalized.contains($0) }
            if verbs.count >= 2 { return true }
        }
        return false
    }

    public static func requiresReasoning(_ goal: String) -> Bool {
        requiresMultiStep(goal)
    }
}

/// A plan that can be executed locally without any LLM round trip.
public struct LocalFastPlan: Sendable, Equatable {
    public let actions: [AgentAction]
    public let reply: String

    public init(actions: [AgentAction], reply: String) {
        self.actions = actions
        self.reply = reply
    }
}

/// Deterministic, zero-LLM router for high-frequency desktop commands.
public enum LocalFastPathRouter {
    private static let appPrefixes = [
        "打开", "启动", "运行", "切到", "切换到", "切过去", "换到", "回到",
        "open ", "launch ", "switch to ", "go to ",
    ]

    public static func isPotentialLocalCommand(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }
        for prefix in appPrefixes where trimmed.hasPrefix(prefix.lowercased()) {
            let target = extractTarget(from: trimmed, prefixCount: prefix.count)
            if !target.isEmpty, !containsComplexCue(target) { return true }
            return false
        }
        let cues = [
            "音量", "静音", "大声", "小声", "向下滚", "向上滚", "往下滚", "往上滚",
            "下滚", "上滚", "下一页", "上一页", "翻页", "scroll down", "scroll up",
            "next page", "previous page", "page down", "page up", "volume", "mute", "unmute",
        ]
        return cues.contains { trimmed.contains($0) }
    }

    public static func plan(for text: String) async -> LocalFastPlan? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        for prefix in appPrefixes {
            let marker = prefix.lowercased()
            guard lower.hasPrefix(marker) else { continue }
            let target = extractTarget(from: trimmed, prefixCount: prefix.count)
            guard target.count >= 1 else { continue }
            if looksLikeURL(target) {
                return LocalFastPlan(actions: [.openUrl(url: target)], reply: "")
            }
            if containsComplexCue(target) { return nil }
            // Only take the local fast path when the target really resolves to
            // an installed application. "打开第一个链接" or other page objects
            // must go to the model and be clicked via find/click, never turned
            // into a Spotlight search.
            guard await ApplicationCatalog.shared.resolve(name: target) != nil else {
                return nil
            }
            return LocalFastPlan(actions: [.openApp(name: target)], reply: "")
        }

        let wantsNextPage = lower.contains("下一页") || lower.contains("下页")
            || lower.contains("翻页") || lower.contains("next page") || lower.contains("page down")
        let wantsPreviousPage = lower.contains("上一页") || lower.contains("上页")
            || lower.contains("previous page") || lower.contains("page up")
        if wantsNextPage {
            return LocalFastPlan(actions: [.hotkey(keys: ["pagedown"])], reply: "已翻到下一页")
        }
        if wantsPreviousPage {
            return LocalFastPlan(actions: [.hotkey(keys: ["pageup"])], reply: "已翻到上一页")
        }

        if lower.contains("scroll down") || lower.contains("向下滚")
            || lower.contains("往下滚") || lower.contains("下滚")
            || lower.contains("往下滚动") || lower.contains("向下滚动")
        {
            return LocalFastPlan(
                actions: [.scroll(dx: 0, dy: -520, x: nil, y: nil)],
                reply: "已向下滚动"
            )
        }
        if lower.contains("scroll up") || lower.contains("向上滚")
            || lower.contains("往上滚") || lower.contains("上滚")
            || lower.contains("往上滚动") || lower.contains("向上滚动")
        {
            return LocalFastPlan(
                actions: [.scroll(dx: 0, dy: 520, x: nil, y: nil)],
                reply: "已向上滚动"
            )
        }

        if lower.contains("取消静音") || lower.contains("unmute")
        {
            return LocalFastPlan(actions: [.adjustVolume(operation: .unmute)], reply: "已取消静音")
        }
        if lower.contains("静音") || lower.contains("mute")
        {
            return LocalFastPlan(actions: [.adjustVolume(operation: .mute)], reply: "已静音")
        }
        let wantsUp = lower.contains("调大") || lower.contains("增大") || lower.contains("大一点")
            || lower.contains("大声") || lower.contains("volume up") || lower.contains("louder")
        let wantsDown = lower.contains("调小") || lower.contains("减小") || lower.contains("小一点")
            || lower.contains("小声") || lower.contains("volume down") || lower.contains("quieter")
        if lower.contains("音量") || lower.contains("volume") || wantsUp || wantsDown {
            if wantsUp {
                return LocalFastPlan(actions: [.adjustVolume(operation: .up)], reply: "已调大音量")
            }
            if wantsDown {
                return LocalFastPlan(actions: [.adjustVolume(operation: .down)], reply: "已调小音量")
            }
        }
        return nil
    }

    private static func looksLikeURL(_ target: String) -> Bool {
        let lower = target.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://")
            || lower.hasPrefix("www.") || lower.hasPrefix("mailto:")
        {
            return true
        }
        // Domain-like target with an explicit TLD, e.g. example.com/abc.
        let pattern = #"^[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z]{2,}(/[^\s]*)?$"#
        return target.range(of: pattern, options: .regularExpression) != nil
    }

    private static func extractTarget(from text: String, prefixCount: Int) -> String {
        var target = String(text.dropFirst(prefixCount))
            .trimmingCharacters(in: CharacterSet(charactersIn: " ：:，,。.!！、\"“”"))
        if target.hasPrefix("一下"), target.count > 2 {
            target.removeFirst(2)
        }
        for suffix in ["应用程序", "application", "应用", "软件", "app"] {
            if target.count > suffix.count,
               target.lowercased().hasSuffix(suffix.lowercased())
            {
                target = String(target.dropLast(suffix.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " ：:，,。.!！、\"“”"))
                break
            }
        }
        for suffix in ["一下吧", "一下吧", "吧", "啊", "呀", "呢", "呗"] {
            if target.count > suffix.count, target.hasSuffix(suffix) {
                target.removeLast(suffix.count)
                break
            }
        }
        target = target.trimmingCharacters(in: CharacterSet(charactersIn: " ：:，,。.!！、\"“”"))
        return target
    }

    private static func containsComplexCue(_ target: String) -> Bool {
        let lower = target.lowercased()
        let cues = [
            "搜索", "搜一下", "输入", "点击", "按", "选择", "发送", "删除", "关闭",
            "然后", "接着", "并", "再", "里面", "里", "中", "滚动", "输入框",
            "按钮", "页面", "网址", "search", "type", "click", "then", "and ",
            "链接", "标签", "文件", "文件夹", "菜单", "选项", "图片", "视频",
            "第一个", "第二个", "这个", "那个",
        ]
        return cues.contains { lower.contains($0) }
    }
}

/// Hard-stop channel for continuous tasks: only unambiguous stop utterances
/// are accepted. This is matched before the steering classifier.
public enum VoiceStopWordMatcher {
    private static let exactWords: Set<String> = [
        "停", "停止", "停下", "停一下", "停下来", "暂停", "暂停一下",
        "停吧", "停止吧", "停下吧", "够了", "不要动", "别动了",
        "stop", "stopnow", "pause", "pausenow", "abort", "halt",
    ]

    public static func matches(_ text: String) -> Bool {
        let normalized = SpeculationPolicy.normalize(text)
        guard !normalized.isEmpty else { return false }
        return exactWords.contains(normalized)
    }
}

/// Lightweight steering filter. This is intentionally deterministic and
/// local: it does not send audio to a classifier model. Wake-word mode is the
/// recommended guard in shared rooms; stop words never require the wake word.
public enum VoiceSteeringPolicy {
    private static let wakePrefixes = [
        "opendive", "open dive", "hey opendive", "小o", "小欧", "小dive",
    ]
    private static let commandCues = [
        "上", "下", "左", "右", "继续", "再来", "停", "别", "不要", "打开", "点击",
        "输入", "搜索", "切换", "返回", "回到", "改成", "换成", "帮我", "把", "请",
        "开始", "取消", "确认", "关掉", "关闭", "选择", "滚动", "放大", "缩小",
        "up", "down", "left", "right", "click", "type", "open", "switch", "go",
        "scroll", "continue", "again", "change", "select", "close", "focus",
    ]

    public static func cleanedSteering(from text: String, mode: VoiceSteeringMode) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return nil }
        let lower = trimmed.lowercased()
        var body = trimmed
        if mode == .wakeWord {
            guard let prefix = wakePrefixes.first(where: { lower.hasPrefix($0) }) else {
                return nil
            }
            body = String(trimmed.dropFirst(prefix.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: " ,，。.!！:：、"))
            guard body.count >= 2 else { return nil }
        }
        let bodyLower = body.lowercased()
        // Very short direction words are valid steering in continuous games.
        if ["上", "下", "左", "右", "up", "down", "left", "right"].contains(bodyLower) {
            return body
        }
        if commandCues.contains(where: { bodyLower.contains($0) }) {
            return body
        }
        return nil
    }
}

public enum ConfirmationIntent: Sendable, Equatable {
    case confirm
    case cancel
    case unknown
}

public enum VoiceConfirmationMatcher {
    private static let confirmExact: Set<String> = [
        "确认", "确定", "是", "是的", "好", "好的", "可以", "继续", "执行",
        "yes", "y", "ok", "okay", "confirm", "sure", "proceed", "goahead",
    ]
    private static let cancelExact: Set<String> = [
        "取消", "不", "不要", "不用", "算了", "停止", "停", "别", "否",
        "no", "n", "cancel", "stop", "abort", "nope",
    ]
    private static let confirmWords = [
        "确认", "确定", "是的", "可以", "继续", "执行", "好的", "同意",
        "confirm", "sure", "proceed", "yes", "okay", "ok",
    ]
    private static let cancelWords = [
        "取消", "不要", "不用", "算了", "停止", "停下", "别执行", "不同意",
        "cancel", "abort", "stop", "no", "nope",
    ]

    public static func evaluate(_ text: String) -> ConfirmationIntent {
        let normalized = SpeculationPolicy.normalize(text)
        if confirmExact.contains(normalized) { return .confirm }
        if cancelExact.contains(normalized) { return .cancel }
        let lower = text.lowercased()
        if lower.contains("不要取消") || lower.contains("别取消")
            || lower.contains("不停止") || lower.contains("别停")
        {
            return .confirm
        }
        if lower.contains("不确认") || lower.contains("不确定")
            || lower.contains("不要确认") || lower.contains("别确认")
        {
            return .cancel
        }
        let hasCancel = cancelWords.contains { lower.contains($0) }
        let hasConfirm = confirmWords.contains { lower.contains($0) }
        if hasCancel && !hasConfirm { return .cancel }
        if hasConfirm && !hasCancel { return .confirm }
        if hasCancel && hasConfirm {
            return .cancel
        }
        return .unknown
    }
}
