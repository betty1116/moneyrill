// Mirrors src/web/lib/accounts.ts.
import Foundation

public struct NetWorthSummary: Sendable, Equatable {
  public let assets: Decimal
  public let liabilities: Decimal
  public let net: Decimal
}

public enum Accounts {
  /// Production shows real accounts only; staging shows either the demo set or everything else.
  public static func visibleAccounts(_ accounts: [Account], production: Bool, dataset: String) -> [Account] {
    accounts.filter { a in
      production
        ? a.source != .simulated && a.source != .plaidSandbox
        : dataset == "simulated" ? a.source == .simulated : a.source != .simulated
    }
  }

  /// The balance of an account you keep by hand can be typed in; a provider's balance cannot.
  public static func balanceEditable(_ a: Account) -> Bool { a.source == .manual }

  /// Holdings can be typed in only where the provider supplies none. Mirrors the server.
  public static func holdingsEditable(_ a: Account, _ holdings: [Holding]) -> Bool {
    if a.kind != .investment { return false }
    if a.source == .manual { return true }
    let synced = holdings.filter { $0.accountID == a.id && $0.provenance != "manual" }
    let latest = a.holdingsAsOf ?? synced.map(\.date).max()
    return !synced.contains { $0.date == latest }
  }

  public static func searchAccounts(_ accounts: [Account], _ search: String) -> [Account] {
    let needle = search.lowercased()
    if needle.isEmpty { return accounts }
    return accounts.filter { "\($0.name) \($0.institution)".lowercased().contains(needle) }
  }

  public static func lastBalanceDate(_ balances: [BalanceSnapshot], now: Date = Date()) -> String {
    balances.map(\.date.iso).max() ?? CalendarMath.todayIso(now: now, timeZone: .gmt)
  }

  /// Assets minus debts across included accounts. Brokerage balances already include holdings.
  public static func summarizeNetWorth(_ included: [Account]) -> NetWorthSummary {
    func total(_ kinds: [AccountKind]) -> Decimal {
      included.filter { kinds.contains($0.kind) }.reduce(0) { $0 + ($1.balance?.value ?? 0) }
    }
    let assets = total([.investment, .cash])
    let liabilities = total([.credit, .loan])
    return NetWorthSummary(assets: assets, liabilities: liabilities, net: assets - liabilities)
  }
}
