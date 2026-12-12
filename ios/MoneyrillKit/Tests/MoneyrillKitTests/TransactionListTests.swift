import Foundation
import Testing

@testable import MoneyrillKit

private func row(
  _ id: String, date: String = "2026-03-04", amount: String = "10", activity: String = "bank",
  pending: Bool = false, source: String = "none", category: String? = nil, quantity: String? = nil
) throws -> MoneyrillKit.Transaction {
  var json: [String: Any] = [
    "id": id, "account_id": "a", "account_name": "Everyday", "account_mask": "0000", "institution": "Example Bank",
    "account_included": true, "account_kind": "cash", "date": date, "provider_date": date, "amount": amount,
    "currency": "USD", "name": id, "pending": pending, "notes": "", "category_source": source, "source": "plaid",
    "splits": [Any](), "split_balanced": true, "activity": activity,
  ]
  if let category { json["category"] = ["id": 1, "name": category, "emoji": "🛒", "group": "Food"] }
  if let quantity { json["investment"] = ["type": "transfer", "quantity": quantity] }
  return try JSONDecoder().decode(
    MoneyrillKit.Transaction.self, from: JSONSerialization.data(withJSONObject: json))
}

private func page(_ rows: [MoneyrillKit.Transaction], next: String? = nil) throws -> TransactionPage {
  let list = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rows))
  var json: [String: Any] = ["transactions": list]
  json["nextCursor"] = next
  return try JSONDecoder().decode(TransactionPage.self, from: JSONSerialization.data(withJSONObject: json))
}

@Test func dayTotalsLeaveInvestmentRowsOutWhenAsked() throws {
  let rows = [try row("a", amount: "30"), try row("b", amount: "-100", activity: "investment")]
  #expect(Transactions.groupByDate(rows, skipInvestments: true).first?.net == -30)
  #expect(Transactions.groupByDate(rows).first?.net == 70)
  let format = MoneyFormat()
  #expect(TransactionText.dayTotal(-30, format: format) == "−$30.00")
  #expect(TransactionText.dayTotal(70, format: format) == "+$70.00")
  #expect(TransactionText.dayTotal(0, format: format) == "$0.00")
}

@Test func rowLabels() throws {
  #expect(TransactionText.detail(try row("a")) == "No category · Everyday (…0000)")
  let auto = try row("a", source: "auto", category: "Groceries")
  #expect(TransactionText.detail(auto, showsAccount: false) == "Groceries auto")
  #expect(TransactionText.automaticCategory(auto) == "Auto (Groceries)")
  let rule = try row("a", source: "rule", category: "Groceries")
  #expect(TransactionText.detail(rule, showsAccount: false) == "Groceries rule")
  #expect(TransactionText.automaticCategory(try row("a", source: "user", category: "Groceries")) == "Auto")
  #expect(TransactionText.automaticCategory(try row("a", activity: "investment")) == "Not counted")
  let shares = try row("a", amount: "0", activity: "investment", quantity: "2.5")
  #expect(TransactionText.shares(shares, isPrivate: false) == "+2.5 sh")
  #expect(TransactionText.shares(shares, isPrivate: true) == "••• sh")
  #expect(TransactionText.shares(try row("a"), isPrivate: false) == nil)
}

@Test func whatCanBeEdited() throws {
  let pending = try row("a", pending: true)
  #expect(!TransactionText.canEditCategory(pending) && !TransactionText.canEditDate(pending))
  #expect(!TransactionText.canEditNotes(pending))
  let brokerage = try row("a", activity: "investment")
  #expect(TransactionText.canEditCategory(brokerage) && !TransactionText.canEditDate(brokerage))
}

@Test func pagingNeverRepeatsARow() throws {
  var list = TransactionPaging()
  let ticket = list.begin()
  list.first(try page([try row("c"), try row("b")], next: "1"), ticket: ticket)
  let second = try page([try row("b"), try row("a")], next: "2")
  list.more(second, ticket: ticket, after: "1")
  list.more(second, ticket: ticket, after: "1")
  #expect(list.rows.map(\.id) == ["c", "b", "a"])
  #expect(list.cursor == "2")
}

@Test func aStaleSearchAnswerIsIgnored() throws {
  var list = TransactionPaging()
  let old = list.begin()
  let new = list.begin()
  #expect(list.first(try page([try row("new")]), ticket: new))
  #expect(!list.first(try page([try row("old")]), ticket: old))
  #expect(list.rows.map(\.id) == ["new"])
}

@Test func aChangedDateResorts() throws {
  var list = TransactionPaging()
  list.first(try page([try row("a", date: "2026-03-05"), try row("b")]), ticket: list.begin())
  list.replace(try row("b", date: "2026-03-09"))
  #expect(list.rows.map(\.id) == ["b", "a"])
}

@Test func aFailedSaveKeepsWhatWasTyped() {
  var draft = NotesDraft("")
  draft.text = "lunch"
  draft.failed("No connection")
  #expect(draft.text == "lunch" && draft.isDirty && draft.status == "No connection")
  draft.succeeded("lunch")
  #expect(!draft.isDirty && draft.status == "Saved")
}

@Test func filtersBuildTheRequest() throws {
  var filters = TransactionFilters()
  #expect(filters.picked == 0 && filters.request(today: "2026-03-10").hideInvestments)
  filters.when = .preset(.lastMonth)
  filters.categories = [1, 2]
  #expect(filters.picked == 3)
  let request = filters.request(today: "2026-03-10")
  #expect(request.from?.iso == "2026-02-01" && request.to?.iso == "2026-02-28")
}
