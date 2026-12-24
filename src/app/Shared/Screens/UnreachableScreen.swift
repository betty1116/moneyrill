import SwiftUI

struct UnreachableScreen: View {
  @Environment(AppModel.self) private var model
  let message: String

  var body: some View {
    EntryForm {
      Section("Server") { Text(model.serverOrigin ?? "") }
      ErrorSection(message: message)
      Section {
        PrimaryButton("Retry") { Task { await model.start() } }
      }
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      Section {
        Button("Use a different server") { Task { await model.changeServer() } }
          .frame(maxWidth: .infinity)
      }
    }
  }
}
