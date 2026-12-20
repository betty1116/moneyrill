import AppKit
import SwiftUI

/// Moves another Moneyrill installation (the Docker version, or another Mac) into this one, from one of its encrypted
/// backups. Only into an empty installation.
struct ImportView: View {
    @ObservedObject var backend: Backend
    @State private var file: URL?
    @State private var backupKey = ""
    @State private var tokenKey = ""
    @State private var confirming = false
    @State private var working = false
    @State private var result: (ok: Bool, message: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Bring in another installation from one of its encrypted backups (scripts/backup.sh in the Docker version). This Moneyrill must still be empty.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose backup…") { choose() }
                Text(file?.lastPathComponent ?? "No file chosen").foregroundStyle(.secondary).lineLimit(1)
            }
            SecureField("Backup key (secrets/backup.key)", text: $backupKey)
            SecureField("Token key (secrets/token.key, or production.key)", text: $tokenKey)
            Text("Before importing, stop the other installation's syncing for good: two installations must never sync the same bank connections.")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(working ? "Importing…" : "Import") { confirming = true }
                    .disabled(working || file == nil || backupKey.isEmpty || tokenKey.isEmpty)
                if let r = result {
                    Label(r.message, systemImage: r.ok ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(r.ok ? .green : .orange).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .alert("Import this backup?", isPresented: $confirming) {
            Button("Import") { run() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Moneyrill restarts. The other installation's bank connections will sync from this Mac from now on.")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK { file = panel.url }
    }

    private func run() {
        guard let file else { return }
        working = true
        Task {
            result = await backend.importBackup(file: file, backupKey: backupKey, tokenKey: tokenKey)
            if result?.ok == true { backupKey = ""; tokenKey = "" }
            working = false
        }
    }
}
