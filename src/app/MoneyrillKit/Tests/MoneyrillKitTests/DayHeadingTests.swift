import Testing

@testable import MoneyrillKit

@Test func aDayIsNamedTheWayYouWouldSayIt() {
  func name(_ iso: String) -> String { Transactions.dayHeading(iso, today: "2026-01-02") }
  #expect(name("2026-01-02") == "Today")
  #expect(name("2026-01-01") == "Yesterday")
  // A pending purchase can be dated ahead.
  #expect(name("2026-01-03") == "Sat, Jan 3")
  #expect(name("2025-12-31") == "Dec 31, 2025")
  #expect(Transactions.weekdayDate("2026-12-10") == "Thu, Dec 10")
}
