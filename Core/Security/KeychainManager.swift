import Foundation
import Security

public enum KeychainError: Error, LocalizedError, Equatable, Sendable {
    case emptySecret
    case invalidProvider
    case unexpectedData
    case osStatus(OSStatus, String)

    public var errorDescription: String? {
        switch self {
        case .emptySecret:
            return "API Key 不能为空。"
        case .invalidProvider:
            return "服务商标识无效。"
        case .unexpectedData:
            return "钥匙串中保存的密钥数据格式异常。"
        case .osStatus(let status, let message):
            return "钥匙串错误（\(status)）：\(message)"
        }
    }
}

/// BYOK secret storage backed by the macOS login Keychain.
///
/// Secrets are keyed by `(service, providerID)` and never touch
/// `UserDefaults`, logs, or the settings UI model.
public final class KeychainManager: APIKeyStore, Sendable {
    public static let shared = KeychainManager()

    public let service: String

    public init(service: String = "com.opendive.app") {
        self.service = service
    }

    public func saveAPIKey(_ apiKey: String, for providerID: String) throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw KeychainError.emptySecret
        }
        guard !providerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw KeychainError.invalidProvider
        }
        let query = baseQuery(providerID: providerID)
        let data = Data(key.utf8)

        let copyStatus = SecItemCopyMatching(query as CFDictionary, nil)
        switch copyStatus {
        case errSecSuccess:
            let attributes: [String: Any] = [kSecValueData as String: data]
            let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            guard status == errSecSuccess else {
                throw keychainError(status)
            }
        case errSecItemNotFound:
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrLabel as String] = "OpenDive · \(providerID) API Key"
            let status = SecItemAdd(insert as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw keychainError(status)
            }
        default:
            throw keychainError(copyStatus)
        }
    }

    public func loadAPIKey(for providerID: String) throws -> String? {
        guard !providerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw KeychainError.invalidProvider
        }
        var query = baseQuery(providerID: providerID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
                throw KeychainError.unexpectedData
            }
            return key
        case errSecItemNotFound:
            return nil
        default:
            throw keychainError(status)
        }
    }

    public func deleteAPIKey(for providerID: String) throws {
        let status = SecItemDelete(baseQuery(providerID: providerID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw keychainError(status)
        }
    }

    private func baseQuery(providerID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: providerID,
        ]
    }

    private func keychainError(_ status: OSStatus) -> KeychainError {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "未知错误"
        return .osStatus(status, message)
    }
}
