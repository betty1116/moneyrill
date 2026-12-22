import MoneyrillKit
import SwiftUI

/// A page of the setup guide: its content over the logo's line, which fills in step by step.
struct SetupFrame<Content: View>: View {
  /// 0 before the numbered steps, 1 to 4 on them, 5 when done.
  var progress = 0
  @ViewBuilder let content: Content

  var body: some View {
    VStack(spacing: 0) {
      content
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      Rill(progress: progress).frame(height: 170)
    }
    .foregroundStyle(.textColor)
    .background(.page)
    .tint(.sage)
    .ignoresSafeArea(.container, edges: .top)
    .toolbar(removing: .title)
    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
  }
}

/// The line from the logo, across the foot of the window (docs/design/logo/icon.svg, stretched).
private struct Rill: View {
  let progress: Int
  private static let names = ["Passphrase", "Recovery key", "Accounts", "iPhone"]
  private static let stops: [CGFloat] = [0.14, 0.38, 0.62, 0.86]

  private var onStep: Bool { (1...4).contains(progress) }

  var body: some View {
    GeometryReader { box in
      let width = box.size.width
      let done: CGFloat = progress == 0 ? 0 : onStep ? Self.stops[progress - 1] : 1
      RillShape(filled: true).fill(Color.sage.opacity(0.09))
      RillShape().stroke(Color.sage.opacity(0.3), style: StrokeStyle(lineWidth: 5, lineCap: .round))
      if done > 0 { RillShape(end: done).stroke(Color.sage, style: StrokeStyle(lineWidth: 5, lineCap: .round)) }
      if onStep {
        ForEach(0..<4, id: \.self) { index in
          let x = Self.stops[index]
          let y = RillShape.height(at: x) // the frame is 170 high
          let current = index == progress - 1
          Circle()
            .fill(current ? Color.surface : index < progress ? Color.sage : Color.soft)
            .strokeBorder(index < progress ? Color.sage : Color.sage.opacity(0.3), lineWidth: 5)
            .frame(width: current ? 23 : 17)
            .position(x: x * width, y: y)
          Text(Self.names[index])
            .font(.callout.weight(current ? .semibold : .regular))
            .foregroundStyle(current ? Color.textColor : Color.mutedText)
            .position(x: x * width, y: box.size.height - 28)
        }
      }
    }
    .accessibilityElement()
    .accessibilityLabel(onStep ? "Step \(progress) of 4, \(Self.names[progress - 1])" : "")
    .accessibilityHidden(!onStep)
  }
}

/// A step: what it is and why on the left, what to do on the right, the way on under it.
struct SetupColumns<Fields: View, Footer: View>: View {
  let title: String
  let text: String
  @ViewBuilder let fields: Fields
  @ViewBuilder let footer: Footer

  var body: some View {
    HStack(spacing: 56) {
      VStack(alignment: .leading, spacing: 16) {
        Text(title).font(.serif(44)).accessibilityAddTraits(.isHeader)
        Text(text).font(.system(size: 15)).lineSpacing(4).foregroundStyle(.mutedText)
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      VStack(spacing: 18) {
        VStack(alignment: .leading, spacing: 16) { fields }
          .padding(24)
          .frame(maxWidth: .infinity, alignment: .leading)
          .setupCard()
        HStack(spacing: 4) { footer }
      }
      .frame(maxWidth: .infinity)
    }
    .frame(width: 820)
  }
}

extension View {
  func setupCard() -> some View {
    background(.surface, in: RoundedRectangle(cornerRadius: 20))
      .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.hairline) }
  }
}

struct SetupButtonStyle: ButtonStyle {
  enum Kind { case primary, soft, quiet }
  var kind = Kind.soft
  var wide = false
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 14, weight: .semibold))
      .lineLimit(1).fixedSize()
      .padding(.horizontal, kind == .quiet ? 12 : 20)
      .frame(minHeight: 40)
      .frame(maxWidth: wide ? .infinity : nil)
      .foregroundStyle(kind == .primary ? Color.page : kind == .soft ? Color.textColor : Color.mutedText)
      .background(kind == .primary ? Color.textColor : kind == .soft ? Color.soft : Color.clear, in: Capsule())
      .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
      .contentShape(Capsule())
  }
}

extension ButtonStyle where Self == SetupButtonStyle {
  static func setup(_ kind: SetupButtonStyle.Kind, wide: Bool = false) -> SetupButtonStyle {
    SetupButtonStyle(kind: kind, wide: wide)
  }
}

/// A labelled field, larger than a dialog's.
struct SetupField<Control: View>: View {
  let label: String
  @ViewBuilder let control: Control

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(label).font(.system(size: 13, weight: .medium)).accessibilityHidden(true)
      control
        .textFieldStyle(.plain)
        .labelsHidden()
        .font(.system(size: 14))
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        .background(Color.mutedSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.hairline) }
    }
  }
}

/// A checkbox whose words can be clicked too.
struct SetupCheck: View {
  let title: String
  @Binding var isOn: Bool

  var body: some View {
    Toggle(isOn: $isOn) { Text(title).font(.system(size: 14)).padding(.leading, 4) }.toggleStyle(.checkbox)
  }
}

/// Done (a tick) or still to do (a ring), with room for a button.
struct SetupRow<Control: View>: View {
  let title: String
  let note: String
  let done: Bool
  @ViewBuilder var control: Control

  var body: some View {
    HStack(spacing: 14) {
      ZStack {
        if done {
          Circle().fill(.soft)
          Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.sage)
        } else {
          Circle().strokeBorder(Color.sage.opacity(0.45), lineWidth: 2)
        }
      }
      .frame(width: 28, height: 28)
      .accessibilityLabel(done ? "Done" : "To do")
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 14, weight: .semibold))
        Text(note).font(.system(size: 13)).foregroundStyle(.mutedText)
      }
      Spacer(minLength: 12)
      control
    }
    .frame(minHeight: 56)
  }
}
