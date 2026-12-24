import MoneyrillKit
import SwiftUI

/// A big serif amount with muted cents. Masked in Private mode.
struct AmountText: View {
  @Environment(\.money) private var money
  let value: Double?
  var size: CGFloat = 44

  var body: some View {
    if money.isPrivate { mask } else { amount }
  }

  /// Small quiet dots after the currency sign, in place of the figure.
  private var mask: some View {
    HStack(spacing: size * 0.1) {
      Text("$").font(.serif(size, relativeTo: .largeTitle)).foregroundStyle(.textColor)
      ForEach(0..<5, id: \.self) { _ in
        Circle().fill(.mutedText.opacity(0.45)).frame(width: size * 0.16, height: size * 0.16)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Amount hidden")
  }

  private var amount: some View {
    let text = money.cash(value)
    let dot = text.lastIndex(of: ".")
    return Text(
      "\(Text(dot.map { String(text[..<$0]) } ?? text))\(Text(dot.map { String(text[$0...]) } ?? "").foregroundStyle(.mutedText))"
    )
    .font(.serif(size, relativeTo: .largeTitle))
    .monospacedDigit()
    .foregroundStyle(.textColor)
    .lineLimit(1)
    .minimumScaleFactor(0.4)
    .accessibilityLabel(text)
  }
}

/// An arrow with a percent change, and the amount unless Private mode is on.
struct TrendLabel: View {
  @Environment(\.money) private var money
  let value: Double?
  var amount: Double?

  var body: some View {
    HStack(spacing: 3) {
      if let value {
        Image(systemName: value < 0 ? "arrow.down.right" : "arrow.up.right").accessibilityLabel(value < 0 ? "Down" : "Up")
        Text(changeText(amount.map { ($0 < 0 ? "−" : "+") + money.cash(abs($0)) }, value, isPrivate: money.isPrivate))
      } else {
        Text("Not enough history")
      }
    }
    .font(.caption)
    .monospacedDigit()
    .foregroundStyle(value == nil ? Color.mutedText : value! < 0 ? Color.negative : Color.positive)
    .accessibilityElement(children: .combine)
  }
}

extension View {
  /// An amount in a row: always whole on one line. The name beside it gives way instead.
  func wholeAmount() -> some View { monospacedDigit().lineLimit(1).fixedSize() }
}

/// A few small labelled figures in a row.
struct Figures: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  let items: [(label: String, value: String)]

  var body: some View {
    if typeSize.isAccessibilitySize { column } else { fitted }
  }

  private var column: some View {
    VStack(alignment: .leading, spacing: 8) { cells }
  }

  private var fitted: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .top, spacing: 24) { cells }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 10) {
        cells
      }
      column
    }
  }

  private var cells: some View {
    ForEach(items, id: \.label) { item in
      VStack(alignment: .leading, spacing: 2) {
        Text(item.label).font(.caption).foregroundStyle(.mutedText)
        Text(item.value).font(.subheadline.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
          .foregroundStyle(item.value.hasPrefix("-") ? Color.negative : Color.textColor)
      }
      // Equal columns, so the figures of rows stacked under each other line up.
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
    }
  }
}

/// A signed percentage with the same minus as the amounts beside it.
func percentText(_ value: Double?) -> String { MoneyFormat.percent(value).replacing("-", with: "−") }

/// "−$1,676.76 (−0.55%)", or only the percentage in Private mode.
func changeText(_ amount: String?, _ percent: Double, isPrivate: Bool) -> String {
  let share = percentText(percent)
  guard let amount, !isPrivate else { return share }
  return "\(amount) (\(share))"
}
