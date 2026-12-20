import Foundation
import Security

/// Secrets live in the login Keychain: the key that encrypts Plaid access tokens, and the Plaid keys.
enum Keychain {
    /// MONEYRILL_KEYCHAIN_SERVICE: development only, to run a second copy that does not touch the real items.
    static let service = ProcessInfo.processInfo.environment["MONEYRILL_KEYCHAIN_SERVICE"] ?? "app.moneyrill.mac"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ account: String, _ value: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        if value.isEmpty { return true }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly // never in a backup or on another Mac
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// The token key for a mode: created on first use. Losing it means the saved bank connections cannot be read again.
    static func tokenKey(mode: String) -> String? {
        let account = "token-key-\(mode)"
        if let existing = get(account) { return existing }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return set(account, hex) ? hex : nil
    }
}
