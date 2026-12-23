import SwiftUI

/// A branded window over everything while the app is not active.
@MainActor
enum PrivacyCover {
  private static var window: UIWindow?

  static func show() {
    guard window == nil,
      let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
    else { return }
    let cover = UIWindow(windowScene: scene)
    cover.windowLevel = .alert + 1
    cover.rootViewController = UIHostingController(
      rootView: Wordmark(size: 44).frame(maxWidth: .infinity, maxHeight: .infinity).background(.page))
    cover.isHidden = false
    window = cover
  }

  static func hide() {
    window?.isHidden = true
    window = nil
  }
}
