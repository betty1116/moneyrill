// What golden.json cannot cover: anything that depends on the current time.
import Foundation
import Testing

@testable import MoneyrillKit

@Test func todayIsTheLocalDate() throws {
  let lateEvening = Date(timeIntervalSince1970: 1_767_319_200)  // 2026-01-02 02:00 UTC
  #expect(CalendarMath.todayIso(now: lateEvening, timeZone: try #require(TimeZone(identifier: "America/Los_Angeles"))) == "2026-01-01")
  #expect(CalendarMath.todayIso(now: lateEvening, timeZone: .gmt) == "2026-01-02")
  #expect(Accounts.lastBalanceDate([], now: lateEvening) == "2026-01-02")
}
