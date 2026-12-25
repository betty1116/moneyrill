import MoneyrillKit
import SwiftUI
import WebKit

/// Provides `connectBank` to the screens below it and shows the Link sheet over them. A sheet cannot be shown over one that
/// is already open, so the Settings sheet gets a host of its own.
struct LinkSheetHost: ViewModifier {
  private struct Request: Identifiable {
    let id = UUID()
    /// The connection to reconnect; nil connects a new one.
    let connection: String?
  }

  @Environment(AppModel.self) private var model
  @State private var linking: Request?

  func body(content: Content) -> some View {
    content
      .environment(\.connectBank, ConnectBankAction { linking = Request(connection: $0) })
      .sheet(item: $linking) { request in
        if let origin = model.serverOrigin.flatMap(URL.init) {
          LinkSheet(origin: origin, connection: request.connection, cookie: model.client?.webCookie()) { result in
            linking = nil
            guard result["ok"] as? Bool == true else {
              if let error = result["error"] as? String { model.error = error }
              return
            }
            model.notice = request.connection == nil ? "Bank connected" : "Reconnected"
            Task { await model.load() }
          }
          // A sheet does not inherit these from the window.
          .preferredColorScheme(model.appearance.colorScheme)
          .tint(.sage)
        }
      }
  }
}

/// Connect a bank, or reconnect one, inside the app, as the Mac app does: the server's small /plaid/link page runs Plaid
/// Link in a web view, and a bank's own sign-in page opens in a second sheet over it. The page reports back: connected,
/// cancelled or why not.
private struct LinkSheet: View {
  let origin: URL
  let connection: String?
  /// This app's sign-in: a web view has its own cookies, so the page would otherwise be refused ("Sign in required").
  let cookie: HTTPCookie?
  /// Called with the page's result, and closes the sheet.
  let finished: ([String: Any]) -> Void
  @State private var popup: LinkPopup?

  private var page: URL {
    let url = origin.appending(path: "plaid/link")
    guard let connection else { return url }
    return url.appending(queryItems: [URLQueryItem(name: "connection", value: connection)])
  }

  var body: some View {
    NavigationStack {
      LinkWebView(page: page, cookie: cookie, popup: $popup, finished: finished)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(connection == nil ? "Connect a bank" : "Reconnect")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { finished(["ok": false, "cancelled": true]) }
          }
        }
    }
    // A swipe must not throw away a half-finished bank sign-in.
    .interactiveDismissDisabled()
    .sheet(item: $popup) { popup in
      NavigationStack {
        PopupView(popup: popup)
          .ignoresSafeArea(edges: .bottom)
          .navigationBarTitleDisplayMode(.inline)
          .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { self.popup = nil } } }
      }
      .interactiveDismissDisabled()
    }
  }
}

/// A window Plaid Link (or a bank's sign-in) asked to open. Link needs it for banks that sign in on their own page.
private struct LinkPopup: Identifiable {
  let id = UUID()
  let webView: WKWebView
}

extension WKNavigationActionPolicy {
  /// Load the page here even when an installed app claims its address (WebKit's "allow without trying app link", which has
  /// no public name; browsers use it too). Chase's app would take over the sign-in and then return to Safari, not to this app.
  fileprivate static let allowInThisApp = WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow
}

private struct LinkWebView: UIViewRepresentable {
  let page: URL
  let cookie: HTTPCookie?
  @Binding var popup: LinkPopup?
  let finished: ([String: Any]) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(origin: page, popup: $popup, finished: finished) }

  func makeUIView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    // Nothing is kept on the phone: the sign-in stays in the Keychain, and this copy goes away with the sheet.
    config.websiteDataStore = .nonPersistent()
    config.preferences.javaScriptCanOpenWindowsAutomatically = true
    // Identify as Safari (it is Safari's engine): banks such as Chase refuse a web view that does not. Pop-ups inherit it.
    config.applicationNameForUserAgent = "Version/\(UIDevice.current.systemVersion) Mobile/15E148 Safari/604.1"
    config.userContentController.add(context.coordinator, name: "link")
    let web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = context.coordinator
    web.uiDelegate = context.coordinator
    let request = URLRequest(url: page)
    if let cookie {
      config.websiteDataStore.httpCookieStore.setCookie(cookie) { web.load(request) }
    } else {
      web.load(request)
    }
    return web
  }

  func updateUIView(_ web: WKWebView, context: Context) {}

  final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let origin: URL
    let popup: Binding<LinkPopup?>
    let finished: ([String: Any]) -> Void
    private let popupPages = PopupPages()

    init(origin: URL, popup: Binding<LinkPopup?>, finished: @escaping ([String: Any]) -> Void) {
      self.origin = origin
      self.popup = popup
      self.finished = finished
    }

    /// Only the server's own page may report: a pop-up inherits the handler, and shows a bank's site.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
      guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.host == origin.host,
        let body = message.body as? [String: Any]
      else { return }
      finished(body)
    }

    /// A tapped link to anywhere else opens in the browser; Plaid Link's own frames and scripts load here.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
      guard action.navigationType == .linkActivated, let target = action.request.url,
        ["http", "https"].contains(target.scheme ?? ""), target.host != origin.host || target.port != origin.port
      else { return .allowInThisApp }
      await UIApplication.shared.open(target)
      return .cancel
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
      finished(["ok": false, "error": error.localizedDescription])
    }

    func webView(
      _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
      windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
      let web = WKWebView(frame: .zero, configuration: configuration)
      web.uiDelegate = self
      web.navigationDelegate = popupPages
      popup.wrappedValue = LinkPopup(webView: web)
      return web
    }

    /// The bank's page is done and closes itself.
    func webViewDidClose(_ webView: WKWebView) { popup.wrappedValue = nil }
  }
}

/// Keeps every page of a bank's sign-in in the pop-up.
private final class PopupPages: NSObject, WKNavigationDelegate {
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
    .allowInThisApp
  }
}

private struct PopupView: UIViewRepresentable {
  let popup: LinkPopup
  func makeUIView(context: Context) -> WKWebView { popup.webView }
  func updateUIView(_ web: WKWebView, context: Context) {}
}
