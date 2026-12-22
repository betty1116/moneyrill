import AppKit
import SwiftUI

/// Settings → Move in: brings another Moneyrill installation (the Docker version, or another Mac) into this one, from one
/// of its encrypted backups. Only into an empty installation.
struct ImportView: View {
  @EnvironmentObject private var thisMac: ThisMac
  @State private var confirming = false

  private var ready: Bool {
    !thisMac.importing && thisMac.importFile != nil && !thisMac.importBackupKey.isEmpty && thisMac.otherStopped
  }

  var body: some View {
    SettingsCards {
      SettingsCard(
        icon: "square.and.arrow.down", title: "Move in",
        description: "Bring in another Moneyrill from one of its encrypted backups. This one must still be empty."
      ) {
        if let result = thisMac.importResult {
          Label(result.message, systemImage: result.ok ? "checkmark" : "exclamationmark.triangle")
            .font(.caption).foregroundStyle(result.ok ? Color.sage : Color.warningText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 14)
        }
        step(1, "Choose a backup", "From the Docker version (scripts/backup.sh) or another Mac.") {
          HStack(spacing: 12) {
            Button("Choose backup…") { thisMac.chooseImportFile() }
            Text(thisMac.importFile?.lastPathComponent ?? "No file chosen")
              .font(.caption).foregroundStyle(.mutedText).lineLimit(1).truncationMode(.middle)
          }
        }
        step(2, "Enter its keys", ImportKeys.note) {
          HStack(alignment: .top, spacing: 14) {
            DialogField(label: ImportKeys.recovery) {
              SecureField("Recovery key", text: $thisMac.importBackupKey, prompt: Text(""))
            }
            DialogField(label: ImportKeys.bank) {
              SecureField("Bank key", text: $thisMac.importTokenKey, prompt: Text(""))
            }
          }
        }
        step(3, "Stop the other one syncing", "Two installations must never sync the same bank connections.") {
          // Its own label: the card's rows would push the box to the far side.
          HStack(spacing: 8) {
            Toggle("I have stopped it for good", isOn: $thisMac.otherStopped).toggleStyle(.checkbox).labelsHidden()
            Text("I have stopped it for good").font(.caption)
              .onTapGesture { thisMac.otherStopped.toggle() }
              .accessibilityHidden(true)
          }
        }
        HStack {
          Spacer()
          Button(thisMac.importing ? "Importing…" : "Import") { confirming = true }
            .buttonStyle(.settingsPrimary).disabled(!ready)
        }
        .padding(.top, 6)
      }
    }
    .alert("Import this backup?", isPresented: $confirming) {
      Button("Import") { thisMac.runImport() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Moneyrill restarts. The other installation's bank connections will sync from this Mac from now on.")
    }
  }

  private func step<Content: View>(
    _ number: Int, _ title: String, _ note: String, @ViewBuilder content: () -> Content
  ) -> some View {
    HStack(alignment: .top, spacing: 16) {
      Text("\(number)").font(.caption.weight(.semibold)).foregroundStyle(.sage)
        .frame(width: 28, height: 28).background(Color.sage.opacity(0.14), in: Circle())
      VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.subheadline.weight(.medium))
          Text(note).font(.caption).foregroundStyle(.mutedText)
        }
        content()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, 16)
    .overlay(alignment: .top) { if number > 1 { Rectangle().fill(.hairline).frame(height: 1) } }
  }
}

/// What the two key fields are called, here and in the setup guide.
@MainActor
enum ImportKeys {
  private static var file: String { Backend.mode == .production ? "production.key" : "token.key" }
  static let recovery = "Recovery key (backup.key in Docker)"
  static var bank: String { "Bank key (\(file), Docker only)" }
  static var note: String {
    "From another Mac: only its recovery key. From Docker: backup.key and \(file), in its secrets folder."
  }
}
