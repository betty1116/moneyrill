// The wording of src/web/components/PortfolioCard.tsx and HoldingsTable.tsx.
import Foundation

public enum InvestmentText {
  /// "+14.2%", or "—" when it cannot be worked out.
  public static func signedPercent(_ value: Double?) -> String {
    guard let value, value.isFinite else { return "—" }
    return "\(value >= 0 ? "+" : "−")\(String(format: "%.1f", abs(value)))%"
  }

  /// A holding's part of the portfolio: "35.9%", or "<0.1%" for one too small to round to anything.
  public static func share(_ part: Double, _ whole: Double) -> String {
    let text = MoneyFormat.share(part, whole)
    return text == "0.0%" && part > 0 ? "<0.1%" : text
  }

  /// Private mode also hides which way it went.
  public static func signedCash(_ value: Double?, format: MoneyFormat) -> String {
    guard let value, value.isFinite else { return "—" }
    if format.isPrivate { return MoneyFormat.mask }
    return (value >= 0 ? "+" : "−") + format.cash(abs(value))
  }

  public static func returnLabel(period: String, hasReturn: Bool) -> String {
    "\(Summary.periodName(period)) \(hasReturn ? "return" : "value change")"
  }

  public static func countedFrom(_ result: PortfolioReturn, format: MoneyFormat) -> String {
    let why =
      switch result.limit {
      case .range: ""
      case .balance: " (the first balance on record)"
      case .flows: " (cash flows are known from the day after)"
      }
    return "Counted from \(MoneyFormat.dateLabelYear(result.from)) · opening balance \(format.cash(result.startValue))\(why)"
  }

  /// The same cells and quoting as the web's export.
  public static func holdingsCSV(_ positions: [HoldingRow], portfolio: Double) -> String {
    func number(_ v: Double?) -> String {
      guard let v else { return "" }
      return v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(v)
    }
    let rows = positions.map { h in
      [
        h.symbol ?? "", h.name, number(h.quantity), number(h.price), number(h.value),
        portfolio > 0 ? number((h.value ?? 0) / portfolio * 100) : "",
      ]
      .map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
      .joined(separator: ",")
    }
    return (["security,name,quantity,price,value,weight"] + rows).joined(separator: "\n")
  }
}
