// Mirrors what src/web/state/useAppModel.ts derives from the overview: which accounts count, net worth and its change, the
// charts, the portfolio, holdings, allocation and the return. Pure: the app's models hold the inputs and call this.
import Foundation

public struct CustomRange: Codable, Sendable, Equatable {
  public var from: String
  public var to: String
  public init(from: String, to: String) {
    self.from = from
    self.to = to
  }
}

/// What the person has chosen. The defaults are the web's.
public struct DerivedInput: Sendable, Equatable {
  public var page: Tab = .home
  public var dataset = "simulated"
  public var period = "1M"
  /// Home keeps its own range: it offers 1W and Custom, which the other pages do not.
  public var homePeriod = "1M"
  public var customRange: CustomRange?
  public var investmentPeriod = "YTD"
  public var search = ""
  public var selected: [String] = []
  public var holdingSort = HoldingSort.default
  public var openSecurity: String?
  public var allocation = "asset"
  public init() {}

  public var activePeriod: String { page == .investments ? investmentPeriod : page == .home ? homePeriod : period }
}

public struct SeriesPoint: Sendable, Equatable {
  public let date: String
  public let value: Double?
  public let missing: Int
  public init(date: String, value: Double?, missing: Int) {
    self.date = date
    self.value = value
    self.missing = missing
  }
}

public struct Derived: Sendable {
  public let production: Bool
  public let base: [Account]
  public let accounts: [Account]
  public let investments: [Account]
  public let selected: [String]
  public let investmentAccounts: [Account]
  public let included: [Account]
  public let lastDate: String
  public let activePeriod: String
  public let start: String
  public let chart: [SeriesPoint]
  public let investmentHistory: [SeriesPoint]
  public let assets: Double
  public let liabilities: Double
  public let net: Double
  public let beginning: Double?
  public let netChange: Double?
  public let netPercent: Double?
  /// The days the change runs over, for its words.
  public let span: Span
  public let portfolio: Double
  public let portfolioEnd: Double?
  public let portfolioStart: Double?
  /// Included accounts with no balance.
  public let unknown: Int
  public let holdings: [HoldingRow]
  public let positions: [HoldingRow]
  public let securityDetail: SecurityDetail?
  public let allocations: [Allocation]
  public let negativeAllocation: Bool
  public let positiveAllocation: [Allocation]
  public let allocationTotal: Double
  public let benchmarkOptions: [BenchmarkOption]
  public let performance: [ChartRow]
  public let returns: PortfolioReturn?
  public let returnReason: ReturnStatus
  public let lastInvestmentDate: String?

  /// `cashFlows` is nil when they could not be loaded: the page then falls back to the change in value.
  public static func compute(
    _ data: Overview, _ cashFlows: CashFlows?, _ input: DerivedInput, now: Date = Date()
  ) -> Derived {
    let production = data.mode == "production"
    let base = Accounts.visibleAccounts(data.accounts, production: production, dataset: input.dataset)
    let accounts = Accounts.searchAccounts(base, input.search)
    let investments = base.filter { $0.kind == .investment && $0.included && $0.currency == "USD" }
    // No account picked means all of them; a pick that no longer exists is ignored.
    let picked = input.selected.filter { id in investments.contains { $0.id == id } }
    let investmentAccounts = picked.isEmpty ? investments : investments.filter { picked.contains($0.id) }
    let included = accounts.filter { $0.included && $0.currency == "USD" }
    let lastDate = Accounts.lastBalanceDate(data.balances, now: now)
    let activePeriod = input.activePeriod
    let custom = activePeriod == Periods.custom ? input.customRange : nil
    // A custom range may end before the latest snapshot.
    let end = custom.flatMap { $0.to < lastDate ? $0.to : nil }
    var snapshotDates = Set(data.balances.map(\.date.iso))
    snapshotDates.formUnion(data.netWorth.map(\.date.iso))
    let requested = custom?.from ?? Periods.startDate(lastDate, activePeriod)
    let start = Periods.openingDate(requested, activePeriod, snapshotDates)

    func upToEnd(_ series: [SeriesPoint]) -> [SeriesPoint] {
      guard let end else { return series }
      return series.filter { $0.date <= end }
    }
    func history(_ list: [Account], from: String, signed: Bool) -> [SeriesPoint] {
      History.balanceHistory(list.map { ($0.id, $0.kind) }, data.balances, from: from, signed: signed)
        .map { SeriesPoint(date: $0.date, value: $0.value?.double, missing: $0.missing) }
    }
    // Imported totals cover accounts this app cannot see, so they apply only to the unfiltered view.
    let useImported =
      !data.netWorth.isEmpty && input.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && accounts.count == base.count
    let chart = upToEnd(
      useImported
        ? data.netWorth.filter { $0.date.iso >= start }
          .map { SeriesPoint(date: $0.date.iso, value: $0.netWorth.double, missing: 0) }
        : history(included, from: start, signed: true))
    let investmentHistory = upToEnd(history(investmentAccounts, from: start, signed: false))
    let totals = Accounts.summarizeNetWorth(included)
    let net = totals.net.double

    // A range that ends before today measures to its last point; otherwise to today's balances.
    func closing(_ series: [SeriesPoint], _ today: Double) -> Double? { end == nil ? today : series.last?.value }
    let netEnd = closing(chart, net)
    let span = Span(from: chart.first?.date ?? start, to: custom?.to ?? lastDate, early: start < requested)
    let beginning = chart.count > 1 ? chart[0].value : nil
    let netChange = netEnd.flatMap { MoneyFormat.delta($0, beginning) }
    let netPercent = netEnd.flatMap { MoneyFormat.pct($0, beginning) }
    let portfolio = investmentAccounts.reduce(0.0) { $0 + ($1.balance?.double ?? 0) }
    let portfolioEnd = closing(investmentHistory, portfolio)
    let portfolioStart = investmentHistory.count > 1 ? investmentHistory[0].value : nil

    // The Investments page lists what is held; a balance the holdings do not explain is left out.
    let holdings = Holdings.buildHoldingRows(investmentAccounts, data.holdings, start, data.prices)
      .filter { $0.assetClass != Holdings.unreported }
    let positions = Holdings.sortPositions(Holdings.aggregatePositions(holdings), input.holdingSort)
    let investmentIDs = investmentAccounts.map(\.id)
    let detail = Holdings.buildSecurityDetail(
      input.openSecurity, holdings, data.holdings, Set(investmentIDs), start, data.prices)
    let allocations = Holdings.allocate(holdings, input.allocation)
    let benchmarkOptions = Performance.availableBenchmarks(
      data.benchmarks, !production && input.dataset == "simulated")

    // The return needs the whole portfolio: a bank transfer cannot be assigned to one of its accounts.
    let wholePortfolio = !investments.isEmpty && investmentAccounts.count == investments.count
    let fullHistory = history(investmentAccounts, from: "1900-01-01", signed: false)
      .map { ValuePoint(date: $0.date, value: $0.value) }
    var returns: PortfolioReturn?
    if wholePortfolio, let cashFlows {
      let flows =
        cashFlows.flows.map { Flow(date: $0.date.iso, amount: $0.amount.double) }
        + Performance.appearanceFlows(investmentIDs, data.balances)
      returns = Performance.portfolioReturn(fullHistory, flows, start, cashFlows.from?.iso)
    }
    let lastInvestmentDate = fullHistory.last { $0.value != nil }?.date
    let reason = Performance.returnStatus(
      wholePortfolio: wholePortfolio, flowsLoaded: cashFlows != nil, flowsFrom: cashFlows?.from?.iso,
      lastBalanceDate: lastInvestmentDate, result: returns)
    let symbols = benchmarkOptions.map(\.symbol)
    let performance =
      if let returns {
        Performance.withBenchmarks(
          Performance.returnChart(returns.points, []), data.benchmarks, symbols, returns.from)
      } else {
        Performance.withBenchmarks(
          Performance.performanceSeries(
            investmentHistory.map { ValuePoint(date: $0.date, value: $0.value) }, [], portfolioStart),
          data.benchmarks, symbols, investmentHistory.first?.date ?? start)
      }

    return Derived(
      production: production, base: base, accounts: accounts, investments: investments, selected: picked,
      investmentAccounts: investmentAccounts, included: included, lastDate: lastDate, activePeriod: activePeriod,
      start: start, chart: chart, investmentHistory: investmentHistory, assets: totals.assets.double,
      liabilities: totals.liabilities.double, net: net, beginning: beginning, netChange: netChange,
      netPercent: netPercent, span: span, portfolio: portfolio, portfolioEnd: portfolioEnd,
      portfolioStart: portfolioStart, unknown: included.count { $0.balance == nil }, holdings: holdings,
      positions: positions, securityDetail: detail, allocations: allocations,
      negativeAllocation: allocations.contains { $0.value < 0 },
      positiveAllocation: allocations.filter { $0.value > 0 },
      allocationTotal: allocations.reduce(0) { $0 + $1.value }, benchmarkOptions: benchmarkOptions,
      performance: performance, returns: returns, returnReason: reason, lastInvestmentDate: lastInvestmentDate)
  }
}
