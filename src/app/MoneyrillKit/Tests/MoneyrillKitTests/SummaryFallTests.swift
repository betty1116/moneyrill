import Testing

@testable import MoneyrillKit

@Test func onlyAFallIsMarkedAsOne() {
  func falls(_ change: Double) -> Int { Summary().portfolioSentence(change: change, period: "1M").filter(\.isFall).count }
  #expect(falls(-0.34) == 1)
  #expect(falls(0.34) == 0)
}
