// The Swift side of tests/ios-golden-part2.ts.
import Foundation
import Testing

@testable import MoneyrillKit

private func n(_ v: Double?) -> JSONValue { .n(v) }
private func s(_ v: String?) -> JSONValue { .s(v) }
private func d(_ v: Decimal?) -> JSONValue { v.map(JSONValue.number) ?? .null }
private func arr<T>(_ v: [T], _ transform: (T) -> JSONValue) -> JSONValue { .array(v.map(transform)) }
private func strings(_ v: JSONValue) throws -> [String] { try v.read() }

private func holdingRow(_ v: JSONValue) -> HoldingRow {
  HoldingRow(
    accountID: v["account_id"].string!, securityID: v["security_id"].string!, date: v["date"].string!,
    symbol: v["symbol"].string, name: v["name"].string!, assetClass: v["asset_class"].string!,
    accountName: v["accountName"].string, quantity: v["quantity"].double, price: v["price"].double,
    value: v["value"].double, costBasis: v["cost_basis"].double, change: v["change"].double,
    priceDate: v["priceDate"].string, costKnown: v["costKnown"] == .null ? true : v["costKnown"].bool)
}

private func json(_ r: HoldingRow, position: Bool) -> JSONValue {
  var o: [String: JSONValue] = [
    "account_id": .string(r.accountID), "security_id": .string(r.securityID), "date": .string(r.date),
    "symbol": s(r.symbol), "name": .string(r.name), "asset_class": .string(r.assetClass),
    "accountName": s(r.accountName), "quantity": n(r.quantity), "price": n(r.price), "value": n(r.value),
    "cost_basis": n(r.costBasis), "change": n(r.change), "priceDate": s(r.priceDate),
  ]
  if position { o["costKnown"] = .bool(r.costKnown) }
  return .object(o)
}

private func chartRow(_ r: ChartRow) -> JSONValue {
  var o: [String: JSONValue] = ["date": .string(r.date), "portfolio": n(r.portfolio), "benchmark": n(r.benchmark)]
  for (key, value) in r.others { o[key] = n(value) }
  return .object(o)
}

private func transaction(_ v: JSONValue) throws -> Transaction { try v.read() }

private func draft(_ v: JSONValue) throws -> RuleDraft { try v.read() }

/// nil when the name is not one of these.
func answerPart2(_ name: String, _ a: [JSONValue]) throws -> JSONValue? {
  func str(_ i: Int) -> String { a[i].string ?? "" }
  let first = a.first ?? .null
  switch name {
  case "priceHistory": return try .of(Holdings.priceHistory(try first.read()))
  case "buildHoldingRows":
    let rows = Holdings.buildHoldingRows(try first.read(), try a[1].read(), str(2), try a[3].read())
    return arr(rows) { json($0, position: false) }
  case "aggregatePositions":
    guard case .array(let rows) = first else { return .null }
    return arr(Holdings.aggregatePositions(rows.map(holdingRow))) { json($0, position: true) }
  case "sortPositions":
    guard case .array(let rows) = first else { return .null }
    return arr(Holdings.sortPositions(rows.map(holdingRow), try a[1].read())) { json($0, position: true) }
  case "nextSort": return try .of(Holdings.nextSort(try first.read(), str(1)))
  case "buildSecurityDetail":
    guard case .array(let rows) = a[1] else { return .null }
    guard
      let detail = Holdings.buildSecurityDetail(
        first.string, rows.map(holdingRow), try a[2].read(), Set(try strings(a[3])), str(4), try a[5].read())
    else { return .null }
    return .object([
      "symbol": s(detail.symbol), "name": .string(detail.name), "price": n(detail.price),
      "amount": n(detail.amount), "change": n(detail.change),
      "points": arr(detail.points) { .object(["date": .string($0.date), "change": n($0.change)]) },
      "quantity": n(detail.quantity), "value": n(detail.value),
      "accounts": arr(detail.accounts) { json($0, position: false) },
    ])
  case "allocate":
    guard case .array(let rows) = first else { return .null }
    return try .of(Holdings.allocate(rows.map(holdingRow), str(1)))

  case "availableBenchmarks": return try .of(Performance.availableBenchmarks(try first.read(), a[1].bool))
  case "benchmarkSeries": return try .of(Performance.benchmarkSeries(try first.read(), str(1), str(2)))
  case "performanceSeries":
    return arr(Performance.performanceSeries(try first.read(), try a[1].read(), a[2].double), chartRow)
  case "periodReturn":
    return try .of(Performance.periodReturn(str(0), str(1), a[2].double!, a[3].double!, try a[4].read()))
  case "portfolioReturn":
    return try .of(Performance.portfolioReturn(try first.read(), try a[1].read(), str(2), a[3].string))
  case "returnStatus":
    let result: PortfolioReturn? = first["result"] == .null ? nil : try first["result"].read()
    return s(
      Performance.returnStatus(
        wholePortfolio: first["wholePortfolio"].bool, flowsLoaded: first["flowsLoaded"].bool,
        flowsFrom: first["flowsFrom"].string, lastBalanceDate: first["lastBalanceDate"].string, result: result
      ).rawValue)
  case "appearanceFlows":
    guard case .array(let accounts) = first else { return .null }
    return try .of(Performance.appearanceFlows(accounts.map { $0["id"].string! }, try a[1].read()))
  case "valueSeries":
    return arr(Performance.valueSeries(try first.read())) {
      .object(["date": .string($0.date), "value": n($0.value)])
    }
  case "returnChart": return arr(Performance.returnChart(try first.read(), try a[1].read()), chartRow)
  case "withBenchmarks":
    guard case .array(let rows) = first else { return .null }
    let chart = rows.map {
      ChartRow(date: $0["date"].string!, portfolio: $0["portfolio"].double, benchmark: $0["benchmark"].double)
    }
    return arr(Performance.withBenchmarks(chart, try a[1].read(), try strings(a[2]), str(3)), chartRow)

  case "legend":
    let legend = Reports.legend(try first.read())
    return .object(["items": try .of(legend.items), "all": try .of(legend.all)])
  case "periodLabel": return s(Reports.periodLabel(first["start"].string!, str(1), long: a[2].bool))
  case "periodTitle": return s(Reports.periodTitle(first["start"].string!, str(1)))
  case "periodOf": return try .of(Reports.periodOf(str(0), str(1)))
  case "chartRows": return try .of(Reports.chartRows(try first.read(), str(1)))
  case "historyRows":
    return try .of(Reports.historyRows(try first.read(), str(1) == "income" ? .income : .expense, str(2)))
  case "toCsv": return s(Reports.toCsv(try strings(first), try a[1].read([[String?]].self)))
  case "averageOf":
    guard case .array(let rows) = first else { return .null }
    return n(Reports.averageOf(rows.map { ($0["value"].string!, $0["partial"].bool) }))

  case "comparisonPlan": return try .of(SpendingCompare.comparisonPlan(try first.read(), str(1)))
  case "weekStart": return s(SpendingCompare.weekStart(str(0)))
  case "buildComparison":
    let c = SpendingCompare.buildComparison(try first.read(), str(1), try a[2].read())
    return .object([
      "rows": arr(c.rows) { .object(["label": .string($0.label), "current": d($0.current), "previous": d($0.previous)]) },
      "currentLabel": .string(c.currentLabel), "previousLabel": .string(c.previousLabel),
      "current": d(c.current), "previousSoFar": d(c.previousSoFar), "any": .bool(c.any),
    ])

  case "parseCents": return n(Splits.parseCents(str(0)).map(Double.init))
  case "formatCents": return s(Splits.formatCents(first.int))
  case "totalCents": return n(Splits.totalCents(str(0)).map(Double.init))
  case "remainingCents": return n(Double(Splits.remainingCents(first.int, try a[1].read())))
  case "draftProblem": return s(Splits.draftProblem(first.int, try a[1].read()))
  case "splitBody": return .object(["splits": try .of(Splits.splitBody(str(0), try a[1].read()))])
  case "evenShares": return try .of(Splits.evenShares(a[0].int, a[1].int))
  case "spreadDates":
    return arr(Splits.spreadDates(str(0), a[1].int, try a[2].read()), s)

  case "sortTransactions":
    return arr(Transactions.sortTransactions(try first.read())) { .string($0.id) }
  case "groupByDate":
    return arr(Transactions.groupByDate(try first.read(), skipInvestments: a[1].bool)) {
      .object(["date": .string($0.date), "rows": arr($0.rows) { .string($0.id) }, "net": d($0.net)])
    }
  case "merchantOf": return s(Transactions.merchantOf(try transaction(first)))
  case "isInvestmentRow": return .bool(Transactions.isInvestmentRow(try transaction(first)))
  case "activityLabel": return s(Transactions.activityLabel(try transaction(first)))
  case "investmentLabel":
    return s(
      Transactions.investmentLabel(
        type: first["type"].string!, subtype: first["subtype"].string, quantity: first["quantity"].string!,
        price: first["price"].string, symbol: first["symbol"].string))
  case "longDate": return s(Transactions.longDate(str(0)))

  case "bodyOf":
    switch Rules.bodyOf(try draft(first)) {
    case .problem(let text): return .object(["problem": .string(text)])
    case .body(let conditions, let category):
      return .object([
        "body": .object(["conditions": try .of(conditions), "category_id": .number(Decimal(category))])
      ])
    }
  case "draftOf":
    // The web's sample rule carries only what draftOf reads.
    return try .of(RuleDraft.of(try first.read()))
  case "describeConditions":
    return arr(
      Rules.describeConditions(try first.read(), category: { "#\($0)" }, account: { "@\($0)" }), s)
  case "moved": return try .of(Rules.moved(try first.read([Int].self), a[1].int, a[2].int))
  case "matchSummary":
    return s(Rules.matchSummary(matching: first["matching"].int, skipped: try first["skipped"].read()))
  case "ruleAccounts": return arr(Rules.ruleAccounts(try first.read())) { .string($0.id) }
  default: return nil
  }
}
