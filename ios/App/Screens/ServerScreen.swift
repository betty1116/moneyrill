import MoneyrillKit
import SwiftUI

/// First run: where is your Moneyrill?
struct ServerScreen: View {
  @Environment(AppModel.self) private var model
  @State private var address = AppModel.suggestedServer
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    EntryForm {
      Section {
        TextField("https://money.example.com", text: $address)
          .textContentType(.URL)
          .keyboardType(.URL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.go)
          .onSubmit(connect)
          .accessibilityIdentifier("server")
      } header: {
        Text("Server address")
      } footer: {
        Text("Enter the address of your Moneyrill server.")
      }
      if let error { ErrorSection(message: error) }
      Section {
        PrimaryButton(busy ? "Connecting…" : "Connect", action: connect)
          .disabled(busy || address.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
    }
  }

  private func connect() {
    guard !busy else { return }
    busy = true
    error = nil
    Task {
      do {
        try await model.connect(to: address)
      } catch {
        self.error = error.localizedDescription
      }
      busy = false
    }
  }
}

/// The screens before sign-in: the wordmark over a system form.
struct EntryForm<Content: View>: View {
  var footer: String?
  @ViewBuilder let content: Content

  var body: some View {
    Form {
      Section {
        Wordmark(size: 44).frame(maxWidth: .infinity)
      }
      .listRowBackground(Color.clear)
      content
      if let footer {
        Section {
        } footer: {
          Text(footer).frame(maxWidth: .infinity)
        }
      }
    }
    .scrollContentBackground(.hidden)
    .scrollDismissesKeyboard(.interactively)
    .background(.page)
    .tint(.sage)
  }
}

struct ErrorSection: View {
  let message: String

  var body: some View {
    Section {
      Label {
        Text(message).accessibilityIdentifier("error")
      } icon: {
        Image(systemName: "exclamationmark.triangle")
      }
      .foregroundStyle(.negative)
    }
  }
}
