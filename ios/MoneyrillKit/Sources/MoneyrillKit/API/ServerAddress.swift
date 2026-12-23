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
/// unencrypted.
public struct ServerAddress: Sendable, Hashable, CustomStringConvertible {
  /// "scheme://host" or "scheme://host:port", with no trailing slash. Also names the stored session.
  public let origin: String

  public init(_ text: String) throws(ServerAddressError) {
    var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.contains("://") { trimmed = "https://" + trimmed }
    guard let parts = URLComponents(string: trimmed), let scheme = parts.scheme?.lowercased(),
      let host = parts.host?.lowercased(), !host.isEmpty, !host.contains(" "), ["http", "https"].contains(scheme)
    else { throw .invalid }
    guard parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
      parts.path.isEmpty || parts.path == "/"
    else { throw .hasExtras }
    if scheme == "http", host != "localhost", host != "127.0.0.1" { throw .insecure }
    origin = "\(scheme)://\(host)" + (parts.port.map { ":\($0)" } ?? "")
  }

  /// A development build must not touch real data: it refuses a server that says it is production.
  public static func check(_ health: Health, allowsProduction: Bool) throws(ServerAddressError) {
    if health.mode == "production" && !allowsProduction { throw .production }
  }

  public var description: String { origin }
}
