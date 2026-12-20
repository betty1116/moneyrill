import SwiftUI

/// Settings, in tabs: General (environment, Plaid keys, power), iPhone, Backups, Move in. Secrets go to the Keychain.
struct SettingsView: View {
    @ObservedObject var backend: Backend
    @ObservedObject var tailnet: TailnetModel
    @ObservedObject var backups: BackupModel
    var power: Power

    var body: some View {
        TabView {
            GeneralSettings(backend: backend, power: power)
                .tabItem { Label("General", systemImage: "gearshape") }
            pane { PhoneView(tailnet: tailnet) }
                .tabItem { Label("iPhone", systemImage: "iphone") }
            pane { BackupView(model: backups) }
                .tabItem { Label("Backups", systemImage: "externaldrive") }
            pane { ImportView(backend: backend) }
                .tabItem { Label("Move in", systemImage: "square.and.arrow.down") }
        }
        .frame(width: 540)
    }

    private func pane<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().padding(20).frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Which Plaid environment (and so which database) the app uses, its Plaid keys, and power settings.
struct GeneralSettings: View {
    @ObservedObject var backend: Backend
    var power: Power
    @State private var keepAwake = Power.keepAwakeWanted
    @State private var launchAtLogin = Power.launchAtLogin
    @State private var mode = Backend.mode
    @State private var clientID = ""
    @State private var secret = ""
    @State private var saved = false
    @State private var demoLoaded = UserDefaults.standard.bool(forKey: "seedDemo")

    var body: some View {
        Form {
            Picker("Environment", selection: $mode) {
                Text("Sandbox (fake data)").tag(Mode.sandbox)
                Text("Production (real accounts)").tag(Mode.production)
            }
            Text("Each environment has its own database. Switching never copies data between them.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Plaid client id", text: $clientID)
            SecureField("Plaid secret", text: $secret)
            HStack {
                Button("Save and restart") {
                    Keychain.set("plaid-client-id-\(mode.rawValue)", clientID.trimmingCharacters(in: .whitespaces))
                    Keychain.set("plaid-secret-\(mode.rawValue)", secret.trimmingCharacters(in: .whitespaces))
                    Backend.mode = mode
                    saved = true
                    backend.restart()
                }
                if saved { Text("Saved").foregroundStyle(.secondary) }
            }
            if mode == .sandbox && Backend.mode == .sandbox {
                Divider()
                Text("Fake accounts, 550 days of history, transactions and brokerage activity, the same demo data the staging web app has. Added next to whatever is already here; sandbox only.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(demoLoaded ? "Demo data loaded" : "Load demo data") {
                        UserDefaults.standard.set(true, forKey: "seedDemo")
                        demoLoaded = true
                        backend.restart()
                    }
                    .disabled(demoLoaded)
                }
            }
            Divider()
            Toggle("Keep this Mac awake so the iPhone can reach it", isOn: $keepAwake)
                .onChange(of: keepAwake) { _, on in Power.keepAwakeWanted = on; power.apply(on) }
            Toggle("Open Moneyrill when I log in", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in Power.launchAtLogin = on }
            Button("Show data folder") { NSWorkspace.shared.open(Backend.supportDir) }
        }
        .padding(20)
        .onChange(of: mode) { _, new in
            clientID = Keychain.get("plaid-client-id-\(new.rawValue)") ?? ""
            secret = Keychain.get("plaid-secret-\(new.rawValue)") ?? ""
        }
        .onAppear {
            clientID = Keychain.get("plaid-client-id-\(mode.rawValue)") ?? ""
            secret = Keychain.get("plaid-secret-\(mode.rawValue)") ?? ""
        }
    }
}
