import SwiftUI

struct BackupView: View {
    @ObservedObject var model: BackupModel

    private static let when: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let newest = model.items.first {
                Text("Last backup: \(Self.when.string(from: newest.time)) (\(ByteCountFormatter.string(fromByteCount: newest.size, countStyle: .file))). \(model.items.count) kept.")
            } else {
                Text("No backup yet. One is made each day while Moneyrill is open (and when it opens after a missed day).")
            }
            if !model.lastError.isEmpty {
                Label(model.lastError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
            }
            HStack {
                Button(model.running ? "Backing up…" : "Back up now") { model.backUpNow() }.disabled(model.running)
                Button("Show backups") { NSWorkspace.shared.open(model.folder) }
                Button("Copy backup key") { model.copyKey() }
            }
            Text("Backups are encrypted with a key kept in your Keychain. Copy it somewhere safe (a password manager): without it a backup cannot be read, and the key is not inside the backup.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .task { while !Task.isCancelled { await model.refresh(); try? await Task.sleep(nanoseconds: 5_000_000_000) } }
    }
}
