import Foundation
import Testing

@testable import MoneyrillKit

private func account(
  _ name: String = "Example", source: String = "manual", error: String? = nil, synced: String? = nil,
  date: String? = "2026-03-04", balance: String = "10", kind: String = "cash", included: Bool = true,
  mask: String? = nil
) throws -> Account {
  var json: [String: Any] = [
    "id": name, "name": name, "institution": "Example Bank", "kind": kind, "currency": "USD", "included": included,
    "source": source, "balance": balance,
  ]
  json["last_error"] = error
  json["last_synced"] = synced
  json["balance_date"] = date
  json["mask"] = mask
  return try JSONDecoder().decode(Account.self, from: JSONSerialization.data(withJSONObject: json))
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func ago(hours: Double) -> String {
  now.addingTimeInterval(-hours * 3600).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
}

@Test func groupsAreInTheWebsOrder() {
  #expect(AccountText.groupOrder.map(AccountText.groupLabel) == ["Investments", "Cash", "Credit cards", "Other debts"])
  #expect(AccountText.emptyGroup(.credit) == "No credit card accounts in this view.")
  #expect(AccountText.emptyGroup(.cash) == "No cash accounts in this view.")
}

@Test func rowStatusWords() throws {
  #expect(AccountText.rowStatus(try account(), now: now) == "As of Mar 4")
  #expect(AccountText.rowStatus(try account(date: nil), now: now) == "Balance unavailable")
  #expect(AccountText.rowStatus(try account(error: "DISCONNECTED"), now: now) == "Disconnected")
  #expect(AccountText.rowStatus(try account(error: "ITEM_LOGIN_REQUIRED"), now: now) == "Sync needs attention")
  let old = try account(source: "plaid_sandbox", synced: ago(hours: 37))
  #expect(AccountText.rowStatus(old, now: now) == "Stale · sync needed")
  let fresh = try account(source: "plaid_sandbox", synced: ago(hours: 35))
  #expect(AccountText.rowStatus(fresh, now: now) == "As of Mar 4")
  #expect(!AccountText.isFailing(try account(error: "DISCONNECTED")))
  #expect(AccountText.isFailing(try account(error: "ITEM_LOGIN_REQUIRED")))
}

@Test(arguments: [
  ("manual", nil, "No connection"), ("simulated", nil, "Not connected"), ("plaid_production", nil, "Connected"),
  ("plaid_sandbox", "DISCONNECTED", "Disconnected"),
  ("plaid_sandbox", "ACCOUNT_NOT_RETURNED", "No longer shared by the bank"),
  ("plaid_sandbox", "OTHER", "Sync needs attention"),
] as [(String, String?, String)])
func connectionStatusWords(source: String, error: String?, status: String) throws {
  #expect(AccountText.connectionStatus(try account(source: source, error: error)) == status)
}

@Test func sortsByBalanceOrName() throws {
  let list = [try account("b", balance: "5"), try account("a", balance: "1"), try account("c", balance: "9")]
  #expect(AccountText.sorted(list, byName: false).map(\.name) == ["c", "b", "a"])
  #expect(AccountText.sorted(list, byName: true).map(\.name) == ["a", "b", "c"])
}

@Test func anExcludedAccountDoesNotCount() throws {
  let all = [try account("cash", balance: "100"), try account("card", balance: "30", kind: "credit", included: false)]
  #expect(Accounts.summarizeNetWorth(all.filter(\.included)).net == 100)
  #expect(Accounts.summarizeNetWorth(all).net == 70)
}

@Test func aRecentBalanceNeedsNoNote() throws {
  let day = { (ago: Double) in CalendarMath.todayIso(now: now.addingTimeInterval(-ago * 86400)) }
  #expect(AccountText.rowNote(try account(date: day(0)), now: now) == nil)
  #expect(AccountText.rowNote(try account(date: day(3)), now: now) == nil)
  let old = try account(date: day(4))
  #expect(AccountText.rowNote(old, now: now) == AccountText.rowStatus(old, now: now))
  #expect(AccountText.rowNote(try account(error: "DISCONNECTED", date: day(0)), now: now) == "Disconnected")
  #expect(AccountText.rowNote(try account(date: nil), now: now) == "Balance unavailable")
}

@Test func digitsOnlyTellTwinsApart() throws {
  let one = try account(mask: "1111")
  let other = try account("Other", included: false, mask: "2222")
  #expect(AccountText.rowDetail(one, among: [one, other]) == "Example Bank")
  #expect(AccountText.rowDetail(other, among: [one, other]) == "Example Bank · Excluded")
  #expect(AccountText.rowDetail(one, among: [one, try account(mask: "3333")]) == "…1111 · Example Bank")
}
