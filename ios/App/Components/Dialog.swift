import SwiftUI

#if os(macOS)
  /// The web's dialog on the Mac: an optional small heading, a serif title and a close button, the fields, then the
  /// buttons at the bottom right. A Mac sheet's own form puts labels in a column beside their fields, which cuts them
  /// off at this width.
  struct Dialog<Content: View, Buttons: View>: View {
    @Environment(\.dismiss) private var dismiss
    var eyebrow: String?
    let title: String
    var width: CGFloat = 460
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top) {
          VStack(alignment: .leading, spacing: 6) {
            if let eyebrow {
              Text(eyebrow.uppercased()).font(.caption2.weight(.semibold)).tracking(1.2).foregroundStyle(.mutedText)
            }
            Text(title).font(.serif(26)).accessibilityAddTraits(.isHeader)
          }
          Spacer()
          Button { dismiss() } label: {
            Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).padding(6)
          }
          .buttonStyle(.plain).foregroundStyle(.mutedText)
          .keyboardShortcut(.cancelAction)
          .accessibilityLabel("Close")
        }
        .padding(.bottom, 18)
        ScrollView {
          VStack(alignment: .leading, spacing: 16) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        HStack(spacing: 10) {
          Spacer()
          buttons
        }
        .padding(.top, 20)
      }
      .padding(24)
      .frame(width: width)
      .frame(maxHeight: 720)
      .background(.surface)
      .tint(.sage)
    }
  }

  /// A field of a dialog: its label above it, the control on a soft fill.
  struct DialogField<Control: View>: View {
    let label: String
    var note: String?
    @ViewBuilder let control: Control

    var body: some View {
      VStack(alignment: .leading, spacing: 7) {
        Text(label).font(.caption).foregroundStyle(.mutedText)
        control
          .textFieldStyle(.plain)
          .labelsHidden()
          .padding(.horizontal, 12).padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.mutedSurface, in: RoundedRectangle(cornerRadius: 12))
        if let note { Text(note).font(.caption2).foregroundStyle(.mutedText) }
      }
    }
  }

  /// The dialog's buttons: Cancel quiet, the action filled.
  struct DialogButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 16).padding(.vertical, 9)
        .foregroundStyle(primary ? Color.page : Color.textColor)
        .background(primary ? Color.textColor : Color.mutedSurface, in: Capsule())
        .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
        .contentShape(Capsule())
    }
  }
#endif
