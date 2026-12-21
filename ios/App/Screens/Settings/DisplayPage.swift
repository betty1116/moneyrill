import SwiftUI

struct DisplayPage: View {
  @Environment(AppModel.self) private var model
  @State private var customizing = false

  var body: some View {
    #if os(macOS)
      mac
    #else
      phone
    #endif
  }

  #if os(macOS)
    /// The web's cards. Private mode is the eye in the top bar there, and the Mac has no bottom bar to arrange.
    private var mac: some View {
      @Bindable var model = model
      return SettingsCards {
        SettingsCard(title: "Appearance", description: "Light or dark, or match your device. Remembered on this device only.") {
          Picker("Appearance", selection: $model.appearance) {
            ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          .fixedSize()
        }
        SettingsCard(title: "Home", description: "Choose which cards Home shows and in what order. Saved on this device only.") {
          SettingsButtons { Button("Customize Home", systemImage: "slider.horizontal.3") { customizing = true } }
        }
      }
      .sheet(isPresented: $customizing) { CustomizeHomeSheet() }
    }
  #endif

  private var phone: some View {
    @Bindable var model = model
    return Form {
      Section {
        Picker("Appearance", selection: $model.appearance) {
          ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Toggle("Private mode", isOn: $model.isPrivate)
      } footer: {
        Text("Light or dark, or match your device. Remembered on this device only.")
      }
      Section {
        Button("Customize Home") { customizing = true }
      } footer: {
        Text("Choose which cards Home shows and in what order. Saved on this device only.")
      }
    }
    .settingsStyle("Display")
    .sheet(isPresented: $customizing) { CustomizeHomeSheet() }
  }
}
