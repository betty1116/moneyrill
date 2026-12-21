import MoneyrillKit
import SwiftUI

/// A transaction with its split parts, as in the web's TransactionGroups.
struct TransactionRow: View {
  @Environment(\.money) private var money
  let transaction: MoneyrillKit.Transaction
  var showsAccount = true
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let t = transaction
    VStack(spacing: 8) {
      SideBySide {
        EmojiCircle(emoji: TransactionText.emoji(t), tint: .muted)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(Transactions.merchantOf(t)).lineLimit(1)
            if t.pending { Badge(text: "Pending", kind: .warning) }
            if t.source == .manual { Badge(text: "Manual") }
          }
          Text(detail)
            .font(.caption).foregroundStyle(.mutedText).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
          if !t.splits.isEmpty && !t.splitBalanced { Badge(text: "Amount changed", kind: .warning) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let shares = TransactionText.shares(t, isPrivate: money.isPrivate) {
          Text(shares).foregroundStyle(.mutedText)
        } else {
          SignedAmount(value: t.amount.double)
        }
      }
      ForEach(Array(t.splits.enumerated()), id: \.element.id) { index, part in
        HStack(spacing: 6) {
          Text("↳ \(part.notes.isEmpty ? "Part \(index + 1)" : part.notes)")
          if let date = part.date, date != t.date { Text(MoneyFormat.dateLabel(date.iso)) }
          Text("\(part.category.emoji ?? "") \(part.category.name)")
          Spacer(minLength: 8)
          SignedAmount(value: part.amount.double)
        }
        .font(.caption)
        .foregroundStyle(.mutedText)
        .lineLimit(1)
        .padding(.leading, 50)
      }
    }
    .font(.subheadline)
    .foregroundStyle(.textColor)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private var detail: String {
    let t = transaction
    #if os(macOS)
      // The web's rows name the account with its last digits.
      if showsAccount, let mask = t.accountMask {
        return "\(TransactionText.detail(t, showsAccount: false)) · \(t.accountName) (…\(mask))"
      }
    #endif
    return TransactionText.detail(t, showsAccount: showsAccount)
  }
}

/// The provider's sign: money out is positive, so money in is shown with a plus.
struct SignedAmount: View {
  @Environment(\.money) private var money
  let value: Double

  var body: some View {
    Text(value < 0 ? "+\(money.cash(-value))" : money.cash(value))
      .wholeAmount()
      .foregroundStyle(value < 0 ? Color.positive : Color.textColor)
  }
}

/// A row that stacks at the accessibility text sizes, where a name and its amount no longer fit side by side.
struct SideBySide<Content: View>: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  var spacing: CGFloat = 12
  @ViewBuilder let content: Content

  var body: some View {
    let layout =
      typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: spacing))
    layout { content }.frame(maxWidth: .infinity, alignment: .leading)
  }
}
