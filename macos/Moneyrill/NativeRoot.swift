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
  @EnvironmentObject private var thisMac: ThisMac
  @ObservedObject private var setup = Setup.shared
  @State private var model = AppModel(defaults: AppDefaults.store, store: AppDefaults.sessions)
  @State private var section: MacSection? = .home
  @State private var connectError: String?
  @State private var linking: LinkRequest?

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
        case .signIn(let configured) where setup.showing != nil:
          SetupSteps(step: setup.showing ?? .passphrase, signIn: configured)
        case .signIn(let configured):
          SignInScreen(configured: configured).frame(maxWidth: 520).frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
              Button("This Mac's settings", systemImage: "gearshape") { thisMac.showingSheet = true }
                .buttonStyle(SettingsButtonStyle()).padding(20)
            }
        case .signedIn:
          if let step = setup.showing { SetupSteps(step: step, signIn: nil) } else { split }
        }
      }
    }
    .background(.page)
    .environment(\.connectBank, ConnectBankAction { linking = LinkRequest(connection: $0) })
    .sheet(item: $linking) { request in
      LinkSheet(origin: url, connection: request.connection, cookie: model.client?.webCookie()) { result in
        linking = nil
        guard result["ok"] as? Bool == true else {
          if let error = result["error"] as? String { model.error = error }
          return
        }
        if setup.showing == nil { model.notice = request.connection == nil ? "Bank connected" : "Reconnected" }
        Task { await model.load() }
      }
    }
    // A holding opens in the web's drawer, over the whole window (the top bar too).
    .sidePanel(
      isPresented: Binding(
        get: { model.input.openSecurity != nil }, set: { if !$0 { model.input.openSecurity = nil } })
    ) { SecurityPanel() }
    .sidePanel(
      isPresented: Binding(
        get: { model.drawer != nil }, set: { if !$0 { model.drawer?.onClose(); model.drawer = nil } })
    ) {
      if let drawer = model.drawer {
        TransactionDetailSheet(
          transaction: drawer.transaction, categories: drawer.categories, onSaved: drawer.onSaved,
          onDeleted: drawer.onDeleted
        )
        .id(drawer.transaction.id)
        .environment(\.dismissPanel) { model.drawer?.onClose(); model.drawer = nil }
      }
    }
    .environment(model)
    .environment(\.money, model.money)
    .preferredColorScheme(model.appearance.colorScheme)
    .task(id: url) { await connect() }
    .onChange(of: model.phase, initial: true) {
      followSetup()
      followRequest()
    }
    .onChange(of: thisMac.request) { followRequest() }
    .onChange(of: connectError) { followRequest() }
    #if DEBUG
      // Development only (never in a release build): sign in with MONEYRILL_DEBUG_PASSPHRASE (a throwaway database),
      // open MONEYRILL_SECTION, skip the welcome sheet. Lets screens be looked at without clicking through.
      .task(id: model.phase) {
        let env = ProcessInfo.processInfo.environment
        // MONEYRILL_SIGNED_OUT=true signs out again once signed in, to look at the sign-in screen of a set-up app.
        if case .signedIn = model.phase, env["MONEYRILL_SIGNED_OUT"] == "true" {
          await model.signOut()
          // MONEYRILL_OPEN_SHEET=thisMac asks for Settings while signed out, as ⌘, does.
          if env["MONEYRILL_OPEN_SHEET"] == "thisMac" { thisMac.request = .open }
          DebugRender.scheduleIfRequested()
          return
        }
        if case .signedIn = model.phase, let name = env["MONEYRILL_SECTION"], let s = MacSection(rawValue: name) {
          section = s
          model.tab = s.tab
          if let page = env["MONEYRILL_REPORT_PAGE"].flatMap(ReportPage.init(rawValue:)) { model.reportPage = page }
          // Once more after the data has loaded: the first choice can be overtaken while the app is still starting.
          Task {
            try? await Task.sleep(for: .seconds(6))
            section = s
            model.tab = s.tab
            // MONEYRILL_OPEN_SHEET=connectBank opens the bank window (without Plaid keys it says they are missing);
            // MONEYRILL_HISTORY=<category name> opens that category's history (on Reports);
            // MONEYRILL_MERCHANT=<name> opens that merchant's spending history (on Reports);
            // MONEYRILL_OPEN_HOLDING=<symbol> opens that holding (on Investments).
            if env["MONEYRILL_OPEN_SHEET"] == "connectBank" { linking = LinkRequest(connection: nil) }
            if let name = env["MONEYRILL_HISTORY"],
              let category = try? await model.client?.categories().categories.first(where: { $0.name == name })
            {
              model.historyTarget = HistoryTarget(categoryID: category.id, type: category.type, scope: model.reportScope)
            }
            if let name = env["MONEYRILL_MERCHANT"] {
              model.historyTarget = HistoryTarget(merchant: name, type: .expense, scope: model.reportScope)
            }
            if let symbol = env["MONEYRILL_OPEN_HOLDING"] {
              model.input.openSecurity = model.derived?.positions.first { $0.symbol == symbol }?.securityKey
            }
          }
          DebugRender.scheduleIfRequested()
        }
        if case .signIn(let configured) = model.phase, let pass = env["MONEYRILL_DEBUG_PASSPHRASE"],
          !(configured && env["MONEYRILL_SIGNED_OUT"] == "true")
        {
          // Unstructured: the sign-in must not be cancelled when the screen it started on goes away.
          Task { try? await model.signIn(passphrase: pass, creating: !configured) }
        }
      }
    #endif
  }

  /// The web app's layout: a top bar with the pages, then the page.
  private var split: some View {
    VStack(spacing: 0) {
      // The window's title bar is hidden: ignore its inset and pad by a fixed amount, so the bar sits at the same height on
      // every tab (the inset differed from tab to tab).
      MacTopBar(section: $section).padding(.top, 32)
      if setup.flow.step == .demo && Backend.mode == .sandbox { DemoBanner().padding(.horizontal, 32).padding(.top, 12) }
      Group {
        switch section ?? .home {
        case .home:
          NavigationStack { HomeScreen(notice: AnyView(FinishSetupCard())).toolbarBackgroundVisibility(.hidden, for: .windowToolbar) }
        case .accounts:
          NavigationStack { AccountsScreen().toolbarBackgroundVisibility(.hidden, for: .windowToolbar) }
        case .investments:
          NavigationStack { InvestmentsScreen().toolbarBackgroundVisibility(.hidden, for: .windowToolbar) }
        case .transactions:
          NavigationStack { TransactionsScreen().toolbarBackgroundVisibility(.hidden, for: .windowToolbar) }
        case .reports:
          NavigationStack { ReportsScreen().toolbarBackgroundVisibility(.hidden, for: .windowToolbar) }
        case .settings:
          NavigationStack { MacSettings().toolbarBackgroundVisibility(.hidden, for: .windowToolbar) }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .id(section)
      .modifier(NoticeToast())
    }
    .tint(.sage)
    .ignoresSafeArea(.container, edges: .top)
    // The bar is the window's top: no title text, and the title bar takes the page's colour.
    .toolbar(removing: .title)
    // The title bar keeps its window buttons (close, minimize, zoom) but shows nothing else: the top bar below is the
    // window's top, and its height does not depend on the tab.
    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    .onChange(of: section) { _, new in model.tab = (new ?? .home).tab }
    // A link inside a page (Home's "Reports →") changes the shared tab: follow it.
    .onChange(of: model.tab) { _, tab in
      if let s = MacSection.allCases.first(where: { $0.tab == tab }), s != section { section = s }
    }
  }

  private func failure(_ message: String) -> some View {
    VStack(spacing: 12) {
      Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
      Text(message).multilineTextAlignment(.center).frame(maxWidth: 420)
      HStack {
        Button("Try again") { Task { await connect() } }
        Button("This Mac's settings") { thisMac.showingSheet = true }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  /// The server knows whether there is a passphrase; setup goes by that, not only by what it saved.
  private func followSetup() {
    switch model.phase {
    case .signIn(let configured): setup.flow.follow(serverHasPassphrase: configured)
    case .signedIn:
      setup.flow.follow(serverHasPassphrase: true)
      if setup.chooseBankNext {
        setup.chooseBankNext = false
        linking = LinkRequest(connection: nil)
      }
    default: break
    }
  }

  /// Settings was asked for (⌘, the menu bar, or coming back after a restart): show it, or say it cannot be shown.
  /// While still connecting the request waits.
  private func followRequest() {
    guard thisMac.request != nil else { return }
    if setup.flow.isGuiding, connectError == nil {
      thisMac.request = nil // setup has the window; Settings comes after it
      return
    }
    setup.revisiting = nil
    if connectError != nil { return thisMac.settingsUnavailable() }
    switch model.phase {
    case .signedIn:
      section = .settings
      model.tab = .settings
      thisMac.request = nil
    case .signIn, .unreachable: thisMac.settingsUnavailable()
    case .server, .connecting: break
    }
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
