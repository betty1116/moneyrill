// Every answer the web's own functions gave (golden.json, written by tests/ios-golden.ts), asked again in Swift.
// Text, dates and money must match exactly; percentages within 1e-9 relative.
import Foundation
import Testing

@testable import MoneyrillKit

private struct Golden: Decodable {
  struct Case: Decodable {
    let `in`: [JSONValue]
    let out: JSONValue
  }
  let theme: [String: [String: String]]
  let cases: [String: [Case]]
}

private let golden: Golden = {
  let url = Bundle.module.url(forResource: "golden", withExtension: "json", subdirectory: "TestData")!
  return try! JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
}()

extension JSONValue: Equatable {
  public static func == (a: JSONValue, b: JSONValue) -> Bool { a.matches(b) }

  func read<T: Decodable>(_ type: T.Type = T.self) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(self))
  }
  var double: Double? { if case .number(let v) = self { Double("\(v)") } else { nil } }
  var string: String? { if case .string(let v) = self { v } else { nil } }
  var bool: Bool { if case .bool(let v) = self { v } else { false } }
  var int: Int { Int(double ?? 0) }
  subscript(_ key: String) -> JSONValue {
    if case .object(let o) = self { o[key] ?? .null } else { .null }
  }

  static func of(_ value: some Encodable) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
  }
  static func n(_ v: Double?) -> JSONValue { v.map { .number(Decimal($0)) } ?? .null }
  static func s(_ v: String?) -> JSONValue { v.map(JSONValue.string) ?? .null }

  /// Equal, taking a missing key as null and allowing for floating point in numbers.
  func matches(_ other: JSONValue) -> Bool {
    switch (self, other) {
    case (.null, .null): return true
    case (.bool(let a), .bool(let b)): return a == b
    case (.string(let a), .string(let b)): return a == b
    case (.number, .number):
      let (a, b) = (double!, other.double!)
      return a == b || abs(a - b) <= 1e-9 * max(abs(a), abs(b), 1)
    case (.array(let a), .array(let b)): return a.count == b.count && zip(a, b).allSatisfy { $0.matches($1) }
    case (.object(let a), .object(let b)):
      return Set(a.keys).union(b.keys).allSatisfy { (a[$0] ?? .null).matches(b[$0] ?? .null) }
    default: return false
    }
  }
}

private struct SnapshotAccount: Decodable {
  let id: String
  let kind: AccountKind
}

private func decimal(_ v: Decimal?) -> JSONValue { v.map(JSONValue.number) ?? .null }

/// Call the Swift port of one web function with the recorded arguments.
private func answer(_ name: String, _ a: [JSONValue]) throws -> JSONValue {
  func str(_ i: Int) -> String { a[i].string ?? "" }
  func num(_ i: Int) -> Double? { a[i].double }
  let first = a.first ?? .null
  let format = MoneyFormat(isPrivate: a.count > 2 && a[2].bool)
  let summary = Summary()
  func span(_ v: JSONValue) throws -> Span? { if case .null = v { nil } else { try v.read() } }

  switch name {
  case "toIso": return .s(CalendarMath.toIso(a[0].int, a[1].int, a[2].int))
  case "parseIso": return try .of(CalendarMath.parseIso(str(0)))
  case "addDays": return .s(CalendarMath.addDays(str(0), a[1].int))
  case "monthTitle": return .s(CalendarMath.monthTitle(a[0].int, a[1].int))
  case "dayLabel": return .s(CalendarMath.dayLabel(str(0)))
  case "monthGrid": return try .of(CalendarMath.monthGrid(a[0].int, a[1].int))
  case "shiftMonth": return try .of(CalendarMath.shiftMonth(a[0].int, a[1].int, a[2].int))
  case "addMonths": return .s(CalendarMath.addMonths(str(0), a[1].int))

  case "price": return .s(format.price(num(0), compact: a[1].bool))
  case "cash": return .s(format.cash(num(0), compact: a[1].bool))
  case "cashWhole": return .s(format.cashWhole(num(0)))
  case "shares": return .s(format.shares(num(0)))
  case "number": return .n(MoneyFormat.number(a[0].string))
  case "percent": return .s(MoneyFormat.percent(num(0)))
  case "share": return .s(MoneyFormat.share(num(0)!, num(1)!))
  case "delta": return .n(MoneyFormat.delta(num(0)!, num(1)))
  case "pct": return .n(MoneyFormat.pct(num(0)!, num(1)))
  case "dateLabel": return .s(MoneyFormat.dateLabel(str(0)))
  case "dateLabelYear": return .s(MoneyFormat.dateLabelYear(str(0)))

  case "startDate": return .s(Periods.startDate(str(0), str(1)))
  case "openingDate": return .s(Periods.openingDate(str(0), str(1), try a[2].read([String].self)))

  case "visibleAccounts":
    let list = Accounts.visibleAccounts(try first.read(), production: a[1].bool, dataset: str(2))
    return .array(list.map { .string($0.id) })
  case "balanceEditable": return .bool(Accounts.balanceEditable(try first.read()))
  case "holdingsEditable": return .bool(Accounts.holdingsEditable(try first.read(), try a[1].read()))
  case "searchAccounts":
    return .array(Accounts.searchAccounts(try first.read(), str(1)).map { .string($0.id) })
  case "lastBalanceDate": return .s(Accounts.lastBalanceDate(try first.read()))
  case "summarizeNetWorth":
    let net = Accounts.summarizeNetWorth(try first.read())
    return .object(["assets": .number(net.assets), "liabilities": .number(net.liabilities), "net": .number(net.net)])
  case "balanceHistory":
    let accounts = try first.read([SnapshotAccount].self).map { (id: $0.id, kind: $0.kind) }
    let points = History.balanceHistory(accounts, try a[1].read(), from: str(2), signed: a[3].bool)
    return .array(
      points.map {
        .object(["date": .string($0.date), "value": decimal($0.value), "missing": .number(Decimal($0.missing))])
      })

  case "spell": return .s(Summary.spell(num(0)!))
  case "greeting": return .s(Summary.greeting(a[0].int))
  case "pageTitle": return .s(Summary.pageTitle(try first.read(), a[1].int))
  case "homeSentence": return try .of(summary.homeSentence())
  case "accountsSentence":
    return try .of(
      summary.accountsSentence(
        count: first["count"].int, problems: first["problems"].int, syncedHoursAgo: first["syncedHoursAgo"].double))
  case "periodPhrase": return .s(Summary.periodPhrase(str(0), try span(a[1])))
  case "changePhrase": return .s(Summary.changePhrase(str(0), try span(a[1])))
  case "periodName": return .s(Summary.periodName(str(0)))
  case "allocationSentence":
    return try .of(summary.allocationSentence(first["name"].string.map { ($0, first["share"].double!) }))
  case "bestPeriodSentence":
    return try .of(
      summary.bestPeriodSentence(
        first["unit"].string.map { ($0, first["name"].string!, first["kept"].double!) }))
  case "investmentsSentence":
    return try .of(
      summary.investmentsSentence(
        hasAccounts: first["hasAccounts"].bool, value: first["value"].double!, change: first["change"].double,
        kind: first["kind"].string == "return" ? .return : .value, period: first["period"].string!))
  case "transactionsSentence":
    return try .of(
      summary.transactionsSentence(
        count: first["count"].int, more: first["more"].bool, out: first["out"].double!, inn: first["inn"].double!,
        pending: first["pending"].int))
  case "reportLead": return .s(Summary.reportLead(try first.read()))
  case "reportsSentence":
    return try .of(
      summary.reportsSentence(
        lead: first["lead"].string!, income: first["income"].double!, spending: first["spending"].double!,
        rate: first["rate"].double, filtered: first["filtered"].bool))
  case "monthSentence":
    return try .of(
      summary.monthSentence(
        income: first["income"].double!, expenses: first["expenses"].double!, rate: first["rate"].double))
  case "assetsSentence":
    return try .of(
      summary.assetsSentence(assets: first["assets"].double!, liabilities: first["liabilities"].double!))
  case "portfolioSentence":
    return try .of(
      summary.portfolioSentence(
        change: first["change"].double, period: first["period"].string!, span: try span(first["span"])))
  case "clock": return .s(Summary.clock(str(0)))
  case "scheduleSentence":
    return try .of(
      summary.scheduleSentence(
        enabled: first["enabled"].bool, frequency: first["frequency"].string.flatMap(SyncFrequency.init),
        every: first["every"].int, weekday: first["weekday"].int, day: first["day"].int, time: first["time"].string!))
  case "settingsSentence": return try .of(summary.settingsSentence(attention: first["attention"].int))

  case "parseLayout": return try .of(HomeLayout.parse(first.string))
  case "visibleWidgets": return try .of(try first.read(HomeLayout.self).visibleWidgets)
  case "toggleWidget":
    return try .of(try first.read(HomeLayout.self).toggling(try a[1].read()))
  // An id the app does not know cannot be written in Swift: the layout stays as it is, as in the web.
  case "moveWidget":
    let layout: HomeLayout = try first.read()
    guard let id = WidgetID(rawValue: str(1)), let target = WidgetID(rawValue: str(2)) else { return try .of(layout) }
    return try .of(layout.moving(id, onto: target))
  case "dropIndex": return .n(Double(HomeLayout.dropIndex(try first.read(), num(1)!)))
  case "moveWidgetTo":
    let layout: HomeLayout = try first.read()
    guard let id = WidgetID(rawValue: str(1)) else { return try .of(layout) }
    return try .of(layout.moving(id, to: a[2].int))
  case "nudgeWidget":
    return try .of(try first.read(HomeLayout.self).nudging(try a[1].read(), by: a[2].int))

  case "lastRange": return try .of(ReportDates.lastRange(a[0].int, try a[1].read(), str(2)))
  case "resolveSpec": return try .of(ReportDates.resolveSpec(try first.read(), str(1)))
  case "specLabel": return .s(ReportDates.specLabel(try first.read()))
  case "rangeLabel": return .s(ReportDates.rangeLabel(a[0].string, a[1].string))
  case "shortDay": return .s(ReportDates.shortDay(str(0)))
  case "parseSpec":
    if case .null = first { return try .of(DateSpec.all) }
    return try .of(try first.read(DateSpec.self))

  default:
    if let value = try answerPart2(name, a) { return value }
    Issue.record("no Swift port for \(name)")
    return .null
  }
}

private func text(_ value: JSONValue) -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys]
  return (try? String(decoding: encoder.encode(value), as: UTF8.self)) ?? "?"
}

@Test(arguments: golden.cases.keys.sorted())
func matchesTheWeb(function: String) throws {
  var failures: [String] = []
  for one in golden.cases[function]! {
    let got = try answer(function, one.in)
    if !got.matches(one.out) {
      failures.append("\(text(.array(one.in)).prefix(120)): web \(text(one.out)), app \(text(got))")
    }
  }
  #expect(failures.isEmpty, "\(failures.count) differ, first: \(failures.prefix(4).joined(separator: " | "))")
}
