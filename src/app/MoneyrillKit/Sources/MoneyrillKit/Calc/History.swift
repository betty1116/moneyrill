// Mirrors src/web/lib/history.ts.
import Foundation

public struct HistoryPoint: Sendable, Equatable {
  public let date: String
  /// nil when an account that had joined has no balance that day: a gap, not a drop.
  public let value: Decimal?
  public let missing: Int
}

public enum History {
  /// Accounts enter history on their first snapshot; never backfill new accounts.
  public static func balanceHistory(
    _ accounts: [(id: String, kind: AccountKind)], _ balances: [BalanceSnapshot], from: String, signed: Bool
  ) -> [HistoryPoint] {
    let ids = Set(accounts.map(\.id))
    // Keep the original order among rows of one day: the later one wins, as in the web's stable sort.
    let rows = balances.enumerated()
      .filter { ids.contains($0.element.accountID) }
      .sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }
      .map(\.element)
    var dates: [String] = []
    for row in rows where row.date.iso >= from && dates.last != row.date.iso { dates.append(row.date.iso) }

    var latest: [String: Decimal?] = [:]
    var cursor = 0
    return dates.map { date in
      while cursor < rows.count && rows[cursor].date.iso <= date {
        latest.updateValue(rows[cursor].currentBalance?.value, forKey: rows[cursor].accountID)
        cursor += 1
      }
      var total: Decimal = 0
      var missing = 0
      for account in accounts {
        guard let known = latest[account.id] else { continue }
        guard let balance = known else {
          missing += 1
          continue
        }
        total += signed && (account.kind == .credit || account.kind == .loan) ? -balance : balance
      }
      return HistoryPoint(date: date, value: missing > 0 ? nil : total, missing: missing)
    }
  }
}
