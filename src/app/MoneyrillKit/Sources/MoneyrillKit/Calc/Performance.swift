// Mirrors src/web/lib/performance.ts: the portfolio return (chained monthly Modified Dietz) and benchmark lines.

public struct BenchmarkOption: Codable, Sendable, Equatable {
  public let symbol: String
  public let label: String
  public let note: String
  public let simulated: Bool
}

public struct ValuePoint: Codable, Sendable, Equatable {
  public let date: String
  public let value: Double?
  public init(date: String, value: Double?) {
    self.date = date
    self.value = value
  }
}

/// Money added to (positive) or taken out of (negative) the portfolio from outside, on a date.
public struct Flow: Codable, Sendable, Equatable {
  public let date: String
  public let amount: Double
  public init(date: String, amount: Double) {
    self.date = date
    self.amount = amount
  }
}

public struct ReturnPeriod: Codable, Sendable, Equatable {
  public let start: String
  public let end: String
  public let startValue: Double
  public let endValue: Double
  public let flow: Double
  public let gain: Double
  public let ret: Double?
}

public struct ReturnPoint: Codable, Sendable, Equatable {
  public let date: String
  public let value: Double
  public let portfolio: Double?
}

public enum OpeningLimit: String, Codable, Sendable { case range, balance, flows }

public struct PortfolioReturn: Codable, Sendable, Equatable {
  public let from: String
  public let limit: OpeningLimit
  public let to: String
  public let startValue: Double
  public let endValue: Double
  public let flow: Double
  public let gain: Double
  public let ret: Double?
  public let periods: [ReturnPeriod]
  public let points: [ReturnPoint]
}

public enum ReturnStatus: String, Codable, Sendable { case ok, accounts, unloaded, late, nobase }

/// One row of a performance chart: percent change from the first point.
public struct ChartRow: Sendable, Equatable {
  public let date: String
  public let portfolio: Double?
  public let benchmark: Double?
  /// Extra benchmark columns, keyed "bm:SYMBOL".
  public var others: [String: Double?] = [:]
}

public enum Performance {
  public static let benchmarkOptions = [
    BenchmarkOption(symbol: "SPY", label: "S&P 500", note: "SPY · dividends reinvested", simulated: false),
    BenchmarkOption(symbol: "QQQ", label: "Nasdaq-100", note: "QQQ · dividends reinvested", simulated: false),
    BenchmarkOption(symbol: "US large cap", label: "US large cap", note: "Simulated benchmark", simulated: true),
    BenchmarkOption(
      symbol: "US total market", label: "US total market", note: "Simulated benchmark", simulated: true),
    BenchmarkOption(symbol: "US bonds", label: "US bonds", note: "Simulated benchmark", simulated: true),
  ]

  public static func availableBenchmarks(_ benchmarks: [Benchmark], _ includeSimulated: Bool) -> [BenchmarkOption] {
    let present = Set(benchmarks.map(\.symbol))
    return benchmarkOptions.filter { present.contains($0.symbol) && (includeSimulated || !$0.simulated) }
  }

  /// One symbol's observations, including the last one before `from` so the start can be filled.
  public static func benchmarkSeries(_ benchmarks: [Benchmark], _ symbol: String, _ from: String) -> [Benchmark] {
    let own = benchmarks.filter { $0.symbol == symbol }
    guard let first = own.firstIndex(where: { $0.date.iso >= from }) else { return Array(own.suffix(1)) }
    return Array(own[max(0, first - 1)...])
  }

  /// Percent change of a benchmark from its first level on the dates (latest close on or before each).
  private static func rebased(_ dates: [String], _ benchmarks: [Benchmark]) -> [Double?] {
    var i = -1
    let levels: [Double?] = dates.map { date in
      while i + 1 < benchmarks.count && benchmarks[i + 1].date.iso <= date { i += 1 }
      return i >= 0 ? benchmarks[i].level.double : nil
    }
    let base = levels.compactMap { $0 }.first
    return levels.map { level in
      guard let level, let base, base != 0 else { return nil }
      return MoneyFormat.pct(level, base)
    }
  }

  public static func performanceSeries(
    _ history: [ValuePoint], _ benchmarks: [Benchmark], _ portfolioStart: Double?
  ) -> [ChartRow] {
    let lines = rebased(history.map(\.date), benchmarks)
    return zip(history, lines).map { row, line in
      ChartRow(
        date: row.date, portfolio: row.value.flatMap { MoneyFormat.pct($0, portfolioStart) }, benchmark: line)
    }
  }

  private static func days(_ a: String, _ b: String) -> Double {
    Double(CalendarMath.dayNumber(b) - CalendarMath.dayNumber(a))
  }
  private static func monthStart(_ date: String) -> String { date.prefix(7) + "-01" }
  private static func monthEnd(_ date: String) -> String {
    let p = CalendarMath.parseIso(date)!
    return CalendarMath.toIso(p.y, p.m, CalendarMath.daysInMonth(p.y, p.m))
  }

  /// The last day of every month that ends after `after` and before `before`.
  private static func monthEnds(_ after: String, _ before: String) -> [String] {
    var out: [String] = []
    var end = monthEnd(after)
    while end < before {
      if end > after { out.append(end) }
      end = monthEnd(CalendarMath.addDays(end, 1))
    }
    return out
  }

  /// The value on the last known date on or before `date`.
  private static func valueOn(_ rows: [ValuePoint], _ date: String) -> Double? {
    var found: Double?
    for r in rows {
      if r.date > date { break }
      found = r.value
    }
    return found
  }

  /// Modified Dietz return of one period (start, end].
  public static func periodReturn(
    _ startDate: String, _ endDate: String, _ startValue: Double, _ endValue: Double, _ flows: [Flow]
  ) -> ReturnPeriod {
    let inside = flows.filter { $0.date > startDate && $0.date <= endDate }
    let length = days(startDate, endDate)
    let flow = inside.reduce(0.0) { $0 + $1.amount }
    let weighted = inside.reduce(0.0) { $0 + $1.amount * ((days($1.date, endDate) + 0.5) / length) }
    let base = startValue + weighted
    let gain = endValue - startValue - flow
    return ReturnPeriod(
      start: startDate, end: endDate, startValue: startValue, endValue: endValue, flow: flow, gain: gain,
      ret: base > 0 ? gain / base : nil)
  }

  public static func portfolioReturn(
    _ history: [ValuePoint], _ flows: [Flow], _ range: String, _ flowsFrom: String? = nil
  ) -> PortfolioReturn? {
    let rows = history.filter { $0.value != nil }
    guard let firstRow = rows.first, let last = rows.last else { return nil }
    let before = CalendarMath.addDays(range, -1)
    let snapped = before == monthEnd(before) ? before : CalendarMath.addDays(monthStart(before), -1)
    // Never open before the first balance, nor before `flowsFrom`.
    var opening = snapped < firstRow.date ? firstRow.date : snapped
    var limit: OpeningLimit = snapped < firstRow.date ? .balance : .range
    if let flowsFrom, !flowsFrom.isEmpty, CalendarMath.addDays(flowsFrom, -1) > opening {
      opening = CalendarMath.addDays(flowsFrom, -1)
      limit = .flows
    }
    guard let first = valueOn(rows, opening), last.date > opening else { return nil }
    let bounds = [opening] + monthEnds(opening, last.date) + [last.date]
    var periods: [ReturnPeriod] = []
    var points = [ReturnPoint(date: opening, value: first, portfolio: 0)]
    var chained: Double? = 1
    for i in 1..<bounds.count {
      let from = bounds[i - 1]
      let startValue = valueOn(rows, from) ?? first
      for row in rows where row.date > from && row.date <= bounds[i] {
        let part = periodReturn(from, row.date, startValue, row.value!, flows)
        var portfolio: Double?
        if let chained, let ret = part.ret { portfolio = (chained * (1 + ret) - 1) * 100 }
        points.append(ReturnPoint(date: row.date, value: row.value!, portfolio: portfolio))
      }
      let whole = periodReturn(from, bounds[i], startValue, valueOn(rows, bounds[i])!, flows)
      periods.append(whole)
      if let c = chained, let ret = whole.ret { chained = c * (1 + ret) } else { chained = nil }
    }
    return PortfolioReturn(
      from: opening, limit: limit, to: last.date, startValue: first, endValue: periods.last!.endValue,
      flow: periods.reduce(0) { $0 + $1.flow }, gain: periods.reduce(0) { $0 + $1.gain },
      ret: chained.map { $0 - 1 }, periods: periods, points: points)
  }

  public static func returnStatus(
    wholePortfolio: Bool, flowsLoaded: Bool, flowsFrom: String?, lastBalanceDate: String?, result: PortfolioReturn?
  ) -> ReturnStatus {
    if result != nil { return .ok }
    if !wholePortfolio { return .accounts }
    if !flowsLoaded { return .unloaded }
    if let flowsFrom, let lastBalanceDate, flowsFrom > lastBalanceDate { return .late }
    return .nobase
  }

  /// An account that shows up after the history began adds its whole balance in one day: that is a deposit.
  public static func appearanceFlows(_ accountIDs: [String], _ balances: [BalanceSnapshot]) -> [Flow] {
    let ids = Set(accountIDs)
    var first: [(id: String, date: String, balance: Double)] = []
    var seen: Set<String> = []
    // Equal days keep their order (Swift's sort is stable), and ISO days need no locale.
    for b in balances.sorted(by: { $0.date.iso < $1.date.iso })
    where ids.contains(b.accountID) && !seen.contains(b.accountID) {
      guard let balance = b.currentBalance else { continue }
      seen.insert(b.accountID)
      first.append((b.accountID, b.date.iso, balance.double))
    }
    guard let began = first.map(\.date).min() else { return [] }
    return first.filter { $0.date > began }.map { Flow(date: $0.date, amount: $0.balance) }
  }

  public static func valueSeries(_ r: PortfolioReturn) -> [ValuePoint] {
    r.points.map { ValuePoint(date: $0.date, value: $0.value) }
  }

  public static func returnChart(_ points: [ReturnPoint], _ benchmarks: [Benchmark]) -> [ChartRow] {
    let lines = rebased(points.map(\.date), benchmarks)
    return zip(points, lines).map { ChartRow(date: $0.date, portfolio: $0.portfolio, benchmark: $1) }
  }

  public static func benchmarkKey(_ symbol: String) -> String { "bm:" + symbol }

  public static func withBenchmarks(
    _ rows: [ChartRow], _ all: [Benchmark], _ symbols: [String], _ from: String
  ) -> [ChartRow] {
    var out = rows
    let dates = rows.map(\.date)
    for symbol in symbols {
      let values = rebased(dates, benchmarkSeries(all, symbol, from))
      for (k, value) in values.enumerated() { out[k].others.updateValue(value, forKey: benchmarkKey(symbol)) }
    }
    return out
  }
}
