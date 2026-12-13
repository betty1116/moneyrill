import MoneyrillKit
import SwiftUI

/// Which modules Home shows, and in what order. Kept on this device.
struct CustomizeHomeSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(model.homeLayout.order, id: \.self) { widget in
            Toggle(
              widget.label,
              isOn: Binding(
                get: { !model.homeLayout.hidden.contains(widget) },
                set: { _ in model.homeLayout = model.homeLayout.toggling(widget) }))
          }
          .onMove { from, to in model.homeLayout.order.move(fromOffsets: from, toOffset: to) }
        } footer: {
          Text("Choose the modules you want on Home and drag them into the order you like. This is kept on this device.")
        }
      }
      .environment(\.editMode, .constant(.active))
      .sheetPage()
      .navigationTitle("Customize Home")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Done") { dismiss() } }
    }
    .tint(.sage)
  }
}
