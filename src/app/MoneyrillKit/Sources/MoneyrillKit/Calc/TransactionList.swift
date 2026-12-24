// The rules behind the Transactions page: src/web/components/TransactionsTab.tsx, TransactionGroups.tsx and
// src/web/state/useTransactions.ts.
import Foundation

public struct TransactionFilters: Equatable, Sendable {
  public var q = ""
  public var accounts: [String] = []
  public var categories: [Int] = []
  public var when = DateSpec.all
  /// Off on every visit. It only changes what is listed, never what counts.
  public var investments = false

  public init() {}

  /// How many filters are picked, shown on the button.
  public var picked: Int { (when == .all ? 0 : 1) + accounts.count + categories.count }
  public var isFiltering: Bool { picked > 0 || !q.isEmpty }

  public func request(today: String) -> TransactionFilter {
    var filter = TransactionFilter()
    filter.q = q
    filter.accounts = accounts
    filter.categories = categories
    filter.hideInvestments = !investments
    if when != .all {
      let bounds = ReportDates.resolveSpec(when, today)
      filter.from = bounds.from.flatMap(Day.init)
      filter.to = bounds.to.flatMap(Day.init)
    }
    return filter
  }

  /// Bank and card accounts and any you keep by hand; investment accounts only while they are shown.
  public func offered(_ all: [Account]) -> [Account] {
    all.filter { a in
      a.kind == .investment ? investments : a.kind == .cash || a.kind == .credit || a.source == .manual
    }
  }

  /// A hidden account cannot stay picked.
  public mutating func showInvestments(_ on: Bool, accounts all: [Account]) {
    investments = on
    guard !on else { return }
    let shown = Set(all.filter { $0.kind != .investment }.map(\.id))
    accounts.removeAll { !shown.contains($0) }
  }
}

/// The list, a page at a time. Every new request takes a ticket; an answer to an older one is dropped.
public struct TransactionPaging: Sendable {
  public private(set) var rows: [Transaction] = []
  public private(set) var cursor: String?
  /// How many match: "18", or "100+" while there are more to load (the server does not count them).
  public var count: String { rows.count.formatted() + (cursor == nil ? "" : "+") }
  public private(set) var ticket = 0

  public init() {}

  public mutating func begin() -> Int {
    ticket += 1
    return ticket
  }

  @discardableResult
  public mutating func first(_ page: TransactionPage, ticket: Int) -> Bool {
    guard ticket == self.ticket else { return false }
    rows = page.transactions
    cursor = page.nextCursor
    return true
  }

  /// `after` is the cursor the page was asked with, so the same page cannot be added twice.
  public mutating func more(_ page: TransactionPage, ticket: Int, after: String) {
    guard ticket == self.ticket, after == cursor else { return }
    let known = Set(rows.map(\.id))
    rows += page.transactions.filter { !known.contains($0.id) }
    cursor = page.nextCursor
  }

  public mutating func remove(_ id: String) { rows.removeAll { $0.id == id } }

  /// The server's copy of one row; its date may have moved it.
  public mutating func replace(_ transaction: Transaction) {
    rows = Transactions.sortTransactions(rows.map { $0.id == transaction.id ? transaction : $0 })
  }
}

/// What you enter for a transaction of your own.
public enum ManualEntry {
  /// A positive amount with at most two decimals, like 12500 or 40.50.
  public static func validAmount(_ text: String) -> Bool {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.wholeMatch(of: /[0-9]{1,12}(\.[0-9]{1,2})?/) != nil && (Double(t) ?? 0) > 0
  }

  /// "12.50": the size of an amount, whichever way the money went.
  public static func magnitude(_ t: Transaction) -> String {
    Splits.formatCents(Int((abs(t.amount.double) * 100).rounded()))
  }

  public static func direction(_ t: Transaction) -> Direction { t.amount.double < 0 ? .moneyIn : .moneyOut }

  /// Only what differs from the transaction; nil when nothing does.
  public static func change(
    _ t: Transaction, name: String, direction: Direction, amount: String, accountID: String
  ) -> TransactionChange? {
    var change = TransactionChange()
    let typed = amount.trimmingCharacters(in: .whitespacesAndNewlines)
    let renamed = name.trimmingCharacters(in: .whitespacesAndNewlines) != t.name
    let moved = accountID != t.accountID
    let repriced = direction != self.direction(t) || typed != magnitude(t)
    guard renamed || moved || repriced else { return nil }
    if renamed { change.name = name }
    if moved { change.accountID = accountID }
    if repriced {
      change.direction = direction
      change.amount = typed
    }
    return change
  }
}

/// Notes being typed. What you typed stays until the server has it.
public struct NotesDraft: Equatable, Sendable {
  public private(set) var saved: String
  public var text: String
  public private(set) var failure: String?
  public private(set) var confirmed = false

  public init(_ notes: String) {
    saved = notes
    text = notes
  }

  public var isDirty: Bool { text != saved }

  public mutating func succeeded(_ notes: String) {
    if text == saved || text == notes { text = notes }
    saved = notes
    failure = nil
    confirmed = true
  }

  public mutating func failed(_ message: String) {
    failure = message
    confirmed = false
  }

  public var status: String {
    failure ?? (confirmed && !isDirty ? "Saved" : "Changes save automatically.")
  }
}

public enum TransactionText {
  /// The line under the merchant, short enough for one line. The row's page has the card's digits and how the
  /// category was chosen.
  public static func detail(_ t: Transaction, showsAccount: Bool = true) -> String {
    let what: String
    if !t.splits.isEmpty {
      what = "Split · \(t.splits.count) parts"
    } else if t.activity == .investment && t.category == nil {
      what = Transactions.activityLabel(t)
    } else {
      what = t.category?.name ?? "No category"
    }
    return showsAccount ? "\(what) · \(t.accountName)" : what
  }

  public static func emoji(_ t: Transaction) -> String {
    t.splits.isEmpty ? t.category?.emoji ?? (t.activity == .investment ? "📈" : "•") : "✂️"
  }

  /// "+2.5 sh" for a brokerage row that moves shares and no money; nil when the row shows its amount.
  public static func shares(_ t: Transaction, isPrivate: Bool) -> String? {
    guard t.activity == .investment, t.amount.value == 0, let q = t.investment?.quantity, q.value != 0 else {
      return nil
    }
    return "\(isPrivate ? "•••" : (q.value > 0 ? "+" : "−") + "\(abs(q.value))") sh"
  }

  /// A day's total. Private mode shows no direction either.
  public static func dayTotal(_ net: Decimal, format: MoneyFormat) -> String {
    let sign = net == 0 || format.isPrivate ? "" : net > 0 ? "+" : "−"
    return sign + format.cash(NSDecimalNumber(decimal: abs(net)).doubleValue)
  }

  /// What the category is called when you have not chosen one yourself.
  public static func automaticCategory(_ t: Transaction) -> String {
    let label = t.categorySource == .rule ? "Rule" : t.activity == .investment ? "Not counted" : "Auto"
    let name = t.categorySource == .user ? nil : t.category?.name
    return label + (name.map { " (\($0))" } ?? "")
  }

  /// A pending row is replaced when it posts, so nothing on it can be changed.
  public static func canEditCategory(_ t: Transaction) -> Bool { !t.pending && t.splits.isEmpty }
  public static func canEditDate(_ t: Transaction) -> Bool { !t.pending && t.activity != .investment }
  public static func canEditNotes(_ t: Transaction) -> Bool { !t.pending }
}
