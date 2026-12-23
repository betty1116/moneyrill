import SwiftUI

/// A switch for something the server keeps: it moves at once and goes back if the save fails. Bound to the saved value
/// alone it would sit still until the answer came, and look like it needed a second click.
struct SavedToggle: View {
  let title: String
  let saved: Bool
  let save: (Bool) async -> Void
  @State private var asked: Bool?

  var body: some View {
    Toggle(
      title,
      isOn: Binding(
        get: { asked ?? saved },
        set: { on in
          asked = on
          Task {
            await save(on)
            // A later click has its own answer coming.
            if asked == on { asked = nil }
          }
        }))
  }
}

#if os(macOS)
  /// A switch that is green when on. The system's turns grey in a window that is not in front, where on and off look
  /// the same but for the knob.
  struct ZenSwitchStyle: ToggleStyle {
    /// Where the label goes: before the switch, across a card's row from it, or only to VoiceOver.
    enum Label { case beside, row, hidden }
    var label = Label.beside
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
      Group {
        switch label {
        case .beside: HStack(spacing: 10) { configuration.label; knob(configuration) }
        case .row: LabeledContent { knob(configuration) } label: { configuration.label }
        case .hidden: knob(configuration)
        }
      }
      .opacity(enabled ? 1 : 0.45)
      .accessibilityRepresentation {
        Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
      }
    }

    private func knob(_ configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
          Capsule().fill(configuration.isOn ? Color.sage : Color.textColor.opacity(0.16))
            .frame(width: 36, height: 21)
            .overlay(alignment: configuration.isOn ? .trailing : .leading) {
              Circle().fill(.white).padding(2.5).shadow(color: .black.opacity(0.2), radius: 1, y: 1)
            }
            .animation(.easeOut(duration: 0.15), value: configuration.isOn)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
  }

  extension ToggleStyle where Self == ZenSwitchStyle {
    static var zenSwitch: ZenSwitchStyle { ZenSwitchStyle() }
    static func zenSwitch(_ label: ZenSwitchStyle.Label) -> ZenSwitchStyle { ZenSwitchStyle(label: label) }
  }
#endif
