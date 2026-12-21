// websnap URL OUT.png WIDTHxHEIGHT COOKIEFILE [DELAY] [SCRIPT]: a page in dark mode, drawn by WebKit off screen.
// SCRIPT runs after the page has loaded (to open a drawer), two seconds before the picture.
import AppKit
import WebKit

let a = CommandLine.arguments
let url = URL(string: a[1])!
let out = a[2]
let dims = a[3].split(separator: "x").map { CGFloat(Double($0)!) }
let cookieLine = (try? String(contentsOfFile: a[4], encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
let delay = a.count > 5 ? Double(a[5])! : 4
let script = a.count > 6 ? a[6] : ""

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: dims[0], height: dims[1]), styleMask: [.borderless],
  backing: .buffered, defer: false)
window.appearance = NSAppearance(named: .darkAqua)
let config = WKWebViewConfiguration()
config.websiteDataStore = .nonPersistent()
let web = WKWebView(frame: window.contentView!.bounds, configuration: config)
web.appearance = NSAppearance(named: .darkAqua)
window.contentView!.addSubview(web)

let parts = cookieLine.split(separator: "=", maxSplits: 1).map(String.init)
let cookie = HTTPCookie(properties: [
  .name: parts[0], .value: parts.count > 1 ? parts[1] : "", .domain: url.host!, .path: "/",
])!
config.websiteDataStore.httpCookieStore.setCookie(cookie) {
  web.load(URLRequest(url: url))
  DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
    if !script.isEmpty { web.evaluateJavaScript(script) }
    DispatchQueue.main.asyncAfter(deadline: .now() + (script.isEmpty ? 0 : 2)) {
    let snap = WKSnapshotConfiguration()
    web.takeSnapshot(with: snap) { image, error in
      guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
        let png = rep.representation(using: .png, properties: [:])
      else { print("snapshot failed: \(String(describing: error))"); exit(1) }
      try! png.write(to: URL(fileURLWithPath: out))
      print(out)
      exit(0)
    }
    }
  }
}
app.run()
