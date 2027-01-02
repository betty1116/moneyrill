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
        ThisMacRow(title: "This Mac", note: last.title + " · " + last.note) {
          Button(model.running ? "Backing up…" : "Back up now") { model.backUpNow() }
            .buttonStyle(.settingsPrimary)
            .disabled(model.running)
        }
        ThisMacRow(
          title: "Second copy",
          note: model.copyFolder.map { folder in
            folder.path + "\n" + (model.copiedAt.map { "Last copied " + Self.when.string(from: $0) } ?? "Waiting for a verified backup")
          } ?? "Keep an encrypted copy in iCloud Drive or on an external drive."
        ) {
          if let folder = model.copyFolder {
            Menu("Options") {
              Button("Show in Finder") { NSWorkspace.shared.open(folder) }
              Button("Change Folder…") { model.chooseFolder() }
              Button("Stop copying") { model.stopCopying() }
            }.fixedSize().disabled(model.copying)
          } else {
            Button("Choose Folder…") { model.chooseFolder() }.disabled(model.copying)
          }
        }
        if !model.copyError.isEmpty {
          Label(model.copyError, systemImage: "exclamationmark.triangle").foregroundStyle(.warningText)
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
