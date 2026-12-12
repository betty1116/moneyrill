import SwiftUI

struct DisplayPage: View {
  @Environment(AppModel.self) private var model
  @State private var customizing = false

  var body: some View {
    @Bindable var model = model
    Form {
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
