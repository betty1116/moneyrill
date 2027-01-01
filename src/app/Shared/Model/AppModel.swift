// The counterpart of src/web/state/useAppModel.ts: who is signed in, what was loaded, and the choices kept on this device.
import MoneyrillKit
import Observation
import SwiftUI

enum Appearance: String, CaseIterable {
  case system, light, dark

  var title: String { self == .system ? "Match device" : rawValue.capitalized }
  var colorScheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil }
}

@MainActor @Observable
final class AppModel {
  enum Phase: Equatable {
    /// No server chosen yet.
    case server
    /// Asking the saved server who we are.
    case connecting
    /// The saved server did not answer.
    case unreachable(String)
    case signIn(configured: Bool)
    case signedIn
  }

  private enum Key {
    static let server = "moneyrill.server"
    static let report = "moneyrill.report"
    static let privacy = "moneyrill.private"
    static let appearance = "moneyrill.theme"
    static let home = HomeLayout.key
  }

  #if DEBUG
    #if os(macOS)
      /// A copy of the Mac app on its own folder is its own server, with only the data made there.
      static let allowsProduction = ProcessInfo.processInfo.environment["MONEYRILL_SUPPORT_DIR"] != nil
      static let allowsLocalNetwork = false
    #else
      static let allowsProduction = false
      /// Plain http to a test server on the same Wi-Fi. Never in a release build, which may hold real data.
      static let allowsLocalNetwork = true
    #endif
    static let suggestedServer = "http://localhost:3002"
  #else
    static let allowsProduction = true
    static let allowsLocalNetwork = false
    static let suggestedServer = ""
  #endif

  private(set) var phase: Phase = .server
  private(set) var health: Health?
  private(set) var overview: Overview?
  private(set) var cashFlows: CashFlows?
  private(set) var derived: Derived?
  private(set) var loading = false
  /// Why the last load failed; the page keeps what it already showed.
  var error: String?

  var isPrivate: Bool { didSet { defaults.set(isPrivate, forKey: Key.privacy) } }
  var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) } }
  var input = DerivedInput() { didSet { recompute() } }
  /// The open tab. Each page keeps its own chart range, so the derived figures follow it.
  var tab = MoneyrillKit.Tab.home {
    didSet {
      input.page = tab
      // Reports opens on its last page over the default range.
      if oldValue == .reports && tab != .reports {
        reportScope = ReportScope()
        historyTarget = nil
      }
      // A search belongs to the page it was typed on.
      input.search = ""
    }
  }
  var homeLayout: HomeLayout { didSet { save(homeLayout) } }
  /// Raised after each load, so pages that ask for more (reports, transactions) ask again.
  private(set) var loaded = 0
  var reportPage = ReportPage.cashFlow { didSet { defaults.set(reportPage.rawValue, forKey: Key.report) } }
  var reportScope = ReportScope()
  /// The category or merchant history open over Reports.
  var historyTarget: HistoryTarget?
  /// The server was just chosen: the sign-in screen says that it was found.
  private(set) var justConnected = false
  #if os(macOS)
    /// The transaction open in the window's drawer.
    var drawer: TransactionDrawer?
  #endif
  /// What the last change did, shown briefly.
  var notice: String?

  private let defaults: UserDefaults
  private let store: any SessionStore
  private(set) var client: APIClient?
  /// Raised whenever what is being shown changes hands, so an older answer is dropped.
  private var generation = 0

  var money: MoneyFormat { MoneyFormat(isPrivate: isPrivate) }
  var serverOrigin: String? { client?.server.origin }
  var isStaging: Bool { health.map { $0.mode != "production" } ?? false }
  #if os(iOS)
    /// DEMO beside the title: this server holds made-up data. `-ui-no-badge` leaves it out of the App Store screenshots.
    var showsDemoBadge: Bool {
      #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui-no-badge") { return false }
      #endif
      return isStaging
    }
  #endif

  init(defaults: UserDefaults = .standard, store: any SessionStore = KeychainSessionStore()) {
    self.defaults = defaults
    self.store = store
    #if DEBUG
      Self.applyLaunchArguments(defaults, store)
    #endif
    isPrivate = defaults.bool(forKey: Key.privacy)
    appearance = Appearance(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .system
    homeLayout = HomeLayout.parse(defaults.string(forKey: Key.home))
    reportPage = ReportPage(rawValue: defaults.string(forKey: Key.report) ?? "") ?? .cashFlow
    if let saved = defaults.string(forKey: Key.server), let address = try? ServerAddress(saved, allowsLocalNetwork: Self.allowsLocalNetwork) {
      client = APIClient(server: address, store: store)
      phase = .connecting
    }
  }

  #if DEBUG
    /// For UI tests: `-ui-reset` starts as a fresh install, `-ui-server <address>` chooses the server and
    /// `-ui-dataset connected` shows the accounts that are not sample data.
    private static func applyLaunchArguments(_ defaults: UserDefaults, _ store: any SessionStore) {
      let arguments = ProcessInfo.processInfo.arguments
      if arguments.contains("-ui-reset") {
        if let saved = defaults.string(forKey: Key.server) { store.delete(for: saved) }
        [Key.server, Key.privacy, Key.appearance, Key.home, Key.report].forEach(defaults.removeObject(forKey:))
      }
      if let server = launchValue("-ui-server") {
        store.delete(for: server)
        defaults.set(server, forKey: Key.server)
      }
    }

    private static func launchValue(_ name: String) -> String? {
      let arguments = ProcessInfo.processInfo.arguments
      guard let at = arguments.firstIndex(of: name), arguments.indices.contains(at + 1) else { return nil }
      return arguments[at + 1]
    }
  #endif

  // MARK: Server and sign-in

  /// The server screen's Connect. Throws what to tell the user.
  func connect(to text: String) async throws {
    let address = try ServerAddress(text, allowsLocalNetwork: Self.allowsLocalNetwork)
    let candidate = APIClient(server: address, store: store)
    health = try await candidate.verifyServer(allowsProduction: Self.allowsProduction)
    let auth = try await candidate.authStatus()
    client = candidate
    defaults.set(address.origin, forKey: Key.server)
    justConnected = true
    await enter(auth)
  }

  /// At launch and on Retry: ask the saved server whether we are still signed in.
  func start() async {
    guard let client else { return }
    phase = .connecting
    do {
      health = try await client.verifyServer(allowsProduction: Self.allowsProduction)
      await enter(try await client.authStatus())
    } catch is CancellationError {
    } catch {
      phase = .unreachable(error.localizedDescription)
    }
  }

  private func enter(_ auth: AuthStatus) async {
    clearData()
    if auth.authenticated {
      phase = .signedIn
      await load()
    } else {
      phase = .signIn(configured: auth.configured)
    }
  }

  /// Sign in, or create the first passphrase. The passphrase is sent and not kept.
  func signIn(passphrase: String, creating: Bool) async throws {
    guard let client else { return }
    if creating {
      try await client.createPassphrase(passphrase)
    } else {
      try await client.signIn(passphrase: passphrase)
    }
    clearData()
    justConnected = false
    phase = .signedIn
    await load()
  }

  /// Other devices are signed out; this one gets a new session, which the client keeps.
  func changePassphrase(current: String, new: String) async throws {
    guard let client else { return }
    try await client.changePassphrase(current: current, new: new)
  }

  func signOut() async {
    guard let client else { return }
    // Signed out on this device even when the server cannot be told.
    try? await client.signOut()
    await client.forgetSession()
    clearData()
    phase = .signIn(configured: true)
  }

  func changeServer() async {
    await client?.forgetSession()
    clearData()
    client = nil
    health = nil
    defaults.removeObject(forKey: Key.server)
    phase = .server
  }

  /// A change on the server, then everything again. False when it was refused; `error` says why.
  @discardableResult
  func perform(_ done: String, _ work: (APIClient) async throws -> Void) async -> Bool {
    guard let client else { return false }
    do {
      try await work(client)
    } catch {
      handle(error)
      return false
    }
    await load()
    notice = done
    AccessibilityNotification.Announcement(done).post()
    return true
  }

  func openReport(_ page: ReportPage, date: DateSpec) {
    tab = .reports
    reportPage = page
    reportScope = ReportScope(date: date)
    historyTarget = nil
  }

  private func clearData() {
    #if os(macOS)
      drawer = nil
    #endif
    generation += 1
    overview = nil
    cashFlows = nil
    derived = nil
    error = nil
    loading = false
    input = DerivedInput()
    #if DEBUG
      if let dataset = Self.launchValue("-ui-dataset") { input.dataset = dataset }
    #endif
    tab = .home
  }

  // MARK: Data

  /// The overview, then the investment cash flows. Without the flows the pages still show; returns are just unknown.
  func load() async {
    guard let client else { return }
    generation += 1
    let mine = generation
    loading = true
    defer { if mine == generation { loading = false } }
    do {
      let overview = try await client.overview()
      guard mine == generation else { return }
      self.overview = overview
      error = nil
      recompute()
      loaded += 1
      let flows: CashFlows?
      do {
        flows = try await client.cashFlows()
      } catch let failure as APIError where !failure.signedOut {
        flows = nil
      }
      guard mine == generation else { return }
      cashFlows = flows
      recompute()
    } catch {
      guard mine == generation else { return }
      handle(error)
    }
  }

  /// Any request's failure: a refused session goes back to sign-in and drops what was loaded.
  func handle(_ failure: any Error) {
    if failure is CancellationError { return }
    if (failure as? APIError)?.signedOut == true {
      clearData()
      phase = .signIn(configured: true)
    } else {
      error = failure.localizedDescription
    }
  }

  private func save(_ layout: HomeLayout) {
    guard let data = try? JSONEncoder().encode(layout) else { return }
    defaults.set(String(decoding: data, as: UTF8.self), forKey: Key.home)
  }

  private func recompute() {
    derived = overview.map { Derived.compute($0, cashFlows, input) }
  }
}
