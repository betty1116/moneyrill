import AppKit
import SwiftUI
import WebKit

/// A window Plaid Link (or a bank's sign-in) asked to open. Link needs it for banks that sign in on their own page.
final class PopupWindow: ObservableObject, Identifiable {
    let id = UUID()
    let webView: WKWebView
    init(webView: WKWebView) { self.webView = webView }
}

final class WebModel: ObservableObject {
    @Published var popup: PopupWindow?
    @Published var loadFailed: String?
}

/// The Moneyrill web UI, served by the local server. Only that address stays in this view: a link to anywhere else
/// opens in the default browser. Plaid Link's pop-up opens in a sheet, with the configuration WebKit handed over.
struct AppWebView: NSViewRepresentable {
    /// A page can call `window.webkit.messageHandlers.link.postMessage(x)`: this receives x (the Plaid link page's result).
    var onLinkMessage: (([String: Any]) -> Void)?
    /// This Mac's Safari version, for the user agent (a fixed recent one if it cannot be read).
    static let safariVersion: String = {
        let info = NSDictionary(contentsOfFile: "/Applications/Safari.app/Contents/Info.plist")
        return info?["CFBundleShortVersionString"] as? String ?? "26.0"
    }()
    let url: URL
    let cookie: HTTPCookie?
    @ObservedObject var model: WebModel

    func makeCoordinator() -> Coordinator { Coordinator(origin: url, model: model) }

    final class LinkHandler: NSObject, WKScriptMessageHandler {
        let handle: ([String: Any]) -> Void
        init(_ handle: @escaping ([String: Any]) -> Void) { self.handle = handle }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let body = message.body as? [String: Any] { DispatchQueue.main.async { self.handle(body) } }
        }
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // Nothing is kept on disk: the sign-in stays in the Keychain, and one server's cookie never reaches another
        // (cookies ignore ports).
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        // Identify as Safari (it is Safari's engine): banks such as Chase refuse a web view whose user agent lacks
        // "Version/x Safari/y" and show a "System Requirements" page. Pop-ups inherit this configuration. Checked with a
        // real Chase reconnect (OAuth in the pop-up sheet, back to Plaid, sync).
        config.applicationNameForUserAgent = "Version/\(Self.safariVersion) Safari/605.1.15"
        if let onLinkMessage { config.userContentController.add(LinkHandler(onLinkMessage), name: "link") }
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = false
        let request = URLRequest(url: url)
        if let cookie {
            config.websiteDataStore.httpCookieStore.setCookie(cookie) { web.load(request) }
        } else {
            web.load(request)
        }
        return web
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let origin: URL
        let model: WebModel
        init(origin: URL, model: WebModel) { self.origin = origin; self.model = model }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let target = action.request.url else { return decisionHandler(.cancel) }
            if target.scheme == "about" || (target.host == origin.host && target.port == origin.port) { return decisionHandler(.allow) }
            if action.navigationType == .linkActivated, ["http", "https"].contains(target.scheme ?? "") {
                NSWorkspace.shared.open(target)
                return decisionHandler(.cancel)
            }
            decisionHandler(.allow) // Plaid Link's own frames and scripts
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async { self.model.loadFailed = error.localizedDescription }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            let popup = WKWebView(frame: .zero, configuration: configuration)
            let handler = PopupHandler(model: model)
            popup.navigationDelegate = handler
            popup.uiDelegate = handler
            objc_setAssociatedObject(popup, &PopupHandler.key, handler, .OBJC_ASSOCIATION_RETAIN)
            DispatchQueue.main.async { self.model.popup = PopupWindow(webView: popup) }
            return popup
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = NSAlert()
            alert.messageText = message
            alert.runModal()
            completionHandler()
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }

        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.begin { completionHandler($0 == .OK ? panel.urls : nil) }
        }
    }
}

/// The pop-up's own delegate: it closes the sheet when the page calls window.close().
final class PopupHandler: NSObject, WKNavigationDelegate, WKUIDelegate {
    nonisolated(unsafe) static var key: UInt8 = 0
    let model: WebModel
    init(model: WebModel) { self.model = model }
    func webViewDidClose(_ webView: WKWebView) { DispatchQueue.main.async { self.model.popup = nil } }
}

struct PopupView: NSViewRepresentable {
    let popup: PopupWindow
    func makeNSView(context: Context) -> WKWebView { popup.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
