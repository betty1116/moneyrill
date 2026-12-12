import MoneyrillKit
import SwiftUI

/// The top of Home: the net worth, its change, the range controls and the history line running edge to edge behind the
/// first card.
struct HeroView<Controls: View>: View {
  @Environment(\.money) private var money
  let greeting: String
  let netWorth: Double
  let change: Double?
  /// Stays visible in Private mode, as on the web.
  let changePercent: Double?
  let changeNote: String
  let points: [SeriesPoint]
  let togglePrivate: () -> Void
  @ViewBuilder let controls: Controls

  var body: some View {
    VStack(spacing: 12) {
      Text(greeting).font(.subheadline).foregroundStyle(.mutedText).multilineTextAlignment(.center)
      // The eye sits by the figure it hides; the figure itself is a target too.
      Button(action: togglePrivate) {
        HStack(spacing: 10) {
          AmountText(value: netWorth, size: 60)
          Image(systemName: money.isPrivate ? "eye.slash" : "eye").font(.title3).foregroundStyle(.mutedText)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("netWorth")
      .accessibilityHint(money.isPrivate ? "Shows amounts" : "Hides amounts")
      .sensoryFeedback(.impact(weight: .light), trigger: money.isPrivate)
      pill
      controls
      if points.count > 1 {
        LineAreaChart(points: points, bare: true, height: 190).padding(.horizontal, -16)
      } else {
        EmptyNote(text: "Your chart will grow as balance snapshots accumulate.", title: "Waiting for history")
      }
    }
    .frame(maxWidth: .infinity)
  }

  @ViewBuilder private var pill: some View {
    if let change {
      let percent = changePercent.map(MoneyFormat.percent)
      let sign = change < 0 ? "−" : "+"
      let amount = "\(sign)\(money.cash(abs(change)))" + (percent.map { " (\($0))" } ?? "")
      Pill(
        text: "\(money.isPrivate ? percent ?? "" : amount) \(changeNote)",
        systemImage: change < 0 ? "arrow.down.right" : "arrow.up.right",
        tint: change < 0 ? .warningText : .positive)
    } else {
      Text("Not enough history yet").font(.footnote).foregroundStyle(.mutedText)
    }
  }
}
