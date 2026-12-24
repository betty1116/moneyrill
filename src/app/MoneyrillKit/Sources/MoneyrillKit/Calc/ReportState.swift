// What src/web/components/ReportsTab.tsx and reports/CashFlowReport.tsx keep in the address.
import Foundation

public enum ReportPage: String, Codable, Sendable, CaseIterable, Hashable {
  case cashFlow = "Cash flow"
  case spending = "Spending"
  case income = "Income"
}

/// The date range and filters shared by the three reports.
public struct ReportScope: Sendable, Hashable {
  public var date: DateSpec
  public var categories: [Int]
  public var accounts: [String]

  public init(date: DateSpec = .default, categories: [Int] = [], accounts: [String] = []) {
    self.date = date
    self.categories = categories
    self.accounts = accounts
  }

  public var filterCount: Int { categories.count + accounts.count }

  public func query(today: String) -> ReportQuery {
    let bounds = ReportDates.resolveSpec(date, today)
    var query = ReportQuery()
    query.from = bounds.from.flatMap(Day.init)
    query.to = bounds.to.flatMap(Day.init)
    query.today = Day(today)
    query.categories = categories
    query.accounts = accounts
    return query
  }
}

/// A category or a merchant shown period by period.
public struct HistoryTarget: Sendable, Hashable, Identifiable {
  public var categoryID: Int?
  public var merchant: String?
  public var type: CategoryType
  public var interval: String
  /// Start of the chosen period; nil = the latest with activity.
  public var period: String?
  public var scope: ReportScope

  public init(
    categoryID: Int? = nil, merchant: String? = nil, type: CategoryType, interval: String = "month",
    period: String? = nil, scope: ReportScope = ReportScope()
  ) {
    self.categoryID = categoryID
    self.merchant = merchant
    self.type = type
    self.interval = interval
    self.period = period
    self.scope = scope
  }

  public var id: Self { self }

  /// The scope narrowed to the subject: a category replaces the category filter; a merchant adds to it.
  public func query(today: String) -> ReportQuery {
    var query = scope.query(today: today)
    if let categoryID { query.categories = [categoryID] }
    query.merchant = merchant
    return query
  }
}

/// Which part of the range the cash-flow breakdown shows.
public enum BreakdownChoice: Sendable, Equatable {
  /// Not chosen: the period holding today when the range reaches it.
  case automatic
  case whole
  case period(String, String)

  public func bounds(today: String, interval: String, from: String?, to: String?) -> (start: String, end: String)? {
    switch self {
    case .whole: return nil
    case .period(let start, let end): return (start, end)
    case .automatic:
      let now = Reports.periodOf(today, interval)
      return now.end >= (from ?? "") && now.start <= (to ?? today) ? (now.start, now.end) : nil
    }
  }

  /// Sets the breakdown's dates, cut to the range: the first and last periods may stick out of it.
  public func apply(to query: inout ReportQuery, today: String, interval: String) {
    guard let picked = bounds(today: today, interval: interval, from: query.from?.iso, to: query.to?.iso) else { return }
    query.breakdownFrom = Day(max(picked.start, query.from?.iso ?? picked.start))
    query.breakdownTo = Day(min(picked.end, query.to?.iso ?? picked.end))
  }
}
