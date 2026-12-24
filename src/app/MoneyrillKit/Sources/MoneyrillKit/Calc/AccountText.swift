// The wording and grouping of src/web/components/AccountsTab.tsx and AccountPage.tsx.
import Foundation

public enum AccountText {
  public static let groupOrder: [AccountKind] = [.investment, .cash, .credit, .loan]

  public static func groupLabel(_ kind: AccountKind) -> String {
    switch kind {
    case .investment: "Investments"
    case .cash: "Cash"
    case .credit: "Credit cards"
    case .loan: "Other debts"
    case .unknown: "Other"
    }
  }

  public static func emptyGroup(_ kind: AccountKind) -> String {
    "No \(kind == .credit ? "credit card" : kind.rawValue) accounts in this view."
  }

  public static func kindName(_ kind: AccountKind) -> String {
    switch kind {
    case .cash: "Cash"
    case .credit: "Credit card"
    case .investment: "Investment"
    case .loan: "Loan"
    case .unknown: "Other"
    }
  }

  /// Largest balance first, or by name.
  public static func sorted(_ accounts: [Account], byName: Bool) -> [Account] {
    accounts.stableSorted { a, b in
      byName ? localeCompare(a.name, b.name) : (b.balance?.double ?? 0) - (a.balance?.double ?? 0)
    }
  }

  public static func source(_ a: Account) -> String {
    switch a.source {
    case .simulated: "Demo"
    case .plaidSandbox: "Sandbox"
    case .plaidProduction: "Connected"
    default: "Manual / imported"
    }
  }

  public static func provider(_ a: Account) -> String {
    switch a.source {
    case .plaidProduction: "Plaid"
    case .plaidSandbox: "Plaid Sandbox"
    case .simulated: "Demo data"
    case .manual: "Entered by hand"
    default: "Imported"
    }
  }

  private static func error(_ a: Account) -> String? { a.lastError.flatMap { $0.isEmpty ? nil : $0 } }
  private static func isPlaid(_ a: Account) -> Bool { a.source == .plaidProduction || a.source == .plaidSandbox }

  /// The connection needs the owner: shown as "Reconnect".
  public static func isFailing(_ a: Account) -> Bool { error(a).map { $0 != "DISCONNECTED" } ?? false }

  /// The small line under a balance in the list.
  public static func rowStatus(_ a: Account, now: Date = Date()) -> String {
    if let error = error(a) { return error == "DISCONNECTED" ? "Disconnected" : "Sync needs attention" }
    let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    if isPlaid(a), let synced = a.lastSynced.flatMap({ try? Date($0, strategy: style) }),
      now.timeIntervalSince(synced) > 36 * 3600
    {
      return "Stale · sync needed"
    }
    return a.balanceDate.map { "As of \(MoneyFormat.dateLabel($0.iso))" } ?? "Balance unavailable"
  }

  /// What the list says under a balance: nothing while it is recent, so an old one stands out.
  public static func rowNote(_ a: Account, now: Date = Date()) -> String? {
    let status = rowStatus(a, now: now)
    guard let date = a.balanceDate, status.hasPrefix("As of ") else { return status }
    let age = CalendarMath.dayNumber(CalendarMath.todayIso(now: now)) - CalendarMath.dayNumber(date.iso)
    return age > 3 ? status : nil
  }

  /// The line under an account's name. The digits appear only to tell apart two accounts of the same name and bank.
  public static func rowDetail(_ a: Account, among all: [Account]) -> String {
    let twins = all.filter { $0.name == a.name && $0.institution == a.institution }.count > 1
    let digits = twins ? a.mask.map { "…\($0) · " } ?? "" : ""
    return "\(digits)\(a.institution.isEmpty ? source(a) : a.institution)\(a.included ? "" : " · Excluded")"
  }

  /// The account page's connection status.
  public static func connectionStatus(_ a: Account) -> String {
    switch error(a) {
    case "DISCONNECTED": "Disconnected"
    case "ACCOUNT_NOT_RETURNED": "No longer shared by the bank"
    case .some: "Sync needs attention"
    case nil: isPlaid(a) ? "Connected" : a.source == .manual ? "No connection" : "Not connected"
    }
  }
}
