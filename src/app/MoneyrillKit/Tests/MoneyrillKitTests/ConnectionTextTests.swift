import Foundation
import Testing

@testable import MoneyrillKit

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func ago(_ hours: Double) -> String {
  now.addingTimeInterval(-hours * 3600).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
}

private func connection(_ id: String, synced: Double? = 1, error: String? = nil, gone: Bool = false) throws -> Connection {
  var json: [String: Any] = [
    "id": id, "institution": "Example Bank", "products": ["transactions"], "environment": "sandbox",
  ]
  json["last_synced"] = synced.map(ago)
  json["last_error"] = error
  json["disconnected_at"] = gone ? ago(2) : nil
  return try JSONDecoder().decode(Connection.self, from: JSONSerialization.data(withJSONObject: json))
}

private func words(_ list: [Connection], syncing: Bool = false) -> String {
  ConnectionText.sentence(list, syncing: syncing, now: now).map(\.text).joined()
}

@Test func connectionsThatAreWell() throws {
  let many = try ["a", "b", "c", "d"].map { try connection($0) }
  #expect(words([]) == "No connections yet.")
  #expect(words(Array(many.prefix(1))) == "Your connection is up to date.")
  #expect(words(Array(many.prefix(2))) == "Both connections are up to date.")
  #expect(words(many) == "All four connections are up to date.")
  #expect(words(many, syncing: true) == "Syncing your four connections…")
  // A disconnected one is neither counted nor synced.
  #expect(words([many[0], try connection("x", gone: true)]) == "Your connection is up to date.")
  #expect(words([try connection("x", gone: true)], syncing: true) == "Nothing is connected now.")
}

@Test func connectionsThatNeedALook() throws {
  let good = try connection("a")
  let bad = try connection("b", error: "ITEM_LOGIN_REQUIRED")
  let old = try connection("c", synced: 37)
  let new = try connection("d", synced: nil)
  #expect(words([good, good, good, bad]) == "Three connections are up to date. One needs you.")
  #expect(words([good, bad, bad]) == "One connection is up to date. Two need you.")
  #expect(words([bad]) == "One connection needs you.")
  #expect(words([bad, bad]) == "Two connections need you.")
  #expect(ConnectionText.sentence([good, bad], now: now).last?.style == .warn)
  // Never "up to date" when it is not.
  #expect(words([old]) == "One connection has not synced lately.")
  #expect(words([good, old, new]) == "One connection is up to date. Two have not synced lately.")
  #expect(words([old, bad]) == "One has not synced lately. One needs you.")
}

@Test func connectionOrderAndStatus() throws {
  let gone = try connection("gone", error: "OTHER", gone: true)
  let bad = try connection("bad", synced: 100, error: "OTHER")
  let list = [gone, try connection("a", synced: 3), bad, try connection("b", synced: 2)]
  #expect(ConnectionText.sorted(list).map(\.id) == ["bad", "a", "b", "gone"])
  #expect(ConnectionText.sorted(list).map(ConnectionText.status) == [
    "Needs attention", "Connected", "Connected", "Disconnected",
  ])
  #expect(ConnectionText.lastSynced(list) == ago(2))
  #expect(ConnectionText.lastSynced([gone]) == nil)
}
