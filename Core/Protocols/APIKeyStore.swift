import Foundation

/// Secret storage abstraction. Production builds use `KeychainManager`;
/// tests can substitute an in-memory implementation.
public protocol APIKeyStore: Sendable {
    func saveAPIKey(_ apiKey: String, for providerID: String) throws
    func loadAPIKey(for providerID: String) throws -> String?
    func deleteAPIKey(for providerID: String) throws
}

extension APIKeyStore {
    public func hasAPIKey(for providerID: String) -> Bool {
        (try? loadAPIKey(for: providerID)) != nil
    }
}
