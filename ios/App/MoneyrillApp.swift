import SwiftUI

@main
struct MoneyrillApp: App {
  var body: some Scene {
    WindowGroup {
      Wordmark()
    }
  }
}

/// `money` + italic `rill`, as in the web's top bar.
struct Wordmark: View {
  var body: some View {
    Text(
      "\(Text("money").font(.custom("InstrumentSerif-Regular", size: 44)))\(Text("rill").font(.custom("InstrumentSerif-Italic", size: 44)))"
    )
    .accessibilityLabel("Moneyrill")
  }
}
