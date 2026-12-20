import Foundation
import Security

/// Minimal generic-password Keychain wrapper.
enum KeychainStore {
    static func string(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ value: String, service: String, account: String) -> OSStatus {
        let data = Data(value.utf8)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let changes: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(base as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        return status
    }

    @discardableResult
    static func delete(service: String, account: String) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        return SecItemDelete(query as CFDictionary)
    }

    static func describe(_ status: OSStatus) -> String {
        if let message = SecCopyErrorMessageString(status, nil) as String? {
            return "\(message) (\(status))"
        }
        return "OSStatus \(status)"
    }
}

/// The optional GitHub token (fine-grained PAT, read-only), kept in the Keychain. Updates work without it;
/// it only raises the API rate limit.
enum GitHubTokenStore {
    static func load() -> String? {
        guard let raw = KeychainStore.string(service: UpdateConfig.Keychain.service, account: UpdateConfig.Keychain.account) else {
            return nil
        }
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    /// Returns nil on success, or a human-readable error.
    static func save(_ token: String) -> String? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "The token is empty." }
        let status = KeychainStore.set(trimmed, service: UpdateConfig.Keychain.service, account: UpdateConfig.Keychain.account)
        guard status == errSecSuccess else {
            return "Couldn't save the token to the Keychain: \(KeychainStore.describe(status))"
        }
        return nil
    }

    static func clear() {
        KeychainStore.delete(service: UpdateConfig.Keychain.service, account: UpdateConfig.Keychain.account)
    }

    /// "github_pat_…a1b2" for display. Never log the token itself.
    static func masked(_ token: String) -> String {
        let tail = token.suffix(4)
        let head = token.hasPrefix("github_pat_") ? "github_pat_" : String(token.prefix(4))
        return "\(head)…\(tail)"
    }
}
