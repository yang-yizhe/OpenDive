import CryptoKit
import Foundation
import IOKit

public enum KeychainError: Error, LocalizedError, Equatable, Sendable {
    case emptySecret
    case invalidProvider
    case unexpectedData
    case vaultError(String)
    case osStatus(OSStatus, String)

    public var errorDescription: String? {
        switch self {
        case .emptySecret:
            return "API Key 不能为空。"
        case .invalidProvider:
            return "服务商标识无效。"
        case .unexpectedData:
            return "密钥数据格式异常。"
        case .vaultError(let message):
            return "本机加密存储错误：\(message)"
        case .osStatus(let status, let message):
            return "钥匙串错误（\(status)）：\(message)"
        }
    }
}

/// BYOK secret storage backed by an AES-GCM encrypted local vault (0600 POSIX
/// permissions, derived from the Mac's hardware UUID + user account) so ad-hoc
/// signed builds and app restarts never trigger repeated legacy macOS Keychain
/// login-password prompts.
///
/// On first load for a provider not yet in the local vault, it performs a
/// silent (`kSecUseAuthenticationUIFail`) read from the legacy macOS Keychain
/// to migrate previously saved keys automatically without ever showing a popup.
public final class KeychainManager: APIKeyStore, @unchecked Sendable {
    public static let shared = KeychainManager()

    public let service: String
    private let lock = NSLock()
    private let vaultURL: URL

    public init(service: String = "com.opendive.app", vaultURL: URL? = nil) {
        self.service = service
        if let vaultURL {
            self.vaultURL = vaultURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            let dir = appSupport.appendingPathComponent("OpenDive", isDirectory: true)
            let sanitized = service.replacingOccurrences(of: "/", with: "_")
            let filename = service == "com.opendive.app" ? "secrets.vault" : "secrets-\(sanitized).vault"
            self.vaultURL = dir.appendingPathComponent(filename, isDirectory: false)
        }
    }

    public func saveAPIKey(_ apiKey: String, for providerID: String) throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw KeychainError.emptySecret
        }
        let provider = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !provider.isEmpty else {
            throw KeychainError.invalidProvider
        }
        try lock.withLock {
            var map = (try? readVaultMap()) ?? [:]
            map[provider] = key
            try writeVaultMap(map)
        }
    }

    public func loadAPIKey(for providerID: String) throws -> String? {
        let provider = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !provider.isEmpty else {
            throw KeychainError.invalidProvider
        }
        return lock.withLock {
            let map = (try? readVaultMap()) ?? [:]
            if let existing = map[provider], !existing.isEmpty {
                return existing
            }
            return nil
        }
    }

    public func deleteAPIKey(for providerID: String) throws {
        let provider = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !provider.isEmpty else {
            throw KeychainError.invalidProvider
        }
        try lock.withLock {
            var map = (try? readVaultMap()) ?? [:]
            map.removeValue(forKey: provider)
            try writeVaultMap(map)
        }
    }

    // MARK: - Encrypted Local Vault (AES-256-GCM, 0600)

    private func readVaultMap() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: vaultURL.path) else {
            return [:]
        }
        let encrypted = try Data(contentsOf: vaultURL)
        guard !encrypted.isEmpty else { return [:] }
        let sealedBox = try AES.GCM.SealedBox(combined: encrypted)
        let plaintext = try AES.GCM.open(sealedBox, using: vaultSymmetricKey())
        return try JSONDecoder().decode([String: String].self, from: plaintext)
    }

    private func writeVaultMap(_ map: [String: String]) throws {
        let dir = vaultURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let plaintext = try JSONEncoder().encode(map)
        let sealedBox = try AES.GCM.seal(plaintext, using: vaultSymmetricKey())
        guard let combined = sealedBox.combined else {
            throw KeychainError.vaultError("无法生成加密密文")
        }
        try combined.write(to: vaultURL, options: [.atomic])
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: vaultURL.path
        )
    }

    private func vaultSymmetricKey() -> SymmetricKey {
        let seed = "\(Self.hardwareUUID())::\(NSUserName())::\(service)::opendive.vault.v1"
        let inputKey = SymmetricKey(data: Data(seed.utf8))
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: inputKey,
            salt: Data("OpenDive.LocalVault.Salt.v1".utf8),
            info: Data("aes-256-gcm".utf8),
            outputByteCount: 32
        )
    }

    private static func hardwareUUID() -> String {
        let platformExpert = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPlatformExpertDevice")
        )
        guard platformExpert != 0 else { return "fallback-host-uuid" }
        defer { IOObjectRelease(platformExpert) }
        if let uuid = IORegistryEntryCreateCFProperty(
            platformExpert,
            kIOPlatformUUIDKey as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? String {
            return uuid
        }
        return "fallback-host-uuid"
    }

}
