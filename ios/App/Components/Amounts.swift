import MoneyrillKit
import SwiftUI

/// A big serif amount with muted cents. Masked in Private mode.
struct AmountText: View {
  @Environment(\.money) private var money
  let value: Double?
  var size: CGFloat = 44

  var body: some View {
    let text = money.cash(value)
    let dot = money.isPrivate ? nil : text.lastIndex(of: ".")
    Text(
      "\(Text(dot.map { String(text[..<$0]) } ?? text))\(Text(dot.map { String(text[$0...]) } ?? "").foregroundStyle(.mutedText))"
    )
    .font(.serif(size, relativeTo: .largeTitle))
    .monospacedDigit()
    .foregroundStyle(.textColor)
    .lineLimit(1)
    .minimumScaleFactor(0.4)
    .accessibilityLabel(money.isPrivate ? "Amount hidden" : text)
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
        Text((amount.map { money.isPrivate ? "" : money.cash(abs($0)) + " " } ?? "") + MoneyFormat.percent(value))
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

/// A few small labelled figures in a row.
struct Figures: View {
  let items: [(label: String, value: String)]

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .top, spacing: 24) { cells }
      VStack(alignment: .leading, spacing: 8) { cells }
    }
  }

  private var cells: some View {
    ForEach(items, id: \.label) { item in
      VStack(alignment: .leading, spacing: 2) {
        Text(item.label).font(.caption).foregroundStyle(.mutedText)
        Text(item.value).font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(.textColor)
      }
      .accessibilityElement(children: .combine)
    }
  }
}
