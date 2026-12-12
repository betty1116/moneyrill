import SwiftUI

struct SignInPage: View {
  private static let minimumLength = 12

  @Environment(AppModel.self) private var model
  @State private var current = ""
  @State private var passphrase = ""
  @State private var again = ""
  @State private var error: String?
  @State private var done = false
  @State private var busy = false

  private var ready: Bool { !current.isEmpty && passphrase.count >= Self.minimumLength && passphrase == again }

  var body: some View {
    Form {
      if let error { ErrorSection(message: error) }
      Section {
        SecureField("Current passphrase", text: $current).textContentType(.password)
        SecureField("New passphrase", text: $passphrase).textContentType(.newPassword)
        SecureField("Repeat the new passphrase", text: $again).textContentType(.newPassword)
      } footer: {
        Text(
          "At least \(Self.minimumLength) characters. Changing it signs every other device out. You stay signed in here.")
      }
      Section {
        Button(busy ? "Saving…" : "Change passphrase") { save() }.disabled(!ready || busy)
        if done { Label("Passphrase changed. Other devices were signed out.", systemImage: "checkmark") }
      }
    }
    .settingsStyle("Sign-in")
  }

  private func save() {
    busy = true
    error = nil
    done = false
    Task {
      do {
        try await model.changePassphrase(current: current, new: passphrase)
        (current, passphrase, again) = ("", "", "")
        done = true
      } catch {
        self.error = error.localizedDescription
      }
      busy = false
    }
  }
}
