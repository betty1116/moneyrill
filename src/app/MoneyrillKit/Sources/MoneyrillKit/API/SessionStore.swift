import Foundation
import Security

/// Keeps the session token of each server. Never the passphrase.
public protocol SessionStore: Sendable {
  func token(for origin: String) -> String?
  func save(_ token: String, for origin: String)
  func delete(for origin: String)
}

public struct KeychainSessionStore: SessionStore {
  private let service: String

  public init(service: String = "moneyrill.session") { self.service = service }

  private func query(_ origin: String) -> [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: origin]
  }

  public func token(for origin: String) -> String? {
    var request = query(origin)
    request[kSecReturnData] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
      return nil
    }
    return String(data: data, encoding: .utf8)
  }

  public func save(_ token: String, for origin: String) {
    delete(for: origin)
    var item = query(origin)
    item[kSecValueData] = Data(token.utf8)
    item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    SecItemAdd(item as CFDictionary, nil)
  }

  public func delete(for origin: String) {
    SecItemDelete(query(origin) as CFDictionary)
  }
}

/// For tests and previews.
public final class MemorySessionStore: SessionStore, @unchecked Sendable {
  private let lock = NSLock()
  private var tokens: [String: String] = [:]

  public init() {}

  public func token(for origin: String) -> String? { lock.withLock { tokens[origin] } }
  public func save(_ token: String, for origin: String) { lock.withLock { tokens[origin] = token } }
  public func delete(for origin: String) { lock.withLock { tokens[origin] = nil } }
}
