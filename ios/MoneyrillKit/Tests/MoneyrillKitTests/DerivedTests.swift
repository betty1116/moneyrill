// What the web's useAppModel derived for a list of choices (derived.json, written by tests/ui/ios-derived.test.tsx).
import Foundation
import Testing

@testable import MoneyrillKit

private struct World: Decodable {
  struct Case: Decodable {
    let `in`: JSONValue
    let out: JSONValue
  }
  let name: String
  let overview: Overview
  let cashFlows: CashFlows?
  let cases: [Case]
}

private func input(_ v: JSONValue) throws -> DerivedInput {
  var i = DerivedInput()
  i.page = v["page"].string == "investments" ? .investments : v["page"].string == "accounts" ? .accounts : .home
  i.dataset = v["dataset"].string ?? i.dataset
  i.period = v["period"].string ?? i.period
  i.homePeriod = v["homePeriod"].string ?? i.homePeriod
  if v["customRange"] != .null { i.customRange = try v["customRange"].read() }
  i.investmentPeriod = v["investmentPeriod"].string ?? i.investmentPeriod
  i.search = v["search"].string ?? ""
  if v["selected"] != .null { i.selected = try v["selected"].read() }
  if v["holdingSort"] != .null { i.holdingSort = try v["holdingSort"].read() }
  i.openSecurity = v["openSecurity"].string
  i.allocation = v["allocation"].string ?? i.allocation
  return i
}

private func output(_ d: Derived) throws -> [String: JSONValue] {
  func n(_ v: Double?) -> JSONValue { .n(v) }
  func ids(_ list: [Account]) -> JSONValue { .array(list.map { .string($0.id) }) }
  func series(_ list: [SeriesPoint]) -> JSONValue {
    .array(list.map { .object(["date": .string($0.date), "value": n($0.value), "missing": .number(Decimal($0.missing))]) })
  }
  func position(_ p: HoldingRow) -> JSONValue {
    .object([
      "security_id": .string(p.securityID), "quantity": n(p.quantity), "price": n(p.price), "value": n(p.value),
      "cost_basis": n(p.costBasis), "change": n(p.change),
    ])
  }
  return [
    "base": ids(d.base), "accounts": ids(d.accounts), "investments": ids(d.investments),
    "selected": .array(d.selected.map(JSONValue.string)), "investmentAccounts": ids(d.investmentAccounts),
    "included": ids(d.included), "lastDate": .string(d.lastDate), "activePeriod": .string(d.activePeriod),
    "start": .string(d.start), "chart": series(d.chart), "investmentHistory": series(d.investmentHistory),
    "assets": n(d.assets), "liabilities": n(d.liabilities), "net": n(d.net), "beginning": n(d.beginning),
    "netChange": n(d.netChange), "netPercent": n(d.netPercent), "span": try .of(d.span),
    "portfolio": n(d.portfolio), "portfolioEnd": n(d.portfolioEnd), "portfolioStart": n(d.portfolioStart),
    "unknown": .number(Decimal(d.unknown)), "holdings": .array(d.holdings.map(position)),
    "positions": .array(d.positions.map(position)),
    "securityDetail": d.securityDetail.map { s in
      .object([
        "name": .string(s.name), "price": n(s.price), "change": n(s.change), "value": n(s.value),
        "points": .array(s.points.map { .object(["date": .string($0.date), "change": n($0.change)]) }),
      ])
    } ?? .null,
    "allocations": try .of(d.allocations), "negativeAllocation": .bool(d.negativeAllocation),
    "positiveAllocation": try .of(d.positiveAllocation), "allocationTotal": n(d.allocationTotal),
    "benchmarkOptions": .array(d.benchmarkOptions.map { .string($0.symbol) }),
    "performance": .array(
      d.performance.map { row in
        var o: [String: JSONValue] = [
          "date": .string(row.date), "portfolio": n(row.portfolio), "benchmark": n(row.benchmark),
        ]
        for (key, value) in row.others { o[key] = n(value) }
        return .object(o)
      }),
    "returns": try d.returns.map { try .of($0) } ?? .null,
    "returnReason": .string(d.returnReason.rawValue), "lastInvestmentDate": .s(d.lastInvestmentDate),
  ]
}

@Test func derivesWhatTheWebDerives() throws {
  let url = try #require(Bundle.module.url(forResource: "derived", withExtension: "json", subdirectory: "TestData"))
  let worlds = try JSONDecoder().decode([World].self, from: Data(contentsOf: url))
  var total = 0
  for world in worlds {
    for one in world.cases {
      total += 1
      let got = try output(Derived.compute(world.overview, world.cashFlows, try input(one.in)))
      let wrong = got.keys.sorted().filter { !got[$0]!.matches(one.out[$0]) }
      let encoder = JSONEncoder()
      let choices = String(decoding: try encoder.encode(one.in), as: UTF8.self)
      let detail = wrong.first.map { key in
        "web \(String(decoding: (try? encoder.encode(one.out[key])) ?? Data(), as: UTF8.self).prefix(200)) app \(String(decoding: (try? encoder.encode(got[key]!)) ?? Data(), as: UTF8.self).prefix(200))"
      }
      #expect(wrong.isEmpty, "\(world.name) \(choices): \(wrong) \(detail ?? "")")
    }
  }
  #expect(total > 30)
}
