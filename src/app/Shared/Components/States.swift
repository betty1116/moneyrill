import SwiftUI

struct EmptyNote: View {
  let text: String
  var title = "No data here yet"

  var body: some View {
    ContentUnavailableView(title, systemImage: "square.3.layers.3d", description: Text(text))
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

/// The main action of a screen: the system's prominent button in the theme's ink.
struct PrimaryButton: View {
  let title: String
  let action: () -> Void

  init(_ title: String, action: @escaping () -> Void) {
    self.title = title
    self.action = action
  }

  var body: some View {
    Button(action: action) {
      Text(title).fontWeight(.medium).foregroundStyle(.onInk).frame(maxWidth: .infinity)
    }
    .buttonStyle(.borderedProminent)
    .controlSize(.large)
    .tint(.ink)
  }
}
