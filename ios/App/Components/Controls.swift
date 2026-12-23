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

/// The chart range: the same five on every page. It sits under its chart, as wide as the card; on Home it is compact and
/// centred, like everything around it.
struct RangePicker: View {
  static let options = ["1M", "3M", "YTD", "1Y", "ALL"]
  @Binding var selection: String
  var compact = false
  /// The web's account pages offer more (Periods.all).
  var choices = Self.options

  var body: some View {
    #if os(macOS)
      // The web's ranges: small words, the chosen one in a light pill.
      HStack(spacing: 2) {
        ForEach(choices, id: \.self) { choice in
          let chosen = selection == choice
          Button {
            selection = choice
          } label: {
            Text(choice == "ALL" ? "All" : choice)
              .font(.caption2.weight(chosen ? .semibold : .medium))
              .foregroundStyle(chosen ? Color.textColor : Color.mutedText)
              .padding(.horizontal, 9).padding(.vertical, 5)
              .background(chosen ? Color.mutedSurface : Color.clear, in: Capsule())
              .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(chosen ? .isSelected : [])
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Chart range")
      .frame(maxWidth: compact ? nil : .infinity)
    #else
      picker
    #endif
  }

  private var picker: some View {
    Picker("Chart range", selection: $selection) {
      ForEach(choices, id: \.self) { Text($0 == "ALL" ? "All" : $0).tag($0) }
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    // A segmented control cannot wrap: larger text here pushes the whole page sideways.
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .controlSize(.small)
    .frame(maxWidth: compact ? 220 : .infinity)
    .frame(maxWidth: .infinity)
  }
}

/// A thin bar showing `fraction` (0 to 1) of its track.
struct Meter: View {
  let fraction: Double
  var debtTrack = false
  var tint = Color.sage

  var body: some View {
    #if os(macOS)
      // A Mac progress view is taller than the bar it draws, so a track behind it shows above and below the bar.
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(debtTrack ? Color.clay.opacity(0.28) : Color.textColor.opacity(0.1))
          Capsule().fill(tint).frame(width: geo.size.width * max(0, min(1, fraction)))
        }
      }
      .frame(height: 6)
      .accessibilityHidden(true)
    #else
      ProgressView(value: max(0, min(1, fraction)))
        .tint(tint)
        .background(debtTrack ? Color.clay.opacity(0.28) : Color.clear, in: Capsule())
        .accessibilityHidden(true)
    #endif
  }
}

/// A thick bar for a part of a whole. Unlike `Meter`, a tiny part is only a sliver.
struct ShareBar: View {
  let fraction: Double

  var body: some View {
    GeometryReader { space in
      Capsule().fill(Color(.tertiarySystemFill))
        .overlay(alignment: .leading) {
          if fraction > 0 {
            Capsule().fill(Color.sage).frame(width: max(2, space.size.width * min(1, fraction)))
          }
        }
        .clipShape(Capsule())
    }
    .frame(height: 9)
    .accessibilityHidden(true)
  }
}

/// The filter icon, in a solid circle while a filter is on.
struct FilterIcon: View {
  let on: Bool
  /// Beside a search field it is a button of its own; in the top bar the bar draws the button.
  var inBar = false
  var label = "Filters"

  var body: some View {
    Image(systemName: "line.3.horizontal.decrease")
      .foregroundStyle(on ? Color.onInk : Color.sage)
      .frame(width: inBar ? 34 : 42, height: inBar ? 34 : 42)
      .background(on ? Color.sage : inBar ? Color.clear : Color(.tertiarySystemFill), in: Circle())
      .accessibilityLabel(label)
      .accessibilityValue(on ? "On" : "Off")
  }
}
