import Foundation
import Security

/// Secrets live in the login Keychain: the key that encrypts Plaid access tokens, and the Plaid keys.
enum Keychain {
    /// MONEYRILL_KEYCHAIN_SERVICE: development only, to run a second copy that does not touch the real items.
    static let service = ProcessInfo.processInfo.environment["MONEYRILL_KEYCHAIN_SERVICE"] ?? "app.moneyrill.mac"

    enum Found {
        case value(String), missing
        /// It is there, or may be, but macOS did not hand it over (Deny in its question, a locked Keychain).
        case refused(OSStatus)
    }

    #if DEBUG
        /// Development only (test-update.sh): a copy's keys as files in this folder instead. Two ad hoc builds are strangers
        /// to each other's Keychain items, so macOS would stop the updated one with a question.
        private static let folder = AppDefaults.isCopy
            ? ProcessInfo.processInfo.environment["MONEYRILL_KEYCHAIN_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } : nil
    #endif

    static func get(_ account: String) -> String? {
        if case .value(let value) = find(account) { return value }
        return nil
    }

    static func find(_ account: String) -> Found {
        #if DEBUG
            if let folder { return (try? String(contentsOf: folder.appendingPathComponent(account), encoding: .utf8)).map(Found.value) ?? .missing }
        #endif
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return .missing }
        guard status == errSecSuccess, let data = item as? Data, let text = String(data: data, encoding: .utf8) else { return .refused(status) }
        return .value(text)
    }

    @discardableResult
    static func set(_ account: String, _ value: String) -> Bool {
        #if DEBUG
            if let folder { return (try? value.write(to: folder.appendingPathComponent(account), atomically: true, encoding: .utf8)) != nil }
        #endif
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        if value.isEmpty { return true }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        // What Keychain Access lists, for whoever is cleaning up there.
        if account.hasPrefix("token-key-") {
            add[kSecAttrLabel as String] = account.hasPrefix("token-key-backup-") ? "Moneyrill recovery key (do not delete)" : "Moneyrill bank key (do not delete)"
        }
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly // never in a backup or on another Mac
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// A key of 64 hex characters, made when there is none. Never over one that macOS did not hand over: it would be lost.
    static func keyMadeIfMissing(_ account: String) -> String? {
        switch find(account) {
        case .value(let existing): return existing
        case .refused: return nil
        case .missing: break
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return set(account, hex) ? hex : nil
    }
}
