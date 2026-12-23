import Testing

@testable import MoneyrillKit

@Test func signedFigures() {
  #expect(InvestmentText.signedPercent(14.23) == "+14.2%")
  #expect(InvestmentText.signedPercent(-2) == "−2.0%")
  #expect(InvestmentText.signedPercent(nil) == "—")
  #expect(InvestmentText.signedCash(-5, format: MoneyFormat()) == "−$5.00")
  #expect(InvestmentText.returnLabel(period: "YTD", hasReturn: false) == "YTD value change")
  #expect(InvestmentText.returnLabel(period: "ALL", hasReturn: true) == "All-time return")
}

@Test func holdingsCSVQuotesEveryCell() {
  let row = HoldingRow(
    accountID: "a", securityID: "s", date: "2026-01-01", symbol: "AB", name: "A \"B\" fund", assetClass: "Equities",
    quantity: 2, price: 1.5, value: 3)
  #expect(
    InvestmentText.holdingsCSV([row], portfolio: 6)
      == "security,name,quantity,price,value,weight\n\"AB\",\"A \"\"B\"\" fund\",\"2\",\"1.5\",\"3\",\"50\"")
}

@Test func aTinyHoldingIsNotZeroPercent() {
  #expect(InvestmentText.share(359, 1_000) == "35.9%")
  #expect(InvestmentText.share(1, 1_000) == "0.1%")
  #expect(InvestmentText.share(0.02, 1_000) == "<0.1%")
  #expect(InvestmentText.share(0, 1_000) == "0.0%")
  #expect(InvestmentText.share(5, 0) == "—")
}
