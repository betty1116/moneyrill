import SwiftUI

/// One of the "This Mac" pages, in Settings or in the sheet.
struct ThisMacPage: View {
  let page: MacSettings.Page
  @EnvironmentObject private var thisMac: ThisMac

  var body: some View {
    switch page {
    case .iPhone: PhoneView(tailnet: thisMac.tailnet)
    case .backups: BackupView(model: thisMac.backups)
    case .moveIn: ImportView()
    default: GeneralPage()
    }
  }
}

/// The same pages without signing in: the server may not even be running.
struct ThisMacSheet: View {
  @EnvironmentObject private var thisMac: ThisMac
  @Environment(\.dismiss) private var dismiss
  @State private var page = MacSettings.Page.firstOfThisMac

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text("This Mac").font(.serif(30)).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("Done") { dismiss() }.buttonStyle(SettingsButtonStyle()).keyboardShortcut(.cancelAction)
      }
      HStack(alignment: .top, spacing: 20) {
        VStack(spacing: 6) {
          ForEach(MacSettings.Page.thisMac) { item in SettingsNavButton(page: item, selected: page == item) { page = item } }
        }
        .padding(12)
        .background(.surface, in: RoundedRectangle(cornerRadius: 26))
        .frame(width: 210)
        ThisMacPage(page: page).id(page).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      }
    }
    .padding(24)
    .frame(width: 880, height: 640)
    .foregroundStyle(.textColor)
    .background(.page)
    .tint(.sage)
    .onChange(of: thisMac.openAt, initial: true) { _, next in
      guard let next else { return }
      if MacSettings.Page.thisMac.contains(next) { page = next }
      thisMac.openAt = nil
    }
  }
}

/// A setting: its name and what it means on the left, its control on the right.
struct ThisMacRow<Control: View>: View {
  let title: String
  var note: String?
  var first = false
  @ViewBuilder let control: Control

  var body: some View {
    HStack(spacing: 20) {
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.textColor)
        if let note {
          Text(note).font(.caption).foregroundStyle(.mutedText).fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      control
    }
    .padding(.vertical, 14)
    .overlay(alignment: .top) { if !first { Rectangle().fill(.hairline).frame(height: 1) } }
  }
}

/// Which Plaid environment (and so which database) the app uses, its Plaid keys, and how the app runs on this Mac.
struct GeneralPage: View {
  @EnvironmentObject private var thisMac: ThisMac
  @State private var launchAtLogin = Power.launchAtLogin
  @State private var demoLoaded = AppDefaults.store.bool(forKey: "seedDemo")
  @State private var hasKeys = PlaidKeys.saved(Backend.mode)
  @State private var editingKeys = false
  @State private var switchingTo: Mode?

  private var mode: Mode { Backend.mode }

  var body: some View {
    SettingsCards {
      SettingsCard(
        title: "Which data to use",
        description: "Each has its own database. Switching restarts Moneyrill and never copies data between them."
      ) {
        HStack(spacing: 12) {
          choice(.sandbox, "Fake data, safe to try things")
          choice(.production, "Your real accounts")
        }
        .padding(.bottom, 14)
        if mode == .sandbox {
          ThisMacRow(
            title: "Demo data",
            note: "550 days of fake accounts, transactions and brokerage activity, added next to what is already here."
          ) {
            if demoLoaded {
              Label("Loaded", systemImage: "checkmark").font(.caption).foregroundStyle(.sage)
            } else {
              Button("Load demo data") {
                AppDefaults.store.set(true, forKey: "seedDemo")
                demoLoaded = true
                thisMac.restart(backTo: .general)
              }
            }
          }
        }
        ThisMacRow(
          title: "Plaid keys",
          note: hasKeys
            ? "Saved in your Keychain for \(mode.title)." : "Needed to connect a bank. Not set for \(mode.title)."
        ) {
          Button(hasKeys ? "Change keys…" : "Add keys…") { editingKeys = true }
        }
      }
      SettingsCard(title: "On this Mac") {
        ThisMacRow(title: "Keep this Mac awake", note: "A sleeping Mac cannot answer your iPhone.", first: true) {
          Toggle("Keep this Mac awake", isOn: $thisMac.keepAwake).toggleStyle(.zenSwitch(.hidden))
        }
        ThisMacRow(title: "Open at login", note: "Moneyrill starts when you log in to this Mac.") {
          Toggle("Open at login", isOn: $launchAtLogin).toggleStyle(.zenSwitch(.hidden))
            .onChange(of: launchAtLogin) { _, on in Power.launchAtLogin = on }
        }
        ThisMacRow(title: "Data folder", note: "The database, backups and logs.") {
          Button("Show in Finder") { NSWorkspace.shared.open(Backend.supportDir) }
        }
      }
      UpdatesCard(updates: thisMac.updates)
    }
    .sheet(isPresented: $editingKeys) { PlaidKeysDialog(mode: mode) }
    .alert(
      "Switch to \(switchingTo?.title ?? "")?",
      isPresented: Binding(get: { switchingTo != nil }, set: { if !$0 { switchingTo = nil } }), presenting: switchingTo
    ) { next in
      Button("Switch and restart") { thisMac.switchMode(to: next) }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("Moneyrill restarts with the other database. Nothing is copied or deleted, and you can switch back.")
    }
    #if DEBUG
      // Development only: MONEYRILL_OPEN_SHEET=plaidKeys opens the keys dialog.
      .task {
        if ProcessInfo.processInfo.environment["MONEYRILL_OPEN_SHEET"] == "plaidKeys" {
          try? await Task.sleep(for: .seconds(3))
          editingKeys = true
        }
      }
    #endif
  }

  private func choice(_ option: Mode, _ note: String) -> some View {
    let selected = option == mode
    return Button { if !selected { switchingTo = option } } label: {
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text(option.title).font(.subheadline.weight(.semibold)).foregroundStyle(.textColor)
          Spacer()
          if selected { Image(systemName: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(.sage) }
        }
        Text(note).font(.caption).foregroundStyle(.mutedText)
      }
      .padding(.horizontal, 16).padding(.vertical, 14)
      .background(selected ? Color.sage.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 14))
      .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Color.sage : Color.hairline, lineWidth: 1.5) }
      .contentShape(RoundedRectangle(cornerRadius: 14))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

/// The app's version and, in a build that has an updater, how it looks for a newer one.
private struct UpdatesCard: View {
  @ObservedObject var updates: Updates

  private var lastCheck: String {
    updates.lastCheck.map { "Last checked \($0.formatted(.dateTime.month(.abbreviated).day().hour().minute()))." } ?? "Not checked yet."
  }

  var body: some View {
    SettingsCard(title: "Updates") {
      if updates.enabled {
        ThisMacRow(
          title: "Version \(Updates.version)",
          note: updates.available.map { "Version \($0) is available. Moneyrill makes a backup before it installs." } ?? lastCheck,
          first: true
        ) {
          Button(updates.available == nil ? "Check for updates…" : "Update…") { updates.checkForUpdates() }
        }
        ThisMacRow(
          title: "Check automatically",
          note: "Once a day, from GitHub. Nothing about your data is sent, and nothing is installed until you say so."
        ) {
          Toggle("Check automatically", isOn: $updates.checksAutomatically).toggleStyle(.zenSwitch(.hidden))
        }
      } else {
        ThisMacRow(
          title: "Version \(Updates.version)",
          note: "This build does not look for updates: install a newer one the way you installed this one.", first: true
        ) { EmptyView() }
      }
    }
  }
}

extension Mode {
  var title: String { self == .sandbox ? "Sandbox" : "Production" }
}

/// The Plaid client id and secret, one pair for each environment, in the Keychain.
enum PlaidKeys {
  static func read(_ mode: Mode) -> (id: String, secret: String) {
    (Keychain.get("plaid-client-id-\(mode.rawValue)") ?? "", Keychain.get("plaid-secret-\(mode.rawValue)") ?? "")
  }
  static func saved(_ mode: Mode) -> Bool {
    let keys = read(mode)
    return !keys.id.isEmpty && !keys.secret.isEmpty
  }
  static func save(_ mode: Mode, id: String, secret: String) {
    Keychain.set("plaid-client-id-\(mode.rawValue)", id.trimmingCharacters(in: .whitespaces))
    Keychain.set("plaid-secret-\(mode.rawValue)", secret.trimmingCharacters(in: .whitespaces))
  }
}

private struct PlaidKeysDialog: View {
  let mode: Mode
  @EnvironmentObject private var thisMac: ThisMac
  @Environment(\.dismiss) private var dismiss
  @State private var id = ""
  @State private var secret = ""

  var body: some View {
    Dialog(title: "Plaid keys for \(mode.title)") {
      Text("Kept in this Mac's Keychain. Sandbox and Production each have their own.")
        .font(.caption).foregroundStyle(.mutedText).fixedSize(horizontal: false, vertical: true)
      DialogField(label: "Client id") { TextField("Client id", text: $id, prompt: Text("")) }
      DialogField(label: "Secret") { SecureField("Secret", text: $secret, prompt: Text("")) }
    } buttons: {
      Button("Cancel") { dismiss() }.buttonStyle(DialogButtonStyle())
      Button("Save and restart") {
        PlaidKeys.save(mode, id: id, secret: secret)
        dismiss()
        thisMac.restart(backTo: .general)
      }
      .buttonStyle(DialogButtonStyle(primary: true))
      .keyboardShortcut(.defaultAction)
    }
    .onAppear { (id, secret) = PlaidKeys.read(mode) }
  }
}
