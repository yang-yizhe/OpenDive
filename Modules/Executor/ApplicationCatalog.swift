import AppKit
import Foundation

public struct ApplicationEntry: Sendable, Hashable {
    public let name: String
    public let bundleIdentifier: String?
    public let url: URL
    public var aliases: Set<String>

    public init(name: String, bundleIdentifier: String?, url: URL, aliases: Set<String> = []) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.url = url
        self.aliases = aliases
    }
}

/// Local, asynchronous index of installed applications. The host starts loading
/// this at launch so `open_app` and the local fast path can resolve Edge/WeChat/
/// Terminal-style names without a cloud round trip.
public actor ApplicationCatalog {
    public static let shared = ApplicationCatalog()

    private var entries: [ApplicationEntry] = []
    private var loaded = false
    private var loadingTask: Task<[ApplicationEntry], Never>?

    private init() {}

    public func prepare() async {
        if loaded { return }
        if let loadingTask {
            _ = await loadingTask.value
            return
        }
        let task = Task.detached(priority: .userInitiated) {
            Self.scanApplications()
        }
        loadingTask = task
        let scanned = await task.value
        entries = scanned
        loaded = true
        loadingTask = nil
    }

    public func resolve(name: String) async -> ApplicationEntry? {
        await prepare()
        return Self.bestMatch(query: name, entries: entries)
    }

    public func allEntries() async -> [ApplicationEntry] {
        await prepare()
        return entries
    }

    /// Static matcher so alias/fuzzy behavior can be unit tested without the
    /// user's installed applications.
    public static func bestMatch(query: String, entries: [ApplicationEntry]) -> ApplicationEntry? {
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let lowerRaw = raw.lowercased()
        let q = normalized(raw)
        guard !q.isEmpty else { return nil }

        var best: (ApplicationEntry, Double)?
        for entry in entries {
            var score = 0.0
            if let bundleID = entry.bundleIdentifier?.lowercased(), bundleID == lowerRaw {
                score = 1.0
            } else if entry.aliases.contains(q) || normalized(entry.name) == q {
                score = 1.0
            } else if let bundleID = entry.bundleIdentifier?.lowercased(),
                      normalized(bundleID) == q {
                score = 0.98
            } else if entry.aliases.contains(where: { $0.contains(q) || q.contains($0) })
                        || normalized(entry.name).contains(q)
                        || q.contains(normalized(entry.name)) {
                score = 0.86
            } else {
                var similarity = 0.0
                for candidate in entry.aliases + [normalized(entry.name)] {
                    similarity = max(similarity, editSimilarity(q, candidate))
                }
                if similarity >= 0.62 {
                    score = similarity * 0.8
                }
            }
            guard score > 0 else { continue }
            if best == nil || score > best!.1 {
                best = (entry, score)
            }
        }
        return best?.0
    }

    private static func scanApplications() -> [ApplicationEntry] {
        let fm = FileManager.default
        var roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
        ]
        roots.append(fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true))

        var entries: [ApplicationEntry] = []
        var seenPaths = Set<String>()
        for root in roots {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator {
                guard url.pathExtension.lowercased() == "app" else { continue }
                let depth = url.pathComponents.count - root.pathComponents.count
                if depth > 4 { continue }
                let path = url.standardizedFileURL.path
                guard seenPaths.insert(path).inserted else { continue }
                let bundle = Bundle(url: url)
                let info = bundle?.infoDictionary ?? [:]
                let localized = bundle?.localizedInfoDictionary ?? [:]
                let name = (localized["CFBundleDisplayName"] as? String)
                    ?? (info["CFBundleDisplayName"] as? String)
                    ?? (localized["CFBundleName"] as? String)
                    ?? (info["CFBundleName"] as? String)
                    ?? (info["CFBundleExecutable"] as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                let bundleID = info["CFBundleIdentifier"] as? String
                var aliases: Set<String> = [normalized(name)]
                if let exe = info["CFBundleExecutable"] as? String {
                    aliases.insert(normalized(exe))
                }
                let normalizedApp = normalized(name)
                for (target, names) in aliasTargets {
                    let candidates = [target] + names.map(normalized)
                    if candidates.contains(where: {
                        normalizedApp == $0 || normalizedApp.contains($0) || $0.contains(normalizedApp)
                    }) {
                        for alias in names { aliases.insert(normalized(alias)) }
                        aliases.insert(normalized(target))
                    }
                }
                entries.append(
                    ApplicationEntry(
                        name: name,
                        bundleIdentifier: bundleID,
                        url: url,
                        aliases: aliases
                    )
                )
            }
        }
        return entries.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static func normalized(_ text: String) -> String {
        var lower = text.lowercased()
        // Users naturally say "打开 Edge 浏览器"; strip generic product words
        // on both the query and indexed names so the app alias still matches.
        for token in ["浏览器", "browser", "应用程序", "应用", "软件"] {
            lower = lower.replacingOccurrences(of: token, with: "")
        }
        return lower.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar)
                && scalar.value > 32
        }.map { String($0) }.joined()
    }

    private static func editSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(lhs)
        let b = Array(rhs)
        guard !a.isEmpty || !b.isEmpty else { return 1 }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                current[j] = min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                )
            }
            swap(&previous, &current)
        }
        let longest = max(a.count, b.count)
        return 1.0 - Double(previous[b.count]) / Double(max(1, longest))
    }

    /// alias -> installed application names (normalized target matching below)
    private static let aliasTargets: [String: [String]] = [
        "microsoftedge": ["Edge", "微软浏览器", "MS Edge"],
        "wechat": ["微信", "Weixin"],
        "terminal": ["终端", "Term"],
        "finder": ["访达"],
        "googlechrome": ["Chrome", "谷歌浏览器", "Google 浏览器"],
        "safari": ["Safari"],
        "systemsettings": ["系统设置", "系统偏好设置", "设置"],
        "notes": ["备忘录"],
        "mail": ["邮件"],
        "calendar": ["日历"],
        "calculator": ["计算器"],
        "preview": ["预览"],
        "textedit": ["文本编辑"],
        "music": ["音乐"],
        "photos": ["照片"],
        "reminders": ["提醒事项"],
        "messages": ["信息", "iMessage"],
        "maps": ["地图"],
        "clock": ["时钟"],
        "appstore": ["应用商店", "App Store"],
        "feishu": ["飞书", "Lark"],
        "dingtalk": ["钉钉"],
        "qq": ["QQ"],
        "visualstudiocode": ["VS Code", "vscode", "Visual Studio Code"],
        "cursor": ["Cursor"],
        "xcode": ["Xcode"],
        "word": ["Word", "Microsoft Word"],
        "excel": ["Excel", "Microsoft Excel"],
        "powerpoint": ["PowerPoint", "PPT", "Microsoft PowerPoint"],
        "wecom": ["企业微信"],
        "zoom": ["Zoom"],
        "tencentmeeting": ["腾讯会议"],
    ]
}
