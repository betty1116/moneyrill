import Testing

@testable import MoneyrillKit

@Test func marksCloseTogetherOnALargeBalanceReadDifferently() {
  let money = MoneyFormat()
  #expect([9_900_000, 9_950_000, 10_000_000].map { money.axis($0) } == ["$9.9M", "$9.95M", "$10M"])
  #expect([0, 500, 262_500, -2_000].map { money.axis($0) } == ["$0", "$500", "$262.5K", "-$2K"])
  #expect(MoneyFormat(isPrivate: true).axis(500) == "")
}

@Test func aScaleHasAFewMarksThatReadDifferentlyAtEverySize() {
  #expect(ChartScale.marks(from: 254_000, to: 318_500) == [260_000, 280_000, 300_000])
  let money = MoneyFormat()
  for size in [40, 900, 12_000, 303_390, 999_800, 1_000_500, 10_250_000, 99_999_000, 1_250_000_000, -48_000] as [Double] {
    // From a balance that barely moves to one that doubled.
    for change in [0.002, 0.01, 0.2, 1] {
      let low = size - abs(size) * change / 2
      let high = size + abs(size) * change / 2
      let marks = ChartScale.marks(from: low, to: high)
      let labels = marks.map { money.axis($0) }
      #expect((2...6).contains(marks.count), "\(size) \(change): \(labels)")
      #expect(Set(labels).count == labels.count, "\(size) \(change): \(labels)")
      #expect(marks.allSatisfy { $0 >= low && $0 <= high })
      #expect(labels.allSatisfy { $0.count <= 9 }, "\(labels)")
    }
  }
  #expect(ChartScale.marks(from: 5, to: 5) == [])
}
