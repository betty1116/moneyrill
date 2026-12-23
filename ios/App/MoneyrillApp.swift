import SwiftUI

@main
struct MoneyrillApp: App {
  var body: some Scene {
    WindowGroup {
      #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-gallery") {
          Gallery()
        } else {
          RootView().dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
      #else
        RootView()
          // Beyond this the figures no longer fit a phone's width.
          .dynamicTypeSize(...DynamicTypeSize.accessibility2)
      #endif
    }
  }
}

struct RootView: View {
  @State private var model = AppModel()

  var body: some View {
    Group {
      switch model.phase {
      case .server: ServerScreen()
      case .connecting: LoadingView().background(.page)
      case .unreachable(let message): UnreachableScreen(message: message)
      case .signIn(let configured): SignInScreen(configured: configured)
      case .signedIn: Shell()
      }
    }
    .environment(model)
    .environment(\.money, model.money)
    .preferredColorScheme(model.appearance.colorScheme)
    .task { if model.phase == .connecting { await model.start() } }
    // Hide amounts from the app switcher. A window of its own, so it also covers sheets.
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
      PrivacyCover.show()
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
      PrivacyCover.hide()
    }
  }
}
