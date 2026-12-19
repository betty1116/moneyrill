import SwiftUI

/// "Use from my iPhone": sign this Mac in to Tailscale from the app, then show the address as a QR code.
struct PhoneView: View {
    @ObservedObject var tailnet: TailnetModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch tailnet.status.state {
            case "needs_login":
                Label("Sign in to Tailscale to connect this Mac to your private network.", systemImage: "person.crop.circle.badge.questionmark").fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Sign in to Tailscale") { tailnet.openSignIn() }.disabled(tailnet.status.authUrl == nil)
                    Button("Cancel") { tailnet.disconnect() }
                }
                Text("Tailscale's page opens in your browser. Moneyrill never sees your Tailscale password. This Mac joins as a device named “moneyrill”.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            case "starting":
                HStack { ProgressView().controlSize(.small); Text("Connecting to Tailscale…") }
            case "running":
                Label("Connected: your iPhone can reach this Mac.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                if let address = tailnet.address {
                    HStack(alignment: .top, spacing: 16) {
                        if let qr = QRCode.image(for: address, size: 160) { Image(nsImage: qr).interpolation(.none).frame(width: 160, height: 160) }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Scan this in the Moneyrill iPhone app, or type the address:").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Text(address).font(.callout.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            Button("Copy address") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(address, forType: .string) }
                        }
                    }
                }
                HStack {
                    Button("Disconnect") { tailnet.disconnect() }
                    Button("Sign out of Tailscale") { tailnet.signOut() }
                }
                Text("Only your own devices on your tailnet can reach it. It is never exposed to the internet.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            case "error":
                Label(tailnet.status.error ?? "Something went wrong.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                HStack { Button("Try again") { tailnet.disconnect(); tailnet.connect() } }
            default:
                Text("Reach Moneyrill from your iPhone, from anywhere, without opening your Mac to the internet.").font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("Connect to Tailscale") { tailnet.connect() }
                Text("You sign in to Tailscale once. Your tailnet needs MagicDNS and HTTPS certificates turned on (Tailscale admin console, DNS page).")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if tailnet.unreachable { Text("The server is not running.").font(.caption).foregroundStyle(.red) }
        }
        .onAppear { tailnet.startPolling() }
        .onDisappear { tailnet.stopPolling() }
    }
}
