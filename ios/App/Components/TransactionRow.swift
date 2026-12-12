import MoneyrillKit
import SwiftUI

/// A transaction with its split parts, as in the web's TransactionGroups.
struct TransactionRow: View {
  @Environment(\.money) private var money
  let transaction: MoneyrillKit.Transaction
  var showsAccount = true

  var body: some View {
    let t = transaction
    VStack(spacing: 8) {
      HStack(spacing: 12) {
        EmojiCircle(
          emoji: t.splits.isEmpty ? t.category?.emoji ?? (t.activity == .investment ? "📈" : "•") : "✂️", tint: .muted)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(Transactions.merchantOf(t)).lineLimit(1)
            if t.pending { Badge(text: "Pending", kind: .warning) }
            if t.source == .manual { Badge(text: "Manual") }
          }
          Text(detail).font(.caption).foregroundStyle(.mutedText).lineLimit(1)
          if !t.splits.isEmpty && !t.splitBalanced { Badge(text: "Amount changed", kind: .warning) }
        }
        Spacer(minLength: 8)
        amount
      }
      ForEach(Array(t.splits.enumerated()), id: \.element.id) { index, part in
        HStack(spacing: 6) {
          Text("↳ \(part.notes.isEmpty ? "Part \(index + 1)" : part.notes)")
          if let date = part.date, date != t.date { Text(MoneyFormat.dateLabel(date.iso)) }
          Text("\(part.category.emoji ?? "") \(part.category.name)")
          Spacer(minLength: 8)
          signed(part.amount.double)
        }
        .font(.caption)
        .foregroundStyle(.mutedText)
        .lineLimit(1)
        .padding(.leading, 50)
      }
    }
    .font(.subheadline)
    .foregroundStyle(.textColor)
    .accessibilityElement(children: .combine)
  }

  private var detail: String {
    let t = transaction
    var what: String
    if !t.splits.isEmpty {
      what = "Split · \(t.splits.count) parts"
    } else if t.activity == .investment && t.category == nil {
      what = Transactions.activityLabel(t)
    } else {
      what = t.category?.name ?? "No category"
    }
    if t.splits.isEmpty && t.categorySource == .auto { what += " auto" }
    if t.splits.isEmpty && t.categorySource == .rule { what += " rule" }
    guard showsAccount else { return what }
    return what + " · " + t.accountName + (t.accountMask.map { " (…\($0))" } ?? "")
  }

  /// A brokerage row moving shares and no money says how many shares.
  @ViewBuilder private var amount: some View {
    let quantity = transaction.investment?.quantity.double ?? 0
    if transaction.activity == .investment && transaction.amount.double == 0 && quantity != 0 {
      Text("\(money.isPrivate ? "•••" : (quantity > 0 ? "+" : "−") + abs(quantity).formatted(.number.grouping(.never).precision(.fractionLength(0...6)))) sh")
        .foregroundStyle(.mutedText)
    } else {
      signed(transaction.amount.double)
    }
  }

  /// The provider's sign: money out is positive, so money in is shown with a plus.
  private func signed(_ value: Double) -> some View {
    Text(value < 0 ? "+\(money.cash(-value))" : money.cash(value))
      .monospacedDigit()
      .foregroundStyle(value < 0 ? Color.positive : Color.textColor)
  }
}
