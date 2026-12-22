import AppKit
import MoneyrillKit
import SwiftUI

/// The first page, before anything is started: which database to make depends on the answer.
struct SetupWelcome: View {
  @EnvironmentObject private var thisMac: ThisMac
  @ObservedObject private var setup = Setup.shared

  var body: some View {
    SetupFrame {
      VStack(spacing: 34) {
        VStack(spacing: 14) {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84).accessibilityHidden(true)
          HStack(alignment: .firstTextBaseline, spacing: 11) {
            Text("Welcome to").font(.serif(50))
            Wordmark(size: 50)
          }
          .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
          Text("Your accounts in one place, kept on this Mac. How would you like to start?")
            .font(.system(size: 16)).foregroundStyle(.mutedText)
        }
        HStack(spacing: 16) {
          choice(.own, "building.columns", "Use my own accounts", "Connect a bank, or add accounts by hand.")
          choice(
            .demo, "eye", "Look around first", "Opens with made-up accounts and transactions. Start for real at any time.")
          choice(
            .moveIn, "square.and.arrow.down", "Move from another Moneyrill",
            "Bring everything over from a backup of your other installation.")
        }
        .fixedSize(horizontal: false, vertical: true)
      }
      .frame(width: 820)
    }
  }

  private func choice(_ start: SetupFlow.Start, _ icon: String, _ title: String, _ note: String) -> some View {
    Button {
      setup.choose(start, backend: thisMac.backend)
    } label: {
      VStack(alignment: .leading, spacing: 9) {
        Image(systemName: icon).font(.system(size: 20)).foregroundStyle(.sage).frame(height: 28)
        Text(title).font(.system(size: 15.5, weight: .semibold))
        Text(note).font(.system(size: 13.5)).lineSpacing(3).foregroundStyle(.mutedText)
      }
      .multilineTextAlignment(.leading)
      .padding(22)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .setupCard()
      .overlay { if start == .own { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.sage, lineWidth: 2) } }
      .contentShape(RoundedRectangle(cornerRadius: 20))
    }
    .buttonStyle(.plain)
  }
}

/// While the server starts or restarts during setup.
struct SetupWaiting: View {
  let text: String

  var body: some View {
    SetupFrame {
      VStack(spacing: 14) {
        ProgressView()
        Text(text + "…").font(.system(size: 15)).foregroundStyle(.mutedText)
      }
    }
  }
}

/// The steps that need the server. `signIn` is nil once signed in; otherwise whether a passphrase exists.
struct SetupSteps: View {
  let step: SetupFlow.Step
  let signIn: Bool?
  @ObservedObject private var setup = Setup.shared
  @EnvironmentObject private var thisMac: ThisMac

  var body: some View {
    let number = SetupFlow.numbered.firstIndex(of: step).map { $0 + 1 }
    SetupFrame(progress: setup.revisiting != nil || setup.flow.isDemo ? 0 : step == .ready ? 5 : number ?? 0) {
      if step == .moveIn {
        MoveInStep(tailnet: thisMac.tailnet)
      } else if let signIn {
        PassphraseStep(creating: !signIn)
      } else {
        switch step {
        case .backupKey: BackupKeyStep()
        case .accounts: AccountsStep()
        case .iPhone: PhoneStep(tailnet: thisMac.tailnet)
        case .ready: ReadyStep()
        default: ProgressView()
        }
      }
    }
    .id(step)
  }
}

/// Back, skip and continue; when a step was opened from Home, only the way back there.
private struct SetupFooter: View {
  var skip: String?
  var canContinue = true
  var action: (() -> Void)?
  @ObservedObject private var setup = Setup.shared

  var body: some View {
    if setup.revisiting != nil {
      Button("Back to Home") { setup.revisiting = nil }.buttonStyle(.setup(.quiet))
      Spacer()
      Button("Done") { setup.next() }.buttonStyle(.setup(.primary)).disabled(!canContinue)
    } else {
      if setup.flow.previous != nil { Button("Back") { setup.flow.back() }.buttonStyle(.setup(.quiet)) }
      Spacer()
      if let skip, !canContinue { Button(skip) { setup.next() }.buttonStyle(.setup(.quiet)) }
      Button("Continue") { action?() ?? setup.next() }
        .buttonStyle(.setup(.primary)).keyboardShortcut(.defaultAction).disabled(!canContinue)
    }
  }
}

/// The first passphrase; or the existing one, when setup is picked up again after the session ended.
private struct PassphraseStep: View {
  private static let minimumLength = 12
  let creating: Bool
  @Environment(AppModel.self) private var model
  @ObservedObject private var setup = Setup.shared
  @State private var passphrase = ""
  @State private var repeated = ""
  @State private var error: String?
  @State private var busy = false

  private var ready: Bool {
    !busy && (creating ? passphrase.count >= Self.minimumLength && passphrase == repeated : !passphrase.isEmpty)
  }
  private var hint: String {
    !repeated.isEmpty && passphrase != repeated
      ? "The passphrases do not match." : "At least \(Self.minimumLength) characters. A few unrelated words work well."
  }

  var body: some View {
    SetupColumns(
      title: creating ? "Choose a passphrase" : "Enter your passphrase",
      text: creating
        ? setup.flow.isDemo
          ? "It locks the demo. Your own accounts get a passphrase of their own when you start for real."
          : "It locks Moneyrill on this Mac, and you use the same one on your iPhone. There is no email to reset it, so save it in your password manager."
        : setup.flow.movedIn
          ? "Everything has moved over, and the passphrase came with it: use the one from your other Moneyrill."
          : "Then setup goes on where you left it."
    ) {
      SetupField(label: creating ? "New passphrase" : "Passphrase") {
        SecureField("Passphrase", text: $passphrase, prompt: Text("")).textContentType(creating ? .newPassword : .password)
          .onSubmit(submit)
      }
      if creating {
        SetupField(label: "Type it again") {
          SecureField("Type it again", text: $repeated, prompt: Text("")).textContentType(.newPassword).onSubmit(submit)
        }
        Text(hint).font(.system(size: 13)).foregroundStyle(.mutedText)
      }
      if let error {
        Text(error).font(.system(size: 13)).foregroundStyle(.negative).fixedSize(horizontal: false, vertical: true)
      }
    } footer: {
      // No way back once a passphrase exists: the database is in use.
      if creating && setup.flow.previous != nil {
        Button("Back") { setup.flow.back() }.buttonStyle(.setup(.quiet))
      }
      Spacer()
      Button(busy ? "One moment…" : "Continue", action: submit)
        .buttonStyle(.setup(.primary)).keyboardShortcut(.defaultAction).disabled(!ready)
    }
  }

  private func submit() {
    guard ready else { return }
    busy = true
    error = nil
    // Signing in moves setup on: NativeRoot follows the server.
    Task {
      do { try await model.signIn(passphrase: passphrase, creating: creating) } catch {
        self.error = error.localizedDescription
      }
      busy = false
    }
  }
}

private struct BackupKeyStep: View {
  @EnvironmentObject private var thisMac: ThisMac
  @ObservedObject private var setup = Setup.shared
  @State private var copied = false

  var body: some View {
    SetupColumns(
      title: "Save your recovery key",
      text: thisMac.keptRecoveryKey
        ? "It is still the one from your other Mac, so there is nothing new to save. It opens your backups and brings your bank connections back."
        : (setup.flow.movedIn ? "This Mac has a recovery key of its own. " : "")
          + "Moneyrill makes an encrypted backup every day. If this Mac or its Keychain is lost, this key and a copy of a backup bring everything back, bank connections included. Nobody can reset it."
    ) {
      HStack(spacing: 12) {
        Image(systemName: "key").font(.system(size: 18)).foregroundStyle(.sage).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          Text("Recovery key").font(.system(size: 14, weight: .semibold))
          Text(copied ? "Copied. Paste it somewhere safe." : "Hidden until you copy it")
            .font(.system(size: 13)).foregroundStyle(.mutedText)
        }
        Spacer()
        Button(copied ? "Copy again" : "Copy key") {
          thisMac.backups.copyKey()
          copied = true
        }
        .buttonStyle(.setup(.soft))
      }
      Divider()
      SetupCheck(title: "I saved it in my password manager", isOn: $setup.flow.backupKeySaved)
    } footer: {
      SetupFooter(skip: "Remind me later", canContinue: setup.flow.backupKeySaved)
    }
  }
}

private struct AccountsStep: View {
  @Environment(AppModel.self) private var model
  @Environment(\.connectBank) private var connectBank
  @Environment(\.openURL) private var openURL
  @EnvironmentObject private var thisMac: ThisMac
  @ObservedObject private var setup = Setup.shared
  @State private var hasKeys = PlaidKeys.saved(Backend.mode)
  @State private var editingKeys = false
  @State private var id = ""
  @State private var secret = ""
  @State private var addingByHand = false

  private var count: Int { model.overview?.accounts.count ?? 0 }
  private func blank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

  var body: some View {
    SetupColumns(
      title: count > 0 ? "Add your accounts" : "Add your first account",
      text:
        "Banks connect through Plaid, using your own Plaid account and its two \(Backend.mode.title) keys. Moneyrill keeps them in this Mac’s Keychain."
    ) {
      if count > 0 {
        Label(count == 1 ? "1 account added" : "\(count) accounts added", systemImage: "checkmark")
          .font(.system(size: 14, weight: .semibold)).foregroundStyle(.sage)
        Divider()
      }
      HStack {
        Text("Connect a bank").font(.system(size: 15, weight: .semibold))
        Spacer()
        if hasKeys && !editingKeys {
          Button("Change keys") {
            (id, secret) = PlaidKeys.read(Backend.mode)
            editingKeys = true
          }
          .buttonStyle(.link)
        } else {
          Button("Where are my keys?") { openURL(URL(string: "https://dashboard.plaid.com/developers/keys")!) }
            .buttonStyle(.link)
        }
      }
      if hasKeys && !editingKeys {
        Button("Choose a bank") { connectBank?.run(nil) }.buttonStyle(.setup(.soft, wide: true))
      } else {
        SetupField(label: "Client ID") { TextField("Client ID", text: $id, prompt: Text("")) }
        SetupField(label: "\(Backend.mode.title) secret") { SecureField("Secret", text: $secret, prompt: Text("")) }
        Button("Save and choose a bank", action: saveKeys)
          .buttonStyle(.setup(.soft, wide: true)).disabled(blank(id) || blank(secret))
      }
      Divider()
      HStack(spacing: 12) {
        Image(systemName: "pencil").font(.system(size: 16)).foregroundStyle(.sage).accessibilityHidden(true)
        Text("No Plaid account? Type in a balance yourself.").font(.system(size: 13)).foregroundStyle(.mutedText)
          .fixedSize(horizontal: false, vertical: true)
        Spacer()
        Button("Add by hand") { addingByHand = true }.buttonStyle(.setup(.soft))
      }
    } footer: {
      SetupFooter(skip: "Skip for now", canContinue: count > 0)
    }
    .sheet(isPresented: $addingByHand) { ManualAccountSheet() }
  }

  /// The server reads the keys when it starts.
  private func saveKeys() {
    PlaidKeys.save(Backend.mode, id: id, secret: secret)
    setup.chooseBankNext = true
    thisMac.backend.restart()
  }
}

private struct PhoneStep: View {
  @ObservedObject var tailnet: TailnetModel
  @State private var opened = false

  private var state: String { tailnet.status.state }

  var body: some View {
    SetupColumns(
      title: "See it on your iPhone",
      text:
        "Tailscale links your own devices privately. Nothing is opened to the internet, and only your devices can reach this Mac."
    ) {
      number(1, state == "running" ? "This Mac is connected" : "Sign this Mac in to Tailscale", done: state == "running")
      switch state {
      case "running": EmptyView()
      case "starting":
        HStack(spacing: 10) {
          ProgressView().controlSize(.small)
          Text("Connecting to Tailscale…").font(.system(size: 13)).foregroundStyle(.mutedText)
        }
      default:
        if let error = tailnet.status.error, state == "error" {
          Text(error).font(.system(size: 13)).foregroundStyle(.warningText).fixedSize(horizontal: false, vertical: true)
        }
        Button(state == "error" ? "Try again" : "Sign in to Tailscale", action: signIn)
          .buttonStyle(.setup(.soft, wide: true)).disabled(tailnet.unreachable)
        Text("Your tailnet needs MagicDNS and HTTPS certificates turned on (Tailscale admin console, DNS page).")
          .font(.system(size: 12)).foregroundStyle(.mutedText).fixedSize(horizontal: false, vertical: true)
      }
      number(2, "Sign in to Tailscale on your iPhone, then scan this in the Moneyrill app")
      HStack(spacing: 16) {
        Group {
          if state == "running", let address = tailnet.address, let code = QRCode.image(for: address, size: 104) {
            // White behind it, or a phone cannot read it on the dark theme.
            Image(nsImage: code).interpolation(.none).frame(width: 104, height: 104)
              .accessibilityLabel("QR code with this Mac's address")
          } else {
            Image(systemName: "qrcode").font(.system(size: 40)).foregroundStyle(Color.black.opacity(0.18))
              .accessibilityHidden(true)
          }
        }
        .frame(width: 120, height: 120)
        .background(.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.hairline) }
        Text(
          state == "running"
            ? tailnet.address ?? "" : "The code appears here once this Mac is connected."
        )
        .font(.system(size: 13)).foregroundStyle(.mutedText).textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
      }
    } footer: {
      SetupFooter(skip: "Skip for now", canContinue: state == "running")
    }
    .onAppear { tailnet.startPolling() }
    .onDisappear { tailnet.stopPolling() }
    // The sign-in page exists a moment after connecting: open it once, for the click that asked for it.
    .onChange(of: tailnet.status.authUrl) { _, link in
      if opened, link != nil { tailnet.openSignIn() }
    }
  }

  private func signIn() {
    if state == "needs_login", tailnet.status.authUrl != nil { return tailnet.openSignIn() }
    opened = true
    if state == "error" { tailnet.disconnect() }
    tailnet.connect()
  }

  private func number(_ number: Int, _ text: String, done: Bool = false) -> some View {
    HStack(spacing: 12) {
      Group {
        if done { Image(systemName: "checkmark").foregroundStyle(.sage) } else { Text("\(number)") }
      }
      .font(.system(size: 13, weight: .semibold))
      .frame(width: 28, height: 28).background(.soft, in: Circle())
      Text(text).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct MoveInStep: View {
  @ObservedObject var tailnet: TailnetModel
  @EnvironmentObject private var thisMac: ThisMac
  @ObservedObject private var setup = Setup.shared
  @State private var confirming = false

  private var ready: Bool {
    !thisMac.importing && thisMac.importFile != nil && !thisMac.importBackupKey.isEmpty && thisMac.otherStopped
  }

  var body: some View {
    SetupColumns(
      title: "Move everything over",
      text:
        "Pick a backup from your other Moneyrill. Your accounts, history and passphrase come with it. \(ImportKeys.note)"
    ) {
      if let result = thisMac.importResult, !result.ok {
        Label(result.message, systemImage: "exclamationmark.triangle").font(.system(size: 13)).foregroundStyle(.warningText)
          .lineLimit(5).textSelection(.enabled)
      }
      Button(thisMac.importFile?.lastPathComponent ?? "Choose a backup…") { thisMac.chooseImportFile() }
        .buttonStyle(.setup(.soft, wide: true))
      SetupField(label: ImportKeys.recovery) {
        SecureField("Recovery key", text: $thisMac.importBackupKey, prompt: Text(""))
      }
      SetupField(label: ImportKeys.bank) {
        SecureField("Bank key", text: $thisMac.importTokenKey, prompt: Text(""))
      }
      SetupCheck(title: "I have stopped the other one for good", isOn: $thisMac.otherStopped)
    } footer: {
      Button("Back") { setup.flow.back() }.buttonStyle(.setup(.quiet)).disabled(thisMac.importing)
      Spacer()
      Button(thisMac.importing ? "Moving in…" : "Move in") { confirming = true }
        .buttonStyle(.setup(.primary)).keyboardShortcut(.defaultAction).disabled(!ready)
    }
    .alert("Import this backup?", isPresented: $confirming) {
      Button("Import") { thisMac.runImport() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Moneyrill restarts. The other installation's bank connections will sync from this Mac from now on.")
    }
  }
}

private struct ReadyStep: View {
  @Environment(AppModel.self) private var model
  @ObservedObject private var setup = Setup.shared

  var body: some View {
    let hasAccounts = !(model.overview?.accounts.isEmpty ?? true)
    let flow = setup.flow
    VStack(spacing: 24) {
      VStack(spacing: 10) {
        Text("You’re ready").font(.serif(50)).accessibilityAddTraits(.isHeader)
        Text("Closing the window leaves Moneyrill in the menu bar, so your iPhone can still reach it.")
          .font(.system(size: 15)).foregroundStyle(.mutedText).multilineTextAlignment(.center)
      }
      VStack(spacing: 0) {
        SetupRow(title: "Passphrase", note: "The same one on every device", done: true) {}
        SetupRow(
          title: "Accounts", note: hasAccounts ? flow.movedIn ? "Moved over" : "Added" : "Skipped. Home reminds you.",
          done: hasAccounts
        ) {}
        SetupRow(
          title: "Recovery key", note: flow.backupKeySaved ? "Saved. Backups run every day." : "Skipped. Home reminds you.",
          done: flow.backupKeySaved
        ) {}
        SetupRow(
          title: "iPhone", note: flow.phoneConnected ? "It can reach this Mac" : "Skipped. Home reminds you.",
          done: flow.phoneConnected
        ) {}
      }
      .padding(.horizontal, 24).padding(.vertical, 8)
      .setupCard()
      Button("Open Moneyrill") { setup.next() }
        .buttonStyle(.setup(.primary)).keyboardShortcut(.defaultAction)
    }
    .frame(width: 520)
  }
}

/// On Home until everything is done or it is hidden: the steps that were skipped.
struct FinishSetupCard: View {
  @Environment(AppModel.self) private var model
  @ObservedObject private var setup = Setup.shared

  var body: some View {
    let hasAccounts = !(model.overview?.accounts.isEmpty ?? true)
    if Backend.mode == .production, model.overview != nil, !setup.flow.remaining(hasAccounts: hasAccounts).isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text("Finish setting up").font(.serif(24)).accessibilityAddTraits(.isHeader)
          Spacer()
          Button("Hide this list") { setup.flow.listHidden = true }.buttonStyle(.setup(.quiet))
        }
        row(.account, "Add an account", "A bank, or by hand", "Add", .accounts, hasAccounts)
        row(.backupKey, "Save your recovery key", "It brings everything back if this Mac is lost", "Save", .backupKey, hasAccounts)
        row(.iPhone, "Connect your iPhone", "Privately, through Tailscale", "Connect", .iPhone, hasAccounts)
      }
      .padding(24)
      .frame(maxWidth: 760, alignment: .leading)
      .background(.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
      .padding(.top, 8)
    }
  }

  private func row(
    _ item: SetupFlow.Item, _ title: String, _ note: String, _ button: String, _ step: SetupFlow.Step, _ hasAccounts: Bool
  ) -> some View {
    let done = setup.flow.isDone(item, hasAccounts: hasAccounts)
    return SetupRow(title: title, note: done ? "Done" : note, done: done) {
      if !done { Button(button) { setup.revisiting = step }.buttonStyle(.setup(.soft)).accessibilityLabel(title) }
    }
  }
}

/// Over every page while looking around in the demo data.
struct DemoBanner: View {
  @EnvironmentObject private var thisMac: ThisMac

  var body: some View {
    HStack(spacing: 16) {
      Text("\(Text("These accounts are made up.").fontWeight(.semibold)) Your own accounts start in a separate, empty database.")
        .font(.system(size: 14)).foregroundStyle(.textColor)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button("Use my own accounts") { Setup.shared.choose(.own, backend: thisMac.backend) }.buttonStyle(.setup(.primary))
    }
    .padding(.leading, 20).padding([.vertical, .trailing], 10)
    .background(.soft, in: RoundedRectangle(cornerRadius: 16))
  }
}
