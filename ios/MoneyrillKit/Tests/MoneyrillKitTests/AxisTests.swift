import Testing

@testable import MoneyrillKit

@Test func marksCloseTogetherOnALargeBalanceReadDifferently() {
  let money = MoneyFormat()
  #expect([9_900_000, 9_950_000, 10_000_000].map { money.axis($0) } == ["$9.9M", "$9.95M", "$10M"])
  #expect([0, 500, 262_500, -2_000].map { money.axis($0) } == ["$0", "$500", "$262.5K", "-$2K"])
  #expect(MoneyFormat(isPrivate: true).axis(500) == "")
}
