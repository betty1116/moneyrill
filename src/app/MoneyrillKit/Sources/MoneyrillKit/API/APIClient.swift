// The counterpart of src/web/api.ts. The session cookie is handled here rather than by URLSession: cookies ignore ports,
// so two servers on one host would overwrite each other's sign-in.
import Foundation

public struct APIError: Error, Equatable, LocalizedError {
  /// The HTTP status; 0 when no answer arrived.
  public let status: Int
  /// The server's own words, shown unchanged.
  public let message: String
  /// The session is gone: show the sign-in page.
  public let signedOut: Bool

  public init(status: Int, message: String, signedOut: Bool = false) {
    self.status = status
    self.message = message
    self.signedOut = signedOut
  }

  public var errorDescription: String? { message }
}

public actor APIClient {
  static let cookieName = "sw_session"
  /// A 401 from these means "wrong passphrase", not "signed out".
  private static let passphraseEndpoints: Set<String> = ["auth/login", "auth/passphrase"]

  public nonisolated let server: ServerAddress
  private let store: any SessionStore
  private let session: URLSession

  public init(server: ServerAddress, store: any SessionStore, configuration: URLSessionConfiguration = .ephemeral) {
    self.server = server
    self.store = store
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.httpCookieAcceptPolicy = .never
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.timeoutIntervalForRequest = 30
    session = URLSession(configuration: configuration, delegate: SameServerRedirects(), delegateQueue: nil)
  }

  /// Drop the stored session without asking the server (it is unreachable, or already forgot us).
  public func forgetSession() { store.delete(for: server.origin) }

  /// The sign-in as a cookie, for a web view showing one of this server's own pages; nil when signed out.
  public nonisolated func webCookie() -> HTTPCookie? {
    guard let token = store.token(for: server.origin), let url = URL(string: server.origin), let host = url.host else {
      return nil
    }
    var properties: [HTTPCookiePropertyKey: Any] = [
      .name: Self.cookieName, .value: token, .domain: host, .path: "/", .discard: "TRUE",
      HTTPCookiePropertyKey("HttpOnly"): "TRUE",
    ]
    if url.scheme == "https" { properties[.secure] = "TRUE" }
    return HTTPCookie(properties: properties)
  }

  public var hasSession: Bool { store.token(for: server.origin) != nil }

  // MARK: Requests

  /// Like encodeURIComponent: ids hold "/", ":" and spaces, and "+" in a query would read as a space.
  static func encode(_ text: String) -> String {
    var allowed = CharacterSet()
    allowed.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()")
    return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
  }

  /// `path` is already encoded ("transactions/a%2Fb"); query values are encoded here.
  func url(_ path: String, query: [(String, String?)] = []) throws -> URL {
    let pairs = query.compactMap { name, value in value.map { "\(Self.encode(name))=\(Self.encode($0))" } }
    let text = "\(server.origin)/api/\(path)" + (pairs.isEmpty ? "" : "?" + pairs.joined(separator: "&"))
    guard let url = URL(string: text, encodingInvalidCharacters: false) else {
      throw APIError(status: 0, message: "Request failed")
    }
    return url
  }

  func data(
    _ method: String, _ path: String, query: [(String, String?)] = [], body: (any Encodable)? = nil
  ) async throws -> Data {
    var request = URLRequest(url: try url(path, query: query))
    request.httpMethod = method
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONEncoder().encode(body)
    }
    let sent = store.token(for: server.origin)
    if let sent { request.setValue("\(Self.cookieName)=\(sent)", forHTTPHeaderField: "Cookie") }

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch let error as URLError where error.code == .cancelled {
      throw CancellationError()
    } catch let error as URLError {
      throw APIError(status: 0, message: error.localizedDescription)
    }
    guard let http = response as? HTTPURLResponse else { throw APIError(status: 0, message: "Request failed") }
    keepSession(from: http)
    guard (200..<300).contains(http.statusCode) else {
      let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
      let signedOut = http.statusCode == 401 && !Self.passphraseEndpoints.contains(path)
      // Only forget the session that was refused: a late answer must not remove a newer one.
      if signedOut, store.token(for: server.origin) == sent { store.delete(for: server.origin) }
      throw APIError(status: http.statusCode, message: message ?? "Request failed", signedOut: signedOut)
    }
    return data
  }

  func value<T: Decodable>(
    _ method: String = "GET", _ path: String, query: [(String, String?)] = [], body: (any Encodable)? = nil
  ) async throws -> T {
    let data = try await data(method, path, query: query, body: body)
    do {
      return try JSONDecoder().decode(T.self, from: data)
    } catch {
      // Never the body: it holds amounts.
      throw APIError(status: 200, message: "The server sent an answer this app does not understand.")
    }
  }

  private func keepSession(from response: HTTPURLResponse) {
    guard let header = response.value(forHTTPHeaderField: "Set-Cookie"),
      let pair = header.split(separator: ";").first, pair.hasPrefix(Self.cookieName + "=")
    else { return }
    let token = String(pair.dropFirst(Self.cookieName.count + 1))
    if token.isEmpty {
      store.delete(for: server.origin)
    } else {
      store.save(token, for: server.origin)
    }
  }
}

/// Follows a redirect only on the same server, so the cookie can never leave it.
private final class SameServerRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    let from = task.originalRequest?.url
    let to = request.url
    let same = from?.scheme == to?.scheme && from?.host() == to?.host() && from?.port == to?.port
    completionHandler(same ? request : nil)
  }
}
