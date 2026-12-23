import SwiftUI

/// Settings → Backups: the last one, making one now, and the recovery key.
struct BackupView: View {
  @ObservedObject var model: BackupModel

  private static let when: DateFormatter = {
    let f = DateFormatter()
    f.dateStyle = .medium
    f.timeStyle = .short
    return f
  }()

  private var last: (title: String, note: String) {
    guard let newest = model.items.first else {
      return ("No backup yet", "One is made each day while Moneyrill is open, and when it opens after a missed day.")
    }
    let size = ByteCountFormatter.string(fromByteCount: newest.size, countStyle: .file)
    return ("Last backup: \(Self.when.string(from: newest.time))", "\(size) · \(model.items.count) kept")
  }

  var body: some View {
    SettingsCards {
      SettingsCard(
        icon: "clock.arrow.circlepath", title: "Backups",
        description: "Made each day while Moneyrill is open, and encrypted on this Mac."
      ) {
        if !model.lastError.isEmpty {
          Label(model.lastError, systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(.warningText).fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 12)
        }
        ThisMacRow(title: last.title, note: last.note) {
          Button(model.running ? "Backing up…" : "Back up now") { model.backUpNow() }
            .buttonStyle(.settingsPrimary)
            .disabled(model.running)
        }
        ThisMacRow(
          title: "Recovery key",
          note: "Opens your backups, and brings your bank connections back if this Mac or its Keychain is lost. Keep it in your password manager, away from the backups."
        ) {
          Button("Copy key") { model.copyKey() }
        }
        ThisMacRow(title: "Backup files") {
          Button("Show in Finder") { NSWorkspace.shared.open(model.folder) }
        }
      }
    }
    .task {
      while !Task.isCancelled {
        await model.refresh()
        try? await Task.sleep(for: .seconds(5))
      }
    }
  }
}
