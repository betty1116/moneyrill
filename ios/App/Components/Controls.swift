import MoneyrillKit
import SwiftUI

/// A small rounded label.
struct Pill: View {
  let text: String
  var systemImage: String?
  var tint: Color = .positive

  var body: some View {
    HStack(spacing: 4) {
      if let systemImage { Image(systemName: systemImage) }
      Text(text)
    }
    .font(.footnote.weight(.medium))
    .monospacedDigit()
    .foregroundStyle(tint)
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .background(tint.opacity(0.12), in: Capsule())
  }
}

struct Badge: View {
  enum Kind { case plain, warning, success, danger }
  let text: String
  var kind = Kind.plain

  private var tint: Color {
    switch kind {
    case .plain: .mutedText
    case .warning: .warningText
    case .success: .positive
    case .danger: .negative
    }
  }

  var body: some View {
    Text(text)
      .font(.caption2.weight(.medium))
      .fixedSize()
      .foregroundStyle(tint)
      .padding(.horizontal, 8)
      .padding(.vertical, 2)
      .background(kind == .plain ? Color.mutedSurface : tint.opacity(0.15), in: Capsule())
  }
}

/// A row of options of which one is chosen, for things like the chart range.
struct SegmentedPills: View {
  let label: String
  let options: [String]
  @Binding var selection: String
  var title: (String) -> String = { $0 == "ALL" ? "All" : $0 == "CUSTOM" ? "Custom" : $0 }

  var body: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 2) {
        ForEach(options, id: \.self) { option in
          let chosen = option == selection
          Button(title(option)) { selection = option }
            .font(.footnote.weight(.medium))
            .foregroundStyle(chosen ? .textColor : .mutedText)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background {
              if chosen {
                Capsule().fill(.surface).shadow(color: .black.opacity(0.08), radius: 6, y: 3).padding(.vertical, 7)
              }
            }
            .contentShape(Rectangle())
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
      }
      .padding(.horizontal, 4)
    }
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize)
    .sensoryFeedback(.selection, trigger: selection)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(label)
  }
}

/// A thin bar showing `fraction` (0 to 1) of its track.
struct Meter: View {
  let fraction: Double
  var debtTrack = false

  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: .leading) {
        Capsule().fill(debtTrack ? Color.clay.opacity(0.28) : Color.soft)
        Capsule().fill(.sage).frame(width: proxy.size.width * max(0, min(1, fraction)))
      }
    }
    .frame(height: 8)
    .accessibilityHidden(true)
  }
}
