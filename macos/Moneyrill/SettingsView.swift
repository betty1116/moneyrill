import SwiftUI

/// Plaid keys and which Plaid environment the app uses. The keys go to the Keychain, not to a file.
struct SettingsView: View {
    @ObservedObject var backend: Backend
    @State private var mode = Backend.mode
    @State private var clientID = ""
    @State private var secret = ""
    @State private var saved = false

    var body: some View {
        Form {
            Picker("Environment", selection: $mode) {
                Text("Sandbox (fake data)").tag(Mode.sandbox)
                Text("Production (real accounts)").tag(Mode.production)
            }
            Text("Each environment has its own database. Switching never copies data between them.").font(.caption).foregroundStyle(.secondary)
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
            Button("Show data folder") { NSWorkspace.shared.open(Backend.supportDir) }
        }
        .padding(20)
        .frame(width: 460)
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
