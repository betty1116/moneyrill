import SwiftUI

/// Settings → iPhone: sign this Mac in to Tailscale from the app, then show the address as a QR code.
struct PhoneView: View {
  @ObservedObject var tailnet: TailnetModel

  var body: some View {
    SettingsCards {
      SettingsCard(
        icon: "iphone", title: "iPhone",
        description: "Reach Moneyrill from your phone, from anywhere, without opening your Mac to the internet."
      ) {
        connection
        if tailnet.unreachable {
          Text("The server is not running.").font(.caption).foregroundStyle(.negative).padding(.top, 8)
        }
      }
      SettingsCard(title: "On this Mac") { KeepAwakeRow(first: true) }
    }
    .onAppear { tailnet.startPolling() }
    .onDisappear { tailnet.stopPolling() }
  }

  @ViewBuilder private var connection: some View {
    switch tailnet.status.state {
    case "needs_login":
      Text("Sign in to Tailscale to connect this Mac to your private network.").font(.subheadline)
      SettingsButtons {
        Button("Sign in to Tailscale") { tailnet.openSignIn() }
          .buttonStyle(.settingsPrimary).disabled(tailnet.status.authUrl == nil)
        Button("Cancel") { tailnet.disconnect() }
      }
      Fineprint(
        "Tailscale's page opens in your browser. Moneyrill never sees your Tailscale password. This Mac joins as a device named “moneyrill”.")
    case "starting":
      HStack(spacing: 10) {
        ProgressView().controlSize(.small)
        Text("Connecting to Tailscale…").font(.subheadline)
      }
    case "running":
      Label("Connected. Your iPhone can reach this Mac.", systemImage: "checkmark")
        .font(.subheadline).foregroundStyle(.sage).padding(.bottom, 16)
      if let address = tailnet.address { code(address).padding(.bottom, 18) }
      ThisMacRow(title: "Tailscale", note: "Only your own devices can reach this Mac.") {
        HStack(spacing: 8) {
          Button("Disconnect") { tailnet.disconnect() }
          Button("Sign out") { tailnet.signOut() }
        }
      }
    case "error":
      Label(tailnet.status.error ?? "Something went wrong.", systemImage: "exclamationmark.triangle")
        .font(.subheadline).foregroundStyle(.warningText).fixedSize(horizontal: false, vertical: true)
      SettingsButtons {
        Button("Try again") {
          tailnet.disconnect()
          tailnet.connect()
        }
      }
    default:
      SettingsButtons {
        Button("Connect to Tailscale") { tailnet.connect() }.buttonStyle(.settingsPrimary).disabled(tailnet.unreachable)
      }
      Fineprint(
        "You sign in to Tailscale once. Your tailnet needs MagicDNS and HTTPS certificates turned on (Tailscale admin console, DNS page).")
    }
  }

  private func code(_ address: String) -> some View {
    HStack(spacing: 22) {
      if let qr = QRCode.image(for: address, size: 148) {
        // White behind it, or a phone cannot read it on the dark theme.
        Image(nsImage: qr).interpolation(.none).frame(width: 148, height: 148)
          .padding(10).background(.white, in: RoundedRectangle(cornerRadius: 16))
          .accessibilityLabel("QR code with this Mac's address")
      }
      VStack(alignment: .leading, spacing: 10) {
        Text("Scan this in the Moneyrill iPhone app, or type the address:").font(.caption).foregroundStyle(.mutedText)
        Text(address).font(.callout.monospaced()).textSelection(.enabled)
        Button("Copy address") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(address, forType: .string)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    }
  }
}
