// Mirrors src/web/lib/rules.ts: the rule form's draft, the request it becomes, and the sentence for a rule.
import Foundation

/// The editor's state: one block per condition, each with an on/off switch.
public struct RuleDraft: Codable, Sendable, Equatable {
  public var merchantOn = true
  public var merchantOp = TextOperator.contains
  public var merchantValues = [""]
  public var statementOn = false
  public var statementOp = TextOperator.contains
  public var statementValues = [""]
  public var amountOn = false
  public var direction = AmountDirection.debit
  public var amountOp = AmountOperator.gt
  public var amount = ""
  public var amount2 = ""
  public var categoriesOn = false
  public var categories: [Int] = []
  public var accountsOn = false
  public var accounts: [String] = []
  public var categoryId: Int?

  public init() {}

  public static func of(_ rule: Rule) -> RuleDraft {
    let c = rule.conditions
    var d = RuleDraft()
    d.merchantOn = c.merchant != nil
    d.merchantOp = c.merchant?.op ?? d.merchantOp
    d.merchantValues = c.merchant?.values ?? d.merchantValues
    d.statementOn = c.statement != nil
    d.statementOp = c.statement?.op ?? d.statementOp
    d.statementValues = c.statement?.values ?? d.statementValues
    d.amountOn = c.amount != nil
    d.direction = c.amount?.direction ?? d.direction
    d.amountOp = c.amount?.op ?? d.amountOp
    d.amount = c.amount?.value ?? ""
    d.amount2 = c.amount?.value2 ?? ""
    d.categoriesOn = c.categories != nil
    d.categories = c.categories ?? []
    d.accountsOn = c.accounts != nil
    d.accounts = c.accounts ?? []
    d.categoryId = rule.categoryID
    return d
  }
}

public enum RuleBodyResult: Sendable, Equatable {
  case body(RuleConditions, categoryID: Int)
  /// Shown next to Save.
  case problem(String)
}

public enum Rules {
  public static let textOperators: [(op: TextOperator, label: String)] = [
    (.contains, "Contains"), (.equals, "Exactly matches"), (.startsWith, "Starts with"),
  ]
  public static let amountOperators: [(op: AmountOperator, label: String)] = [
    (.gt, "Greater than"), (.lt, "Less than"), (.eq, "Equals"), (.between, "Between"),
  ]

  private static func isMoney(_ s: String) -> Bool { s.wholeMatch(of: /[0-9]{1,12}(\.[0-9]{1,2})?/) != nil }
  private static func clean(_ values: [String]) -> [String] {
    values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
  }
  private static func amountText(_ s: String) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.hasPrefix("$") ? String(t.dropFirst()) : t
  }

  public static func bodyOf(_ d: RuleDraft) -> RuleBodyResult {
    var conditions = RuleConditions()
    if d.merchantOn {
      let values = clean(d.merchantValues)
      if values.isEmpty { return .problem("Enter the merchant text to look for") }
      conditions.merchant = .init(op: d.merchantOp, values: values)
    }
    if d.statementOn {
      let values = clean(d.statementValues)
      if values.isEmpty { return .problem("Enter the statement text to look for") }
      conditions.statement = .init(op: d.statementOp, values: values)
    }
    if d.amountOn {
      let value = amountText(d.amount)
      let value2 = amountText(d.amount2)
      if !isMoney(value) || (d.amountOp == .between && !isMoney(value2)) {
        return .problem("Enter the amount as dollars and cents")
      }
      conditions.amount = .init(
        direction: d.direction, op: d.amountOp, value: value, value2: d.amountOp == .between ? value2 : nil)
    }
    if d.categoriesOn {
      if d.categories.isEmpty { return .problem("Choose at least one category to match") }
      conditions.categories = d.categories
    }
    if d.accountsOn {
      if d.accounts.isEmpty { return .problem("Choose at least one account to match") }
      conditions.accounts = d.accounts
    }
    if conditions == RuleConditions() { return .problem("Turn on at least one condition") }
    guard let category = d.categoryId else { return .problem("Choose the category to apply") }
    return .body(conditions, categoryID: category)
  }

  private static func dollars(_ v: String) -> String { "$" + MoneyFormat.toFixed(Double(v) ?? .nan, 2) }

  /// One line per condition: "merchant name contains vmware or amazon".
  public static func describeConditions(
    _ c: RuleConditions, category: (Int) -> String, account: (String) -> String
  ) -> [String] {
    let words: [TextOperator: String] = [.contains: "contains", .equals: "exactly matches", .startsWith: "starts with"]
    let amounts: [AmountOperator: String] = [
      .gt: "greater than", .lt: "less than", .eq: "equals", .between: "between",
    ]
    var lines: [String] = []
    if let m = c.merchant { lines.append("merchant name \(words[m.op] ?? "") \(m.values.joined(separator: " or "))") }
    if let s = c.statement {
      lines.append("original statement \(words[s.op] ?? "") \(s.values.joined(separator: " or "))")
    }
    if let a = c.amount {
      let range = a.op == .between ? " and \(dollars(a.value2 ?? a.value))" : ""
      lines.append("\(a.direction.rawValue) \(amounts[a.op] ?? "") \(dollars(a.value))\(range)")
    }
    if let ids = c.categories { lines.append("category is \(ids.map(category).joined(separator: " or "))") }
    if let ids = c.accounts { lines.append("account is \(ids.map(account).joined(separator: " or "))") }
    return lines
  }

  public static func moved<T>(_ items: [T], _ from: Int, _ to: Int) -> [T] {
    if from == to || !items.indices.contains(from) || !items.indices.contains(to) { return items }
    var out = items
    out.insert(out.remove(at: from), at: to)
    return out
  }

  /// How many transactions the rule would categorise, and why any match is left alone.
  public static func matchSummary(matching: Int, skipped: RulePreview.Skipped) -> String {
    let head = "\(matching) matching transaction\(matching == 1 ? "" : "s")"
    let reasons = [
      (n: skipped.edited, one: "you categorised it yourself", many: "you categorised them yourself",
        short: "you categorised"),
      (n: skipped.split, one: "it is split", many: "they are split", short: "split"),
      (n: skipped.manual, one: "you added it", many: "you added them", short: "you added"),
    ].filter { $0.n > 0 }
    if reasons.isEmpty { return head }
    let total = reasons.reduce(0) { $0 + $1.n }
    if reasons.count == 1 {
      return "\(head) · \(total) skipped because \(total == 1 ? reasons[0].one : reasons[0].many)"
    }
    return "\(head) · \(total) skipped (\(reasons.map { "\($0.n) \($0.short)" }.joined(separator: ", ")))"
  }

  /// Every account a transaction can be on.
  public static func ruleAccounts(_ accounts: [Account]) -> [Account] {
    accounts.filter { $0.kind != .loan || $0.source == .manual }
  }
}
