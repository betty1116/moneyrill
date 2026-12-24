import Charts
import SwiftUI

extension View {
  /// Picks the bar under a click. On the Mac `chartXSelection` follows the pointer, so a bar chart there that chooses
  /// a period would change it on every hover; a click (or a tap on the iPhone) chooses it instead.
  func chartClickSelection(value: Binding<String?>) -> some View {
    #if os(macOS)
      chartOverlay { proxy in
        GeometryReader { geo in
          Rectangle().fill(.clear).contentShape(Rectangle())
            .onTapGesture { location in
              guard let frame = proxy.plotFrame else { return }
              let x = location.x - geo[frame].origin.x
              if let label: String = proxy.value(atX: x) {
                if value.wrappedValue == label {
                  // A second click on the same bar still counts (Cash flow uses it to show the whole range again).
                  value.wrappedValue = nil
                  DispatchQueue.main.async { value.wrappedValue = label }
                } else {
                  value.wrappedValue = label
                }
              }
            }
        }
      }
    #else
      chartXSelection(value: value)
    #endif
  }
}
