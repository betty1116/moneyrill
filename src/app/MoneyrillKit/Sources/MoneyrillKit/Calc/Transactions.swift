// Mirrors src/web/lib/transactions.ts.
import Foundation

public struct DayGroup: Sendable, Equatable, Identifiable {
  public let date: String
  public var rows: [Transaction]
  /// The day's net cash flow: money in minus money out.
  public var net: Decimal
  public var id: String { date }
}

public enum Transactions {
  public static func merchantOf(_ t: Transaction) -> String {
    t.merchantName.flatMap { $0.isEmpty ? nil : $0 } ?? t.name
  }

  /// Brokerage activity, or anything on an investment account.
  public static func isInvestmentRow(_ t: Transaction) -> Bool {
    t.activity == .investment || t.accountKind == .investment
  }

  /// What a row says instead of a category when it is brokerage activity without one.
  public static func activityLabel(_ t: Transaction) -> String {
    guard let i = t.investment else { return "" }
    return investmentLabel(
      type: i.type, subtype: i.subtype, quantity: i.quantity.value.description, price: i.price?.value.description,
      symbol: i.security?.symbol)
  }

  /// Newest first, the order the server returns them in.
  public static func sortTransactions(_ list: [Transaction]) -> [Transaction] {
    list.sorted { $0.date == $1.date ? $0.id > $1.id : $0.date > $1.date }
  }

  public static func groupByDate(_ list: [Transaction], skipInvestments: Bool = false) -> [DayGroup] {
    var groups: [DayGroup] = []
    for t in sortTransactions(list) {
      if groups.last?.date != t.date.iso { groups.append(DayGroup(date: t.date.iso, rows: [], net: 0)) }
      groups[groups.count - 1].rows.append(t)
      // The day's total stays the same whether investment accounts are shown or not.
      if !(skipInvestments && isInvestmentRow(t)) { groups[groups.count - 1].net -= t.amount.value }
    }
    return groups
  }

  /// Categories by group, in the order the settings list them.
  public static func groupCategories(_ list: [Category]) -> [(group: String, categories: [Category])] {
    var order: [String] = []
    var groups: [String: [Category]] = [:]
    for c in list {
      if groups[c.groupName] == nil { order.append(c.groupName) }
      groups[c.groupName, default: []].append(c)
    }
    return order.map { ($0, groups[$0]!) }
  }

  public static func longDate(_ iso: String) -> String { CalendarMath.dayLabel(iso) }

  /// A day above its transactions: "Today", "Yesterday", "Thu, Dec 10", or "Dec 10, 2025" in another year.
  public static func dayHeading(_ iso: String, today: String = CalendarMath.todayIso()) -> String {
    if iso == today { return "Today" }
    if iso == CalendarMath.addDays(today, -1) { return "Yesterday" }
    return iso.prefix(4) == today.prefix(4) ? weekdayDate(iso) : MoneyFormat.dateLabelYear(iso)
  }

  /// "Thu, Dec 10"
  public static func weekdayDate(_ iso: String) -> String {
    let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    return "\(names[CalendarMath.weekday(CalendarMath.dayNumber(iso))]), \(MoneyFormat.dateLabel(iso))"
  }

  /// "Buy · 10 VOO @ $500.00", "Dividend", "Shares in".
  public static func investmentLabel(
    type: String, subtype: String?, quantity: String, price: String?, symbol: String?
  ) -> String {
    let signed = Double(quantity) ?? 0
    let q = abs(signed)
    let what = symbol.flatMap { $0.isEmpty ? nil : " \($0)" } ?? ""
    let at = price.flatMap(Double.init).flatMap { $0 > 0 ? " @ $\(MoneyFormat.toFixed($0, 2))" : nil } ?? ""
    func name(_ s: String) -> String {
      s.prefix(1).uppercased() + s.dropFirst().replacingOccurrences(of: "_", with: " ")
    }
    if type == "buy" || type == "sell" { return name(type) + (q != 0 ? " · \(Summary.js(q))\(what)\(at)" : "") }
    if type == "transfer" && signed != 0 { return signed > 0 ? "Shares in" : "Shares out" }
    if type == "cancel" { return "Cancelled" }
    if type == "cash" || type == "fee" || type == "transfer" {
      let other = subtype.flatMap { !$0.isEmpty && $0 != type ? $0 : nil }
      return name(other ?? type)
    }
    return name(type)
  }
}
