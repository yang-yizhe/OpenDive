import Foundation

public enum PrivacyDefaults {
    /// Password managers and secure vaults that must never contribute AX text
    /// or screenshots to a cloud model.
    public static let bundleIDs: [String] = [
        "com.1password.1password",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
    ]

    public static let displayNames: [String: String] = [
        "com.1password.1password": "1Password",
        "com.1password.1password7": "1Password 7",
        "com.bitwarden.desktop": "Bitwarden",
        "com.apple.keychainaccess": "Keychain Access",
        "com.apple.Passwords": "Passwords",
    ]

    public static let defaultAppNames: Set<String> = [
        "1password",
        "bitwarden",
        "keychain access",
        "passwords",
        "系统钥匙串",
        "钥匙串访问",
        "密码",
    ]

    public static func displayName(for bundleID: String) -> String {
        displayNames[bundleID] ?? bundleID
    }
}

public struct PrivacyPolicy: Sendable, Equatable {
    public let blockedBundleIDs: Set<String>
    public let blockedAppNames: Set<String>

    public init(bundleIDs: [String]) {
        let normalizedIDs = Set(
            bundleIDs
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
        blockedBundleIDs = normalizedIDs
        var names = PrivacyDefaults.defaultAppNames
        for id in normalizedIDs {
            if let name = PrivacyDefaults.displayNames[id] {
                names.insert(name.lowercased())
            }
        }
        blockedAppNames = names
    }

    public func isBlocked(bundleID: String?, appName: String?) -> Bool {
        if let bundleID {
            let normalized = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if blockedBundleIDs.contains(normalized) {
                return true
            }
        }
        if let appName {
            let normalized = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if blockedAppNames.contains(normalized) {
                return true
            }
        }
        return false
    }
}
