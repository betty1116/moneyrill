import SwiftUI

struct EmptyNote: View {
  let text: String
  var title = "No data here yet"

  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "square.3.layers.3d").font(.title2)
      Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.textColor)
      Text(text).font(.caption).multilineTextAlignment(.center)
    }
    .foregroundStyle(.mutedText)
    .frame(maxWidth: .infinity)
    .padding(.vertical, 40)
  }
}

struct ErrorBanner: View {
  let message: String
  var retry: (() -> Void)?

  var body: some View {
    HStack(spacing: 12) {
      Text(message).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("error")
      if let retry {
        Button("Retry", action: retry).font(.footnote.weight(.semibold)).frame(minHeight: 44)
      }
    }
    .font(.footnote)
    .foregroundStyle(.negative)
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(Color.negative.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
  }
}

struct LoadingView: View {
  var body: some View {
    VStack(spacing: 12) {
      ProgressView()
      Text("Loading your workspace…").font(.subheadline).foregroundStyle(.mutedText)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// The web's primary button: ink on cream, a pill.
struct PrimaryButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.subheadline.weight(.medium))
      .foregroundStyle(.onInk)
      .frame(maxWidth: .infinity, minHeight: 48)
      .background(.ink, in: Capsule())
      .opacity(!enabled ? 0.5 : configuration.isPressed ? 0.85 : 1)
  }
}
