import MoneyrillKit
import SwiftUI

/// Connect a bank, or reconnect one, inside the app: the server's small /plaid/link page runs Plaid Link in a web view, and
/// a bank's own sign-in page opens in a second sheet over it (WebView.swift). The page reports back: connected, cancelled
/// or why not. Checked with a real Chase reconnect.
struct LinkSheet: View {
  let origin: URL
  /// The connection to reconnect; nil connects a new one.
  let connection: String?
  /// This app's sign-in: a web view has its own cookies, so the page would otherwise be refused ("Sign in required").
  let cookie: HTTPCookie?
  /// Called with the page's result, and closes the sheet.
  let finished: ([String: Any]) -> Void
  @StateObject private var web = WebModel()

  private var page: URL {
    var parts = URLComponents(url: origin.appendingPathComponent("plaid/link"), resolvingAgainstBaseURL: false)!
    if let connection { parts.queryItems = [URLQueryItem(name: "connection", value: connection)] }
    return parts.url!
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(connection == nil ? "Connect a bank" : "Reconnect").font(.headline)
        Spacer()
        Button("Cancel") { finished(["ok": false, "cancelled": true]) }.keyboardShortcut(.cancelAction)
      }
      .padding(12)
      Divider()
      AppWebView(onLinkMessage: finished, url: page, cookie: cookie, model: web)
        .sheet(item: $web.popup) { popup in
          VStack(spacing: 0) {
            HStack { Spacer(); Button("Close") { web.popup = nil }.keyboardShortcut(.cancelAction) }.padding(8)
            PopupView(popup: popup).frame(minWidth: 560, minHeight: 640)
          }
        }
    }
    .frame(minWidth: 640, minHeight: 720)
  }
}
