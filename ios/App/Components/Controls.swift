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

/// The chart range and the like: the system's segmented control.
struct RangePicker: View {
  let label: String
  let options: [String]
  @Binding var selection: String
  var title: (String) -> String = { $0 == "ALL" ? "All" : $0 }

  var body: some View {
    Picker(label, selection: $selection) {
      ForEach(options, id: \.self) { option in
        // "Custom" does not fit beside six ranges.
        if option == "CUSTOM" {
          Image(systemName: "calendar").accessibilityLabel("Custom dates").tag(option)
        } else {
          Text(title(option)).tag(option)
        }
      }
    }
    .pickerStyle(.segmented)
    .labelsHidden()
  }
}

/// A thin bar showing `fraction` (0 to 1) of its track.
struct Meter: View {
  let fraction: Double
  var debtTrack = false

  var body: some View {
    ProgressView(value: max(0, min(1, fraction)))
      .tint(.sage)
      .background(debtTrack ? Color.clay.opacity(0.28) : Color.clear, in: Capsule())
      .accessibilityHidden(true)
  }
}
