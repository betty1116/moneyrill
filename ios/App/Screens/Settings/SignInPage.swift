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
    #if os(macOS)
      SettingsCards {
        SettingsCard(
          icon: "key", title: "Change passphrase",
          description: "Changing it signs every other device out. You stay signed in here."
        ) {
          VStack(alignment: .leading, spacing: 14) {
            if let error { Text(error).font(.caption).foregroundStyle(.negative) }
            field("Current passphrase", $current, .password)
            field("New passphrase", $passphrase, .newPassword)
            field("Repeat the new passphrase", $again, .newPassword)
            Fineprint("At least \(Self.minimumLength) characters.")
            SettingsButtons {
              Button(busy ? "Saving…" : "Change passphrase") { save() }.disabled(!ready || busy)
                .buttonStyle(.settingsPrimary)
            }
            if done { Label("Passphrase changed. Other devices were signed out.", systemImage: "checkmark").font(.caption) }
          }
          .frame(maxWidth: 510, alignment: .leading)
        }
      }
    #else
      phone
    #endif
  }

  #if os(macOS)
    private func field(_ label: String, _ text: Binding<String>, _ type: NSTextContentType) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        Text(label).font(.caption).foregroundStyle(.mutedText)
        // The label is above the field, as on the web, so the field has no placeholder.
        SecureField("", text: text).textContentType(type).accessibilityLabel(label)
      }
    }
  #endif

  private var phone: some View {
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
