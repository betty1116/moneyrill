import MoneyrillKit
import SwiftUI

/// Enter the passphrase, or choose one the first time (src/web/components/LoginPage.tsx).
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
    #if os(macOS)
      card
    #else
      page
    #endif
  }

  #if os(macOS)
    /// The web's sign-in card: the mark, the name, a line, the passphrase labelled above its field, and the button.
    private var card: some View {
      VStack(spacing: 0) {
        Spacer()
        VStack(alignment: .leading, spacing: 14) {
          Image(systemName: "chart.line.uptrend.xyaxis")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.sage)
            .frame(width: 44, height: 44)
            .background(Color.textColor.opacity(0.92), in: Circle())
            .accessibilityHidden(true)
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Wordmark(size: 34)
            if model.isStaging { Badge(text: "STAGING", kind: .warning) }
          }
          Text(
            configured
              ? "Enter your passphrase to continue."
              : !repeated.isEmpty && passphrase != repeated
                ? "The passphrases do not match."
                : "Choose a passphrase of at least \(Self.minimumLength) characters to protect your money; you will use it to sign in from every device."
          )
          .font(.caption).foregroundStyle(.mutedText).fixedSize(horizontal: false, vertical: true)
          field(configured ? "Passphrase" : "New passphrase", $passphrase, id: "passphrase")
          if !configured { field("Repeat the passphrase", $repeated, id: "repeat") }
          if let error { Text(error).font(.caption).foregroundStyle(.negative) }
          Button(action: submit) {
            Text(busy ? (configured ? "Checking…" : "Saving…") : (configured ? "Sign in" : "Create passphrase"))
              .font(.caption.weight(.semibold))
              .frame(maxWidth: .infinity).padding(.vertical, 9)
              .foregroundStyle(Color.page)
              .background(Color.textColor.opacity(ready && !busy ? 0.9 : 0.4), in: Capsule())
          }
          .buttonStyle(.plain)
          .keyboardShortcut(.defaultAction)
          .disabled(busy || !ready)
        }
        .padding(22)
        .frame(width: 300)
        .background(.surface, in: RoundedRectangle(cornerRadius: 22))
        Spacer()
        if let health = model.health {
          Text(versionLabel(health.version)).font(.caption2).foregroundStyle(.mutedText).padding(.bottom, 24)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(.page)
      .tint(.sage)
    }

    private func field(_ label: String, _ text: Binding<String>, id: String) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        Text(label).font(.caption2).foregroundStyle(.mutedText)
        SecureField("", text: text)
          .textFieldStyle(.plain)
          .textContentType(configured ? .password : .newPassword)
          .onSubmit(submit)
          .padding(.horizontal, 12).padding(.vertical, 8)
          .background(Color.mutedSurface, in: Capsule())
          .accessibilityLabel(label)
          .accessibilityIdentifier(id)
      }
    }
  #endif

  #if os(iOS)
    private var page: some View {
      EntryPage(footer: model.health.map { versionLabel($0.version) }) {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 10) {
            if model.justConnected {
              Label("Found your Moneyrill", systemImage: "checkmark")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(.soft, in: Capsule())
            } else {
              Wordmark(size: 34)
            }
            if model.showsDemoBadge { Badge(text: "DEMO", kind: .warning) }
          }
          // Whose passphrase this is: a scanned code could lead anywhere.
          if let origin = model.serverOrigin, let host = URLComponents(string: origin)?.host {
            Text(host).font(.footnote).foregroundStyle(.mutedText).accessibilityIdentifier("serverHost")
          }
        }
        EntryHeading(
          title: configured ? "Enter your passphrase" : "Create a passphrase",
          text: configured
            ? "The one you chose for this Moneyrill."
            : !repeated.isEmpty && passphrase != repeated
              ? "The passphrases do not match."
              : "Choose a passphrase of at least \(Self.minimumLength) characters to protect your money; you will use it to sign in from every device."
        )
        VStack(spacing: 12) {
          field(configured ? "Passphrase" : "New passphrase", $passphrase, id: "passphrase")
          if !configured { field("Repeat the passphrase", $repeated, id: "repeat") }
        }
        if let error { EntryError(message: error) }
        VStack(spacing: 8) {
          PrimaryButton(
            busy ? (configured ? "Checking…" : "Saving…") : (configured ? "Sign in" : "Create passphrase"), action: submit
          )
          .disabled(busy || !ready)
          Button("Use a different server") { Task { await model.changeServer() } }.frame(minHeight: 44)
        }
      }
    }

    private func field(_ label: String, _ text: Binding<String>, id: String) -> some View {
      SecureField(label, text: text)
        .textContentType(configured ? .password : .newPassword)
        .submitLabel(.go)
        .onSubmit(submit)
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
        .background(.surface, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier(id)
    }
  #endif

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
