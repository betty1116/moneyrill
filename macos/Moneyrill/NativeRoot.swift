import MoneyrillKit
import SwiftUI

/// The sections in the sidebar: each is the iPhone app's SwiftUI screen, shared with the Mac app.
enum MacSection: String, CaseIterable, Identifiable {
  case home = "Home", accounts = "Accounts", investments = "Investments", transactions = "Transactions"
  case reports = "Reports", settings = "Settings"

  var id: String { rawValue }
  var icon: String {
    switch self {
    case .home: "house"
    case .accounts: "wallet.bifold"
    case .investments: "chart.pie"
    case .transactions: "list.bullet"
    case .reports: "chart.bar.xaxis"
    case .settings: "gearshape"
    }
  }
  /// The tab the shared model follows (the figures a page shows depend on it).
  var tab: MoneyrillKit.Tab {
    switch self {
    case .home: .home
    case .accounts: .accounts
    case .investments: .investments
    case .transactions: .transactions
    case .reports: .reports
    case .settings: .settings
    }
  }
}

/// The Mac window once the server runs: sign in to it with the iPhone app's model and screens, then a sidebar.
struct NativeRoot: View {
  let url: URL
  @ObservedObject var backups: BackupModel
  @State private var model = AppModel()
  @State private var section: MacSection? = .home
  @State private var connectError: String?
  @State private var linking: LinkRequest?
  @AppStorage("firstRunDone") private var firstRunDone = false
  @State private var showFirstRun = false

  /// A list that fills a wide window reads badly: keep these screens to the width of a column (Home, a grid, uses all of it).
  private static let listWidth: CGFloat = 980

  private var origin: String { url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }

  var body: some View {
    Group {
      if let connectError {
        failure(connectError)
      } else {
        switch model.phase {
        case .server, .connecting:
          ProgressView("Connecting…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unreachable(let message):
          failure(message)
        case .signIn(let configured):
          SignInScreen(configured: configured).frame(maxWidth: 520).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .signedIn:
          split
        }
      }
    }
    .background(.page)
    .environment(model)
    .environment(\.money, model.money)
    .preferredColorScheme(model.appearance.colorScheme)
    .task(id: url) { await connect() }
    #if DEBUG
      // Development only (never in a release build): sign in with MONEYRILL_DEBUG_PASSPHRASE (a throwaway database),
      // open MONEYRILL_SECTION, skip the welcome sheet. Lets screens be looked at without clicking through.
      .task(id: model.phase) {
        let env = ProcessInfo.processInfo.environment
        if case .signIn(let configured) = model.phase, let pass = env["MONEYRILL_DEBUG_PASSPHRASE"] {
          // Unstructured: the sign-in must not be cancelled when the screen it started on goes away.
          Task { try? await model.signIn(passphrase: pass, creating: !configured) }
        }
      }
      .onAppear {
        let env = ProcessInfo.processInfo.environment
        if let name = env["MONEYRILL_SECTION"], let s = MacSection(rawValue: name) { section = s; model.tab = s.tab }
        if env["MONEYRILL_SKIP_FIRSTRUN"] == "true" { firstRunDone = true; showFirstRun = false }
      }
    #endif
    .onAppear { if !firstRunDone { showFirstRun = true } }
    .sheet(isPresented: $showFirstRun) { FirstRunView(backups: backups) { firstRunDone = true; showFirstRun = false } }
  }

  private var split: some View {
    NavigationSplitView {
      List(MacSection.allCases, selection: $section) { item in
        Label(item.rawValue, systemImage: item.icon).tag(item)
      }
      .navigationSplitViewColumnWidth(min: 170, ideal: 200)
      .safeAreaInset(edge: .top) {
        Wordmark().fixedSize().padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
      }
    } detail: {
      Group {
        switch section ?? .home {
        case .home:
          NavigationStack { HomeScreen() }
        case .accounts:
          NavigationStack { AccountsScreen() }.frame(maxWidth: Self.listWidth)
        case .investments:
          NavigationStack { InvestmentsScreen() }.frame(maxWidth: Self.listWidth)
        case .transactions:
          NavigationStack { TransactionsScreen() }.frame(maxWidth: Self.listWidth)
        case .reports:
          NavigationStack { ReportsScreen() }.frame(maxWidth: Self.listWidth)
        case .settings:
          MacSettings()
        }
      }
      .frame(maxWidth: .infinity)
      .id(section)
      .modifier(NoticeToast())
    }
    .tint(.sage)
    .onChange(of: section) { _, new in model.tab = (new ?? .home).tab }
    .environment(\.connectBank, ConnectBankAction { linking = LinkRequest(connection: $0) })
    .sheet(item: $linking) { request in
      LinkSheet(origin: url, connection: request.connection) { result in
        linking = nil
        guard result["ok"] as? Bool == true else {
          if let error = result["error"] as? String { model.error = error }
          return
        }
        model.notice = request.connection == nil ? "Bank connected" : "Reconnected"
        Task { await model.load() }
      }
    }
  }

  private func failure(_ message: String) -> some View {
    VStack(spacing: 12) {
      Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
      Text(message).multilineTextAlignment(.center).frame(maxWidth: 420)
      Button("Try again") { Task { await connect() } }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  /// Points the model at this app's own server (its address can change after a restart), or rechecks the session.
  private func connect() async {
    connectError = nil
    do {
      if model.serverOrigin != origin {
        try await model.connect(to: origin)
      } else {
        await model.start()
      }
    } catch is CancellationError {
    } catch {
      connectError = error.localizedDescription
    }
  }
}

/// A request to connect (connection nil) or reconnect a bank.
struct LinkRequest: Identifiable {
  let id = UUID()
  let connection: String?
}
