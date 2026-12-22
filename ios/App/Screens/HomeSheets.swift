import MoneyrillKit
import SwiftUI

/// Which modules Home shows, and in what order. Kept on this device.
struct CustomizeHomeSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    #if os(macOS)
      dialog
    #else
      sheet
    #endif
  }

  #if os(macOS)
    @State private var dragging: WidgetID?

    /// The web's dialog: a row for each module, with a handle to drag it by (or the arrows) and a switch.
    private var dialog: some View {
      Dialog(title: "Customize Home", width: 520) {
        Text("Choose the modules you want on Home and drag them into the order you like. This is kept on this device.")
          .font(.caption).foregroundStyle(.mutedText).fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 8) {
          ForEach(model.homeLayout.order, id: \.self) { widget in
            row(widget)
              .onDrag {
                dragging = widget
                return NSItemProvider(object: widget.rawValue as NSString)
              }
              .onDrop(of: [.text], delegate: MoveWidget(widget: widget, dragging: $dragging, model: model))
          }
        }
        .animation(.easeOut(duration: 0.18), value: model.homeLayout.order)
      } buttons: {
        Button("Done") { dismiss() }.buttonStyle(DialogButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
      }
    }

    private func row(_ widget: WidgetID) -> some View {
      let order = model.homeLayout.order
      let at = order.firstIndex(of: widget) ?? 0
      return HStack(spacing: 10) {
        Image(systemName: "line.3.horizontal").foregroundStyle(.mutedText).accessibilityHidden(true)
        Text(widget.label)
        Spacer()
        Button { model.homeLayout.order.swapAt(at, at - 1) } label: { Image(systemName: "chevron.up").padding(4) }
          .disabled(at == 0).accessibilityLabel("Move \(widget.label) up")
        Button { model.homeLayout.order.swapAt(at, at + 1) } label: { Image(systemName: "chevron.down").padding(4) }
          .disabled(at == order.count - 1).accessibilityLabel("Move \(widget.label) down")
        Toggle(
          "Show \(widget.label)",
          isOn: Binding(
            get: { !model.homeLayout.hidden.contains(widget) },
            set: { _ in model.homeLayout = model.homeLayout.toggling(widget) })
        )
        .toggleStyle(.zenSwitch(.hidden))
      }
      .font(.system(size: 13))
      .buttonStyle(.plain)
      .padding(.horizontal, 12).padding(.vertical, 9)
      .background(Color.page, in: RoundedRectangle(cornerRadius: 10))
      .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.hairline) }
      .contentShape(Rectangle())
    }
  #endif

  #if os(iOS)
  private var sheet: some View {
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
  #endif
}

#if os(macOS)
  /// Rows change places as the dragged one passes over them.
  private struct MoveWidget: DropDelegate {
    let widget: WidgetID
    @Binding var dragging: WidgetID?
    let model: AppModel

    func dropEntered(info: DropInfo) {
      guard let dragging, dragging != widget else { return }
      model.homeLayout = model.homeLayout.moving(dragging, onto: widget)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
      dragging = nil
      return true
    }
  }
#endif
