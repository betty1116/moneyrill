import SwiftUI

/// Appearance, Private mode and sign-out. The other settings pages come in a later step.
struct SettingsSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var customizing = false

  var body: some View {
    @Bindable var model = model
    NavigationStack {
      Form {
        Section("Display") {
          Picker("Appearance", selection: $model.appearance) {
            ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
          }
          Toggle("Private mode", isOn: $model.isPrivate)
          Button("Customize Home") { customizing = true }
        }
        Section {
          LabeledContent("Server", value: model.serverOrigin ?? "")
          if let version = model.health?.version { LabeledContent("Version", value: versionLabel(version)) }
          Button("Sign out", role: .destructive) {
            Task {
              await model.signOut()
              dismiss()
            }
          }
        }
      }
      .scrollContentBackground(.hidden)
      .background(.page)
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Done") { dismiss() } }
      .sheet(isPresented: $customizing) { CustomizeHomeSheet() }
    }
    // A sheet does not inherit these from the window.
    .preferredColorScheme(model.appearance.colorScheme)
    .tint(.sage)
  }
}
