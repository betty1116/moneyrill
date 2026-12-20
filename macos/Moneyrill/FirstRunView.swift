import SwiftUI

/// Shown once, the first time Moneyrill has started: what it is doing on this Mac and the one thing to keep safe.
struct FirstRunView: View {
    @ObservedObject var backups: BackupModel
    var done: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Welcome to Moneyrill").font(.title2.bold())
            row("lock.shield", "Your data stays on this Mac",
                "The database runs inside Moneyrill and is never opened to the network. It lives in Application Support › Moneyrill.")
            row("externaldrive.badge.timemachine", "A backup every day",
                "Encrypted, 14 kept. Copy the backup key now and keep it in your password manager: without it a backup cannot be read.")
            HStack {
                Button(copied ? "Copied" : "Copy backup key") { backups.copyKey(); copied = true }
                Button("Show backups") { NSWorkspace.shared.open(backups.folder) }
            }.padding(.leading, 34)
            row("iphone", "Use it from your iPhone",
                "Settings › iPhone signs this Mac in to Tailscale, so only your own devices can reach it.")
            row("menubar.rectangle", "It keeps running",
                "Closing the window leaves Moneyrill running in the menu bar so your phone can reach it. Quit from there.")
            HStack {
                Spacer()
                Button("Start") { done() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).frame(width: 22).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
