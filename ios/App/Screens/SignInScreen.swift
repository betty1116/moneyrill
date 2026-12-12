import MoneyrillKit
import SwiftUI

/// Enter the passphrase, or choose one the first time (src/components/LoginPage.tsx).
struct SignInScreen: View {
  /// Same minimum as the server, which checks it again.
  private static let minimumLength = 12

  @Environment(AppModel.self) private var model
  let configured: Bool
  @State private var passphrase = ""
  @State private var repeated = ""
  @State private var error: String?
  @State private var busy = false

  private var ready: Bool {
    configured ? !passphrase.isEmpty : passphrase.count >= Self.minimumLength && passphrase == repeated
  }

  var body: some View {
    EntryForm(footer: model.health.map { versionLabel($0.version) }) {
      Section {
        SecureField(configured ? "Passphrase" : "New passphrase", text: $passphrase)
          .textContentType(configured ? .password : .newPassword)
          .submitLabel(.go)
          .onSubmit(submit)
          .accessibilityIdentifier("passphrase")
        if !configured {
          SecureField("Repeat the passphrase", text: $repeated)
            .textContentType(.newPassword)
            .accessibilityIdentifier("repeat")
        }
      } header: {
        HStack {
          Text(configured ? "Sign in" : "Create a passphrase")
          if model.isStaging { Badge(text: "STAGING", kind: .warning) }
        }
      } footer: {
        if configured {
          Text("Enter your passphrase to continue.")
        } else {
          Text(
            !repeated.isEmpty && passphrase != repeated
              ? "The passphrases do not match."
              : "Choose a passphrase of at least \(Self.minimumLength) characters to protect your money; you will use it to sign in from every device."
          )
        }
      }
      if let error { ErrorSection(message: error) }
      Section {
        PrimaryButton(
          busy ? (configured ? "Checking…" : "Saving…") : (configured ? "Sign in" : "Create passphrase"), action: submit
        )
        .disabled(busy || !ready)
      }
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      Section {
        Button("Use a different server") { Task { await model.changeServer() } }
          .frame(maxWidth: .infinity)
      }
    }
  }

  private func submit() {
    guard ready, !busy else { return }
    busy = true
    error = nil
    Task {
      do {
        try await model.signIn(passphrase: passphrase, creating: !configured)
        passphrase = ""
        repeated = ""
      } catch {
        self.error = error.localizedDescription
      }
      busy = false
    }
  }
}

/// e.g. "v c4ad6c8 · built Oct 3, 5:34 PM"
func versionLabel(_ version: Health.Version) -> String {
  let built = version.builtAt.flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
  let when = built.map { " · built \($0.formatted(.dateTime.month(.abbreviated).day().hour().minute()))" }
  return "v \(version.commit)\(when ?? "")"
}
