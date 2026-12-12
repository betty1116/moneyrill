import Foundation
import Testing

@testable import MoneyrillKit

private func json(_ value: some Encodable) throws -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = .sortedKeys
  return String(decoding: try encoder.encode(value), as: UTF8.self)
}

private func manual(_ amount: String) throws -> MoneyrillKit.Transaction {
  let body: [String: Any] = [
    "id": "t", "account_id": "a", "account_name": "A", "institution": "B", "account_included": true,
    "account_kind": "cash", "date": "2026-03-04", "provider_date": "2026-03-04", "amount": amount, "currency": "USD",
    "name": "Lunch", "pending": false, "notes": "", "category_source": "none", "source": "manual", "splits": [Any](),
    "split_balanced": true, "activity": "bank",
  ]
  return try JSONDecoder().decode(MoneyrillKit.Transaction.self, from: JSONSerialization.data(withJSONObject: body))
}

@Test(arguments: ["12500", "40.50", "0.01"])
func validAmounts(text: String) { #expect(ManualEntry.validAmount(text)) }

@Test(arguments: ["", "0", "-4", "1.234", "1,000", "abc"])
func invalidAmounts(text: String) { #expect(!ManualEntry.validAmount(text)) }

@Test func aNewTransactionBody() throws {
  let body = NewTransaction(
    accountID: "a", date: Day("2026-03-04")!, amount: "40.50", direction: .moneyIn, name: "Vest", notes: "")
  #expect(try json(body) == #"{"account_id":"a","amount":"40.50","date":"2026-03-04","direction":"in","name":"Vest","notes":""}"#)
}

@Test func onlyWhatChangedIsSent() throws {
  let out = try manual("12.50")
  #expect(ManualEntry.direction(out) == .moneyOut && ManualEntry.magnitude(out) == "12.50")
  #expect(ManualEntry.direction(try manual("-3")) == .moneyIn)
  #expect(ManualEntry.change(out, name: "Lunch", direction: .moneyOut, amount: "12.50", accountID: "a") == nil)
  let renamed = ManualEntry.change(out, name: "Dinner", direction: .moneyOut, amount: "12.50", accountID: "a")!
  #expect(try json(renamed) == #"{"name":"Dinner"}"#)
  let flipped = ManualEntry.change(out, name: "Lunch", direction: .moneyIn, amount: "12.50", accountID: "a")!
  #expect(try json(flipped) == #"{"amount":"12.50","direction":"in"}"#)
}

@Test func threeWaysOfAHundred() {
  let shares = Splits.evenShares(10_000, 3)
  #expect(shares == [3334, 3333, 3333])
  let parts = shares.map { DraftPart(amount: Splits.formatCents($0), categoryID: nil) }
  #expect(Splits.draftProblem(10_000, parts) == nil)
  #expect(Splits.splitBody("-100", parts).map(\.amount) == ["-33.34", "-33.33", "-33.33"])
  #expect(Splits.draftProblem(10_000, Array(parts.prefix(1))) == "A split needs at least two parts")
  #expect(Splits.draftProblem(10_000, Array(parts.prefix(2))) == "33.33 left to assign")
}
