import MoneyrillKit
import SwiftUI

/// The top of Home: the net worth, its change, and the history line running edge to edge behind the first card.
struct HeroView: View {
  @Environment(\.money) private var money
  let greeting: String
  let netWorth: Double
  let change: Double
  /// Stays visible in Private mode, as on the web.
  let changePercent: Double
  let changeNote: String
  let points: [SeriesPoint]

  var body: some View {
    VStack(spacing: 10) {
      Text(greeting).font(.subheadline).foregroundStyle(.mutedText).multilineTextAlignment(.center)
      AmountText(value: netWorth, size: 64)
      Pill(
        text: money.isPrivate ? "\(MoneyFormat.percent(changePercent)) \(changeNote)" : "\(change < 0 ? "-" : "+")\(money.cash(abs(change))) \(changeNote)",
        systemImage: change < 0 ? "arrow.down.right" : "arrow.up.right",
        tint: change < 0 ? .negative : .positive)
      LineAreaChart(points: points, bare: true, height: 190)
        .padding(.horizontal, -16)
    }
    .frame(maxWidth: .infinity)
  }
}
