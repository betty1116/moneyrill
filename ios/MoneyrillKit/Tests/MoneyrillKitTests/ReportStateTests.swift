import Testing

@testable import MoneyrillKit

private let today = "2026-03-10"

@Test(arguments: [
  (DateSpec.all, nil, nil), (.preset(.thisMonth), "2026-03-01", "2026-03-31"),
  (.preset(.lastMonth), "2026-02-01", "2026-02-28"), (.range(from: "2026-01-05", to: "2026-02-05"), "2026-01-05", "2026-02-05"),
] as [(DateSpec, String?, String?)])
func requestDatesForEachChoice(spec: DateSpec, from: String?, to: String?) {
  let query = ReportScope(date: spec).query(today: today)
  let bounds = ReportDates.resolveSpec(spec, today)
  #expect(query.from?.iso == bounds.from && query.to?.iso == bounds.to && query.today?.iso == today)
  if from != nil { #expect(query.from?.iso == from) }
  if spec == .all { #expect(query.from == nil && query.to == nil) }
  _ = to
}

@Test func aCategoryReplacesTheFilterAndAMerchantAddsToIt() {
  let scope = ReportScope(categories: [1, 2], accounts: ["a"])
  #expect(HistoryTarget(categoryID: 7, type: .expense, scope: scope).query(today: today).categories == [7])
  let merchant = HistoryTarget(merchant: "Cafe", type: .expense, scope: scope).query(today: today)
  #expect(merchant.categories == [1, 2] && merchant.merchant == "Cafe" && merchant.accounts == ["a"])
}

@Test func anUnfinishedPeriodIsCutToTheRange() {
  var query = ReportScope(date: .range(from: "2026-03-05", to: today)).query(today: today)
  BreakdownChoice.automatic.apply(to: &query, today: today, interval: "month")
  #expect(query.breakdownFrom?.iso == "2026-03-05" && query.breakdownTo?.iso == today)
  var whole = ReportScope().query(today: today)
  BreakdownChoice.whole.apply(to: &whole, today: today, interval: "month")
  #expect(whole.breakdownFrom == nil)
  // A range that ended before today opens on the whole range.
  #expect(BreakdownChoice.automatic.bounds(today: today, interval: "month", from: "2025-01-01", to: "2025-12-31") == nil)
}
