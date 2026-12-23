import MoneyrillKit
import SwiftUI

/// Transactions as the web's table on a wide page (an account, a report, a category's history): a shaded line per
/// day with its total, then one line per transaction with the name, the category, the account and the amount.
struct TransactionTable: View {
  @Environment(\.money) private var money
  let rows: [MoneyrillKit.Transaction]
  var showsAccount = true
  let open: (MoneyrillKit.Transaction) -> Void

  var body: some View {
    LazyVStack(spacing: 0) {
      ForEach(Transactions.groupByDate(rows)) { day in
        HStack {
          Text(Self.longDate(day.date))
          Spacer()
          Text(TransactionText.dayTotal(day.net, format: money)).wholeAmount()
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.mutedText)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.mutedSurface.opacity(0.6))
        ForEach(day.rows) { row in
          Button { open(row) } label: { line(row) }
            #if os(macOS)
              .buttonStyle(HoverRowStyle(radius: 0, padding: EdgeInsets()))
            #else
              .buttonStyle(.plain)
            #endif
            .accessibilityIdentifier("transaction")
        }
      }
    }
  }

  private func line(_ t: MoneyrillKit.Transaction) -> some View {
    HStack(spacing: 12) {
      HStack(spacing: 6) {
        Text(Transactions.merchantOf(t)).lineLimit(1)
        if t.pending { Badge(text: "Pending", kind: .warning) }
        if t.source == .manual { Badge(text: "Manual") }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 4) {
        Text("\(t.category?.emoji ?? "") \(t.category?.name ?? "Uncategorized")").lineLimit(1)
        if t.categorySource == .auto { Text("auto").font(.caption2).foregroundStyle(.mutedText) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if showsAccount {
        Text(t.accountName + (t.accountMask.map { " (…\($0))" } ?? ""))
          .foregroundStyle(.mutedText).lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      SignedAmount(value: t.amount.double).frame(minWidth: 90, alignment: .trailing)
    }
    .font(.caption)
    .foregroundStyle(.textColor)
    .padding(.horizontal, 12)
    .padding(.vertical, 11)
    .overlay(alignment: .bottom) { Rectangle().fill(.hairline).frame(height: 1) }
    .contentShape(Rectangle())
  }

  /// "December 9, 2026", as the web writes a day.
  static func longDate(_ iso: String) -> String {
    guard let p = CalendarMath.parseIso(iso),
      let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: p.y, month: p.m, day: p.d))
    else { return iso }
    return date.formatted(.dateTime.month(.wide).day().year())
  }
}
