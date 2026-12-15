import Foundation
@testable import OpenDiveKit

@MainActor
func runPhase1Tests(reporter: TestReporter) async {
    await reporter.test("服务商预设与端点规范化") {
        try TestReporter.expectEqual(
            ProviderPreset.deepSeekOfficial.defaultBaseURL,
            "https://api.deepseek.com/v1"
        )
        try TestReporter.expectEqual(
            ProviderPreset.deepSeekOfficial.defaultModelID,
            "deepseek-v4.1-flash-1214"
        )
        try TestReporter.expectEqual(
            ProviderPreset.openRouter.defaultBaseURL,
            "https://openrouter.ai/api/v1"
        )

        let root = try BrainEndpoint.chatCompletionsURL(baseURL: "https://api.deepseek.com/v1/")
        try TestReporter.expectEqual(root.absoluteString, "https://api.deepseek.com/v1/chat/completions")
        let full = try BrainEndpoint.chatCompletionsURL(baseURL: "https://example.com/v1/chat/completions")
        try TestReporter.expectEqual(full.absoluteString, "https://example.com/v1/chat/completions")

        try TestReporter.expectThrows(BrainConfigurationError.missingAPIKey) {
            _ = try BrainConfiguration(
                preset: .deepSeekOfficial,
                baseURL: "https://api.deepseek.com/v1",
                modelID: "deepseek-v4.1-flash-1214",
                apiKey: nil
            ).validated()
        }

        let custom = try BrainConfiguration(
            preset: .custom,
            baseURL: "http://localhost:11434/v1",
            modelID: "qwen2.5:7b",
            apiKey: nil
        ).validated()
        try TestReporter.expect(custom.apiKey == nil)
    }

    await reporter.test("隐私黑名单阻断默认与自定义应用") {
        let policy = PrivacyPolicy(bundleIDs: PrivacyDefaults.bundleIDs + ["com.example.vault"])
        try TestReporter.expect(policy.isBlocked(bundleID: "com.1password.1password", appName: "1Password"))
        try TestReporter.expect(policy.isBlocked(bundleID: "com.bitwarden.desktop", appName: "Bitwarden"))
        try TestReporter.expect(policy.isBlocked(bundleID: "com.apple.keychainaccess", appName: "Keychain Access"))
        try TestReporter.expect(policy.isBlocked(bundleID: "com.example.vault", appName: "Anything"))
        try TestReporter.expect(policy.isBlocked(bundleID: "unknown", appName: "1Password"))
        try TestReporter.expect(!policy.isBlocked(bundleID: "com.google.Chrome", appName: "Google Chrome"))
    }

    await reporter.test("SettingsStore 持久化且不含 API Key 字段") {
        let suiteName = "com.opendive.tests.\(UUID().uuidString)"
        let defaults = try TestReporter.require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        try TestReporter.expectEqual(store.providerPreset, .deepSeekOfficial)
        try TestReporter.expect(store.privacyBlacklist.contains("com.1password.1password"))

        store.applyPreset(.openRouter)
        try TestReporter.expectEqual(store.baseURL, ProviderPreset.openRouter.defaultBaseURL)
        store.addPrivacyBundleID("com.example.vault")
        store.addPrivacyBundleID("com.example.vault")
        try TestReporter.expectEqual(store.privacyBlacklist.filter { $0 == "com.example.vault" }.count, 1)
        store.pricing.outputPerMillionUSD = 2.5
        store.setExecutionMode(.dryRun)
        store.replyLanguage = .english
        store.voiceSteeringMode = .wakeWord
        store.reasoningMode = .standard
        store.captionPosition = .bottom

        let reloaded = SettingsStore(defaults: defaults)
        try TestReporter.expectEqual(reloaded.providerPreset, .openRouter)
        try TestReporter.expect(reloaded.privacyBlacklist.contains("com.example.vault"))
        try TestReporter.expectNear(reloaded.pricing.outputPerMillionUSD, 2.5)
        try TestReporter.expectEqual(reloaded.executionMode, .dryRun)
        try TestReporter.expectEqual(reloaded.replyLanguage, .english)
        try TestReporter.expectEqual(reloaded.voiceSteeringMode, .wakeWord)
        try TestReporter.expectEqual(reloaded.reasoningMode, .standard)
        try TestReporter.expectEqual(reloaded.captionPosition, .bottom)

        defaults.synchronize()
        let persistent = defaults.persistentDomain(forName: suiteName) ?? [:]
        let serialized = String(describing: persistent)
        try TestReporter.expect(!serialized.lowercased().contains("sk-"), "UserDefaults 中出现了疑似 API Key")
        try TestReporter.expect(
            !persistent.keys.contains(where: { $0.lowercased().contains("apikey") || $0.lowercased().contains("api_key") }),
            "UserDefaults 中出现了 API Key 键名"
        )
    }

    await reporter.test("APIKeyStore 契约：保存、覆盖、读取与删除") {
        let store = InMemoryAPIKeyStore()
        let secret = "sk-test-\(UUID().uuidString)"
        try store.saveAPIKey(secret, for: "provider-a")
        try TestReporter.expectEqual(try store.loadAPIKey(for: "provider-a"), secret)
        try store.saveAPIKey("sk-updated-value", for: "provider-a")
        try TestReporter.expectEqual(try store.loadAPIKey(for: "provider-a"), "sk-updated-value")
        try store.deleteAPIKey(for: "provider-a")
        try TestReporter.expect(try store.loadAPIKey(for: "provider-a") == nil)
    }

    switch probeLiveKeychain() {
    case .passed:
        reporter.recordPass("KeychainManager 真实钥匙串：保存、重读、更新与删除")
    case .skipped(let reason):
        reporter.skip("KeychainManager 真实钥匙串：保存、重读、更新与删除", reason: reason)
    case .failed(let reason):
        await reporter.test("KeychainManager 真实钥匙串：保存、重读、更新与删除") {
            throw TestFailure(message: reason, file: #filePath, line: #line)
        }
    }

    await reporter.test("连接测试处理缺失 Key、无效 URL 与不可达端点") {
        let tester = ConnectionTester(timeout: 2)
        let missing = await tester.test(configuration: BrainConfiguration(
            preset: .deepSeekOfficial,
            baseURL: "https://api.deepseek.com/v1",
            modelID: "deepseek-v4.1-flash-1214",
            apiKey: nil
        ))
        try TestReporter.expect(!missing.success)
        try TestReporter.expect(missing.message.contains("API Key"))

        let invalid = await tester.test(configuration: BrainConfiguration(
            preset: .custom,
            baseURL: "ftp://invalid.example.com",
            modelID: "local",
            apiKey: nil
        ))
        try TestReporter.expect(!invalid.success)

        let unreachable = await tester.test(configuration: BrainConfiguration(
            preset: .custom,
            baseURL: "http://127.0.0.1:1/v1",
            modelID: "local",
            apiKey: nil
        ))
        try TestReporter.expect(!unreachable.success)
        try TestReporter.expect(!unreachable.message.isEmpty)
    }

    await reporter.test("连接测试：有效 SSE 流返回 TTFT，错误 Key 返回明确错误") {
        let server = try MockHTTPServer { request in
            let auth = request.headers["authorization"] ?? ""
            if auth != "Bearer sk-valid-test-key" {
                return .json(
                    #"{"error":{"message":"Invalid API key provided"}}"#,
                    statusCode: 401
                )
            }
            let delta = #"data: {"choices":[{"delta":{"role":"assistant"}}]}"# + "\n\n"
            let token = #"data: {"choices":[{"delta":{"content":"pong"}}],"usage":{"prompt_tokens":5,"prompt_cache_hit_tokens":2,"completion_tokens":1}}"# + "\n\n"
            let done = "data: [DONE]\n\n"
            return .sse([delta, token, done], delayMilliseconds: 20)
        }
        defer { server.stop() }

        let tester = ConnectionTester(timeout: 5)
        let base = BrainConfiguration(
            preset: .custom,
            baseURL: server.baseURL + "/v1",
            modelID: "local-test",
            apiKey: "sk-valid-test-key"
        )
        let success = await tester.test(configuration: base)
        try TestReporter.expect(success.success, success.message)
        try TestReporter.expect(success.ttftMs != nil)
        try TestReporter.expect((success.ttftMs ?? 99999) < 4000)
        try TestReporter.expect(success.message.contains("连接成功"))

        var invalid = base
        invalid.apiKey = "sk-wrong-key"
        let failure = await tester.test(configuration: invalid)
        try TestReporter.expect(!failure.success)
        try TestReporter.expect(failure.message.contains("401"))
        try TestReporter.expect(failure.message.contains("Invalid API key provided"))
    }
}

private enum LiveKeychainProbeOutcome {
    case passed
    case skipped(String)
    case failed(String)
}

private func probeLiveKeychain() -> LiveKeychainProbeOutcome {
    let service = "com.opendive.tests.\(UUID().uuidString)"
    let providerID = "provider-a"
    let first = KeychainManager(service: service)
    defer { try? first.deleteAPIKey(for: providerID) }
    do {
        let secret = "sk-test-\(UUID().uuidString)"
        try first.saveAPIKey(secret, for: providerID)
        let second = KeychainManager(service: service)
        guard try second.loadAPIKey(for: providerID) == secret else {
            return .failed("重读的 Key 不一致")
        }
        try second.saveAPIKey("sk-updated-value", for: providerID)
        guard try first.loadAPIKey(for: providerID) == "sk-updated-value" else {
            return .failed("覆盖保存后读取到的 Key 不一致")
        }
        try first.deleteAPIKey(for: providerID)
        guard try first.loadAPIKey(for: providerID) == nil else {
            return .failed("删除后仍能读取 Key")
        }
        return .passed
    } catch let error as KeychainError {
        if case .osStatus(_, let message) = error,
           message.localizedCaseInsensitiveContains("operation not permitted")
            || message.localizedCaseInsensitiveContains("unix")
        {
            return .skipped("当前 DSH 沙箱禁止访问 login Keychain（\(message)）；在正常桌面会话中运行应用或自测即可验证")
        }
        return .failed(error.localizedDescription)
    } catch {
        return .failed(error.localizedDescription)
    }
}

private final class InMemoryAPIKeyStore: APIKeyStore, @unchecked Sendable {
    private var storage: [String: String] = [:]
    private let lock = NSLock()

    func saveAPIKey(_ apiKey: String, for providerID: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !apiKey.isEmpty else { throw KeychainError.emptySecret }
        storage[providerID] = apiKey
    }

    func loadAPIKey(for providerID: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[providerID]
    }

    func deleteAPIKey(for providerID: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: providerID)
    }
}
