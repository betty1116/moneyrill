import SwiftUI

@main
struct MoneyrillApp: App {
  var body: some Scene {
    WindowGroup {
      #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-gallery") {
          Gallery()
        } else {
          Wordmark(size: 44)
        }
      #else
        Wordmark(size: 44)
      #endif
    }
  }
}
