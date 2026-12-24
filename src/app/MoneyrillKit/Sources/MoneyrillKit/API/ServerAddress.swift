import Foundation

public enum ServerAddressError: Error, Equatable, LocalizedError {
  case invalid, insecure, hasExtras, production

  public var errorDescription: String? {
    switch self {
    case .invalid: "That is not a server address."
    case .insecure: "Use an https:// address. Plain http:// is allowed only for localhost."
    case .hasExtras: "Enter only the server address, without a path, query or user name."
    case .production: "This is a development build, so it cannot use a production server."
    }
  }
}

/// Where the API is. Only HTTPS, or plain HTTP on this device's own loopback, so a passphrase never crosses a network
/// unencrypted. A development build may also allow plain HTTP to a private address, to try a test server on the same Wi-Fi.
public struct ServerAddress: Sendable, Hashable, CustomStringConvertible {
  /// "scheme://host" or "scheme://host:port", with no trailing slash. Also names the stored session.
  public let origin: String

  public init(_ text: String, allowsLocalNetwork: Bool = false) throws(ServerAddressError) {
    var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.contains("://") { trimmed = "https://" + trimmed }
    guard let parts = URLComponents(string: trimmed), let scheme = parts.scheme?.lowercased(),
      let host = parts.host?.lowercased(), !host.isEmpty, !host.contains(" "), ["http", "https"].contains(scheme)
    else { throw .invalid }
    guard parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
      parts.path.isEmpty || parts.path == "/"
    else { throw .hasExtras }
    if scheme == "http", host != "localhost", host != "127.0.0.1", !(allowsLocalNetwork && Self.isPrivate(host)) {
      throw .insecure
    }
    origin = "\(scheme)://\(host)" + (parts.port.map { ":\($0)" } ?? "")
  }

  /// 10/8, 172.16/12, 192.168/16 and *.local names, as the server's LAN mode has it (src/server/internal/hosts).
  private static func isPrivate(_ host: String) -> Bool {
    if host.hasSuffix(".local") { return host != ".local" }
    let parts = host.split(separator: ".", omittingEmptySubsequences: false)
    // Written back the same: 010.0.0.1 is octal to some resolvers, and then a public address.
    let n = parts.compactMap { part in UInt8(part).flatMap { String($0) == part ? $0 : nil } }
    guard parts.count == 4, n.count == 4 else { return false }
    return n[0] == 10 || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 192 && n[1] == 168)
  }

  /// A development build must not touch real data: it refuses a server that says it is production.
  public static func check(_ health: Health, allowsProduction: Bool) throws(ServerAddressError) {
    if health.mode == "production" && !allowsProduction { throw .production }
  }

  public var description: String { origin }
}
