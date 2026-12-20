import MoneyrillKit
import SwiftUI
import WebKit

/// The sections in the sidebar. Native ones use the iPhone app's SwiftUI screens (shared); the others still show the
/// web app's page in a web view until they are native too.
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
  var isNative: Bool { self == .home }
  /// The web app's page for this section.
  var webPath: String { rawValue.lowercased() }
}

/// The Mac window once the server runs: sign in to it with the iPhone app's model and screens, then a sidebar.
struct NativeRoot: View {
  let url: URL
  @ObservedObject var backups: BackupModel
  @State private var model = AppModel()
  @State private var section: MacSection? = .home
  @State private var connectError: String?
  /// The web view sections are signed in with the native session (one sign-in for both).
  @State private var webSignedIn = false
  @StateObject private var web = WebModel()
  @AppStorage("firstRunDone") private var firstRunDone = false
  @State private var showFirstRun = false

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
      let current = section ?? .home
      if current.isNative {
        NavigationStack { HomeScreen() }
          .modifier(NoticeToast())
      } else if webSignedIn {
        AppWebView(url: url.appendingPathComponent(current.webPath), model: web)
          .id(current)
          .sheet(item: $web.popup) { popup in
            VStack(spacing: 0) {
              HStack { Spacer(); Button("Close") { web.popup = nil }.keyboardShortcut(.cancelAction) }.padding(8)
              PopupView(popup: popup).frame(minWidth: 560, minHeight: 640)
            }
          }
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .tint(.sage)
    .task { await shareSessionWithWeb() }
    .onChange(of: section) { _, new in if new == .home { model.tab = .home } }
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

  /// The web view gets the native session as its cookie, so the sections that are still web pages need no second
  /// sign-in. The token stays in the Keychain and this app's web view; it never leaves the Mac.
  private func shareSessionWithWeb() async {
    if let token = KeychainSessionStore().token(for: origin),
      let cookie = HTTPCookie(properties: [.name: "sw_session", .value: token, .domain: url.host ?? "localhost", .path: "/"])
    {
      await WKWebsiteDataStore.default().httpCookieStore.setCookie(cookie)
    }
    webSignedIn = true
  }
}
