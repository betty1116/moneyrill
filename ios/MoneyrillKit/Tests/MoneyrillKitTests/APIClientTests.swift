import Foundation
import Testing

@testable import MoneyrillKit

/// Answers requests from a handler, and records them. One handler per host, so tests can run in parallel.
final class StubProtocol: URLProtocol, @unchecked Sendable {
  struct Reply {
    var status = 200
    var body = "{}"
    var headers: [String: String] = [:]
  }
  typealias Handler = @Sendable (URLRequest) -> Reply
  private static let lock = NSLock()
  private nonisolated(unsafe) static var handlers: [String: Handler] = [:]

  static func handle(_ host: String, _ handler: @escaping Handler) { lock.withLock { handlers[host] = handler } }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    let url = request.url!
    let reply = Self.lock.withLock { Self.handlers[url.host()!]! }(request)
    let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}

final class Seen: @unchecked Sendable {
  private let lock = NSLock()
  private var all: [URLRequest] = []
  func add(_ request: URLRequest) { lock.withLock { all.append(request) } }
  var requests: [URLRequest] { lock.withLock { all } }
}

private func client(_ host: String, store: MemorySessionStore = .init(), _ handler: @escaping StubProtocol.Handler) throws
  -> APIClient
{
  StubProtocol.handle(host, handler)
  let configuration = URLSessionConfiguration.ephemeral
  configuration.protocolClasses = [StubProtocol.self]
  return APIClient(server: try ServerAddress("https://\(host)"), store: store, configuration: configuration)
}

private func cookie(_ value: String) -> [String: String] {
  ["Set-Cookie": "sw_session=\(value); HttpOnly; SameSite=Strict; Path=/; Max-Age=2592000"]
}

@Suite struct ServerAddressTests {
  @Test func accepted() throws {
    #expect(try ServerAddress("https://money.example.test/").origin == "https://money.example.test")
    #expect(try ServerAddress("  money.example.test:8443 ").origin == "https://money.example.test:8443")
    #expect(try ServerAddress("http://localhost:3002").origin == "http://localhost:3002")
    #expect(try ServerAddress("http://127.0.0.1:3012").origin == "http://127.0.0.1:3012")
  }

  @Test(arguments: [
    ("http://money.example.test", ServerAddressError.insecure),
    ("http://192.0.2.10:3002", .insecure),
    ("http://localhost.example.test", .insecure),
    ("https://money.example.test/api", .hasExtras),
    ("https://money.example.test?x=1", .hasExtras),
    ("https://someone@money.example.test", .hasExtras),
    ("", .invalid),
    ("ftp://money.example.test", .invalid),
  ])
  func refused(text: String, error: ServerAddressError) {
    #expect(throws: error) { try ServerAddress(text) }
  }

  @Test(arguments: [
    "http://10.0.0.5:3002", "http://172.16.0.1:3002", "http://172.31.255.1", "http://192.168.1.20:3002",
    "http://my-mac.local:3002",
  ])
  func aPrivateAddressNeedsLocalNetworkAllowed(text: String) throws {
    #expect(throws: ServerAddressError.insecure) { try ServerAddress(text) }
    #expect(try ServerAddress(text, allowsLocalNetwork: true).origin == text)
  }

  @Test(arguments: [
    "http://8.8.8.8", "http://172.15.0.1", "http://172.32.0.1", "http://192.169.1.1", "http://192.0.2.10:3002",
    "http://010.0.0.1", "http://10.0.0", "http://10.0.0.256", "http://10.0.0.1.example.test",
    "http://money.example.test", "http://my-mac.local.example.test",
  ])
  func aPublicAddressNeedsHTTPSAlsoWithLocalNetworkAllowed(text: String) {
    #expect(throws: ServerAddressError.insecure) { try ServerAddress(text, allowsLocalNetwork: true) }
  }

  @Test func developmentBuildsRefuseProduction() throws {
    let production = Health(ok: true, mode: "production", version: .init(commit: "x", builtAt: nil))
    #expect(throws: ServerAddressError.production) { try ServerAddress.check(production, allowsProduction: false) }
    try ServerAddress.check(production, allowsProduction: true)
    try ServerAddress.check(Health(ok: true, mode: "sandbox", version: production.version), allowsProduction: false)
  }
}

@Suite struct APIClientTests {
  @Test func keepsReplacesAndClearsTheCookie() async throws {
    let store = MemorySessionStore()
    let seen = Seen()
    let api = try client("cookie.test", store: store) { request in
      seen.add(request)
      switch request.url!.path() {
      case "/api/auth/login": return .init(body: #"{"ok":true}"#, headers: cookie("first"))
      case "/api/auth/passphrase": return .init(body: #"{"ok":true}"#, headers: cookie("second"))
      case "/api/auth/logout": return .init(body: #"{"ok":true}"#, headers: cookie(""))
      default: return .init(body: #"{"configured":true,"authenticated":true}"#)
      }
    }
    try await api.signIn(passphrase: "made-up words")
    #expect(store.token(for: "https://cookie.test") == "first")
    _ = try await api.authStatus()
    #expect(seen.requests.last?.value(forHTTPHeaderField: "Cookie") == "sw_session=first")
    try await api.changePassphrase(current: "made-up words", new: "other made-up words")
    #expect(store.token(for: "https://cookie.test") == "second")
    try await api.signOut()
    #expect(store.token(for: "https://cookie.test") == nil)
    _ = try await api.authStatus()
    #expect(seen.requests.last?.value(forHTTPHeaderField: "Cookie") == nil)
  }

  @Test func eachPortHasItsOwnSession() {
    let store = MemorySessionStore()
    store.save("staging", for: "http://localhost:3002")
    store.save("demo", for: "http://localhost:3012")
    #expect(store.token(for: "http://localhost:3002") == "staging")
  }

  @Test func a401SignsOutExceptForAWrongPassphrase() async throws {
    let store = MemorySessionStore()
    store.save("old", for: "https://denied.test")
    let api = try client("denied.test", store: store) { request in
      .init(status: 401, body: #"{"error":"Passphrase is not right"}"#)
    }
    await #expect(throws: APIError(status: 401, message: "Passphrase is not right")) {
      try await api.signIn(passphrase: "wrong")
    }
    #expect(store.token(for: "https://denied.test") == "old")
    await #expect(throws: APIError(status: 401, message: "Passphrase is not right", signedOut: true)) {
      _ = try await api.overview()
    }
    #expect(store.token(for: "https://denied.test") == nil)
  }

  @Test func showsTheServersErrorText() async throws {
    let api = try client("errors.test") { request in
      request.url!.path() == "/api/categories"
        ? .init(status: 429, body: #"{"error":"Too many attempts. Try again in 15 minutes."}"#)
        : .init(status: 502, body: "<html>bad gateway</html>")
    }
    await #expect(throws: APIError(status: 429, message: "Too many attempts. Try again in 15 minutes.")) {
      _ = try await api.categories()
    }
    await #expect(throws: APIError(status: 502, message: "Request failed")) { _ = try await api.rules() }
  }

  @Test func encodesIdsAndQueries() async throws {
    let seen = Seen()
    let api = try client("ids.test") { request in
      seen.add(request)
      return .init(body: #"{"ok":true,"transactions":[],"nextCursor":null}"#)
    }
    try await api.deleteTransaction("demo:a/b c")
    #expect(seen.requests.last?.url?.absoluteString == "https://ids.test/api/transactions/demo%3Aa%2Fb%20c")
    var filter = TransactionFilter()
    filter.q = " A+B & C "
    filter.accounts = ["one", "two"]
    filter.hideInvestments = true
    _ = try await api.transactions(filter)
    #expect(
      seen.requests.last?.url?.query(percentEncoded: true)
        == "limit=100&q=A%2BB%20%26%20C&accounts=one%2Ctwo&investments=hide")
  }

  @Test func sendsOnlyWhatChangedAndKeepsMeaningfulNulls() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    func json(_ value: some Encodable) throws -> String { String(decoding: try encoder.encode(value), as: UTF8.self) }
    #expect(try json(TransactionChange(notes: "n")) == #"{"notes":"n"}"#)
    #expect(try json(TransactionChange(date: .clear, categoryID: .set(3))) == #"{"category_id":3,"date":null}"#)
    #expect(
      try json(SplitPart(amount: "1.00", categoryID: nil, notes: "", date: nil))
        == #"{"amount":"1.00","category_id":null,"date":null,"notes":""}"#)
  }

  @Test func aWebViewGetsTheSignInOfItsOwnServer() throws {
    let store = MemorySessionStore()
    let api = APIClient(server: try ServerAddress("http://localhost:3041"), store: store)
    #expect(api.webCookie() == nil)
    store.save("abc", for: api.server.origin)
    let cookie = try #require(api.webCookie())
    #expect(cookie.name == "sw_session" && cookie.value == "abc" && cookie.domain == "localhost" && cookie.path == "/")
    #expect(cookie.isSessionOnly && cookie.isHTTPOnly && !cookie.isSecure)
    let remote = APIClient(server: try ServerAddress("https://money.example.test"), store: store)
    #expect(remote.webCookie() == nil)
    store.save("def", for: remote.server.origin)
    #expect(remote.webCookie()?.isSecure == true)
  }
}
