// Mirrors the report shapes in src/web/types.ts.

public struct ReportSlice: Codable, Sendable, Hashable {
  public let category: CategoryRef
  public let amount: Money
  public let share: Double
}

public struct ReportTotals: Codable, Sendable, Hashable {
  public let income: Money
  public let expenses: Money
  public let net: Money
  /** Percent of income kept; nil when there was no income. */
  public let savingsRate: Double?

  enum CodingKeys: String, CodingKey {
    case income, expenses, net
    case savingsRate = "savings_rate"
  }
}

public struct ReportPeriod: Codable, Sendable, Hashable {
  public let start: Day
  public let end: Day
  public let income: Money
  public let expenses: Money
  public let net: Money
  public let partial: Bool
}

public struct CashFlowReport: Codable, Sendable {
  public struct Range: Codable, Sendable, Hashable {
    public let from: Day?
    public let to: Day?
  }
  public struct Breakdown: Codable, Sendable {
    public let from: Day?
    public let to: Day?
    public let totals: ReportTotals
    public let income: [ReportSlice]
    public let expenses: [ReportSlice]
  }
  public let range: Range
  public let totals: ReportTotals
  public let series: [ReportPeriod]
  public let breakdown: Breakdown
  public let firstDate: Day?
  public let lastDate: Day?
  public let skippedNonUSD: Int

  enum CodingKeys: String, CodingKey {
    case range, totals, series, breakdown
    case firstDate = "first_date"
    case lastDate = "last_date"
    case skippedNonUSD = "skipped_non_usd"
  }
}

public struct CategoryReport: Codable, Sendable {
  public struct Summary: Codable, Sendable, Hashable {
    public let count: Int
    public let largest: Money
    public let average: Money
    public let firstDate: Day?
    public let lastDate: Day?

    enum CodingKeys: String, CodingKey {
      case count, largest, average
      case firstDate = "first_date"
      case lastDate = "last_date"
    }
  }
  public let type: CategoryType
  public let total: Money
  public let slices: [ReportSlice]
  public let summary: Summary
}
