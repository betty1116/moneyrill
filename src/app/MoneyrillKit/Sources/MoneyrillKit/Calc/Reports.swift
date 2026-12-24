// Mirrors src/web/lib/reports.ts (the CSV download itself is a share sheet in the app).
import Foundation

public struct LegendItem: Codable, Sendable, Equatable, Identifiable {
  public let key: String
  public let label: String
  public let amount: String
  public let share: Double
  public let color: String
  public var id: String { key }
  public let categoryID: Int?

  enum CodingKeys: String, CodingKey {
    case key, label, amount, share, color
    case categoryID = "id"
  }
}

public struct ReportChartRow: Codable, Sendable, Equatable {
  public let start: String
  public let end: String
  public let label: String
  public let income: Double
  public let expenses: Double
  public let net: Double
  public let solid: Double?
  public let dashed: Double?
  public let partial: Bool
}

public struct HistoryRow: Codable, Sendable, Equatable {
  public let start: String
  public let end: String
  public let label: String
  public let value: String
  public let amount: Double
  public let partial: Bool
}

public struct PeriodBounds: Codable, Sendable, Equatable {
  public let start: String
  public let end: String
}

public enum Reports {
  /// Theme names of the twelve slice colours.
  public static let sliceColors = (1...12).map { "var(--cat-\($0))" }

  /// The donut and legend: the biggest categories, then the rest as one "Everything else".
  public static func legend(_ slices: [ReportSlice], top: Int = 11) -> (items: [LegendItem], all: [LegendItem]) {
    let items = slices.filter { $0.amount.value > 0 }.enumerated().map { i, s in
      LegendItem(
        key: String(s.category.id),
        label: "\(s.category.emoji ?? "null") \(s.category.name)".trimmingCharacters(in: .whitespacesAndNewlines),
        amount: s.amount.value.fixed2, share: s.share, color: sliceColors[i % sliceColors.count],
        categoryID: s.category.id)
    }
    if items.count <= top + 1 { return (items, items) }
    let rest = items.dropFirst(top)
    let sum = rest.reduce(Decimal(0)) { $0 + (Decimal(string: $1.amount) ?? 0) }
    let share = (rest.reduce(0.0) { $0 + $1.share } * 10 + 0.5).rounded(.down) / 10
    let other = LegendItem(
      key: "rest", label: "Everything else", amount: sum.fixed2, share: share, color: "var(--muted)",
      categoryID: nil)
    return (Array(items.prefix(top)) + [other], items)
  }

  private static func monthName(_ iso: String) -> String {
    CalendarMath.monthNames[CalendarMath.parseIso(iso)!.m - 1]
  }

  /// "Oct ’25" on the axis, "Oct 2025" when `long` (menus).
  public static func periodLabel(_ start: String, _ interval: String, long: Bool) -> String {
    let year = String(start.prefix(4))
    if interval == "year" { return year }
    let short = long ? year : "’" + year.dropFirst(2)
    if interval == "quarter" { return "Q\((CalendarMath.parseIso(start)!.m - 1) / 3 + 1) \(short)" }
    return "\(monthName(start).prefix(3)) \(short)"
  }

  /// "September 2026", "Q3 2026" or "2026".
  public static func periodTitle(_ start: String, _ interval: String) -> String {
    interval != "month"
      ? periodLabel(start, interval, long: true) : "\(monthName(start)) \(start.prefix(4))"
  }

  /// The month, quarter or year holding `today`.
  public static func periodOf(_ today: String, _ interval: String) -> PeriodBounds {
    let t = CalendarMath.parseIso(today)!
    let months = interval == "year" ? 12 : interval == "quarter" ? 3 : 1
    let first = interval == "year" ? 1 : interval == "quarter" ? t.m - ((t.m - 1) % 3) : t.m
    let start = CalendarMath.toIso(t.y, first, 1)
    return PeriodBounds(start: start, end: CalendarMath.addDays(CalendarMath.addMonths(start, months), -1))
  }

  /// Income up, expenses down, and the net line (dashed across unfinished periods).
  public static func chartRows(_ series: [ReportPeriod], _ interval: String) -> [ReportChartRow] {
    series.enumerated().map { i, p in
      let net = p.net.double
      let nextPartial = i + 1 < series.count && series[i + 1].partial
      return ReportChartRow(
        start: p.start.iso, end: p.end.iso, label: periodLabel(p.start.iso, interval, long: false),
        income: p.income.double, expenses: -p.expenses.double, net: net, solid: p.partial ? nil : net,
        dashed: p.partial || nextPartial ? net : nil, partial: p.partial)
    }
  }

  /// One category's bars: its income or its spending per period.
  public static func historyRows(_ series: [ReportPeriod], _ type: CategoryType, _ interval: String) -> [HistoryRow] {
    series.map { p in
      let value = type == .income ? p.income : p.expenses
      return HistoryRow(
        start: p.start.iso, end: p.end.iso, label: periodLabel(p.start.iso, interval, long: false),
        value: value.value.fixed2, amount: value.double, partial: p.partial)
    }
  }

  private static func csvCell(_ value: String?) -> String {
    var s = value ?? ""
    // A cell that starts like a formula would run in a spreadsheet.
    if let first = s.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first),
      s.wholeMatch(of: /\s*[+\-]?(Infinity|(\d+(\.\d*)?|\.\d+)([eE][+\-]?\d+)?)\s*/) == nil
    {
      s = "'" + s
    }
    let special = s.unicodeScalars.contains { "\",\n\r".unicodeScalars.contains($0) }
    return special ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
  }

  public static func toCsv(_ header: [String], _ rows: [[String?]]) -> String {
    ([header.map(Optional.some)] + rows).map { $0.map(csvCell).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
  }

  /// The typical amount per period for the history chart's dashed line.
  public static func averageOf(_ rows: [(value: String, partial: Bool)]) -> Double? {
    let done = rows.filter { !$0.partial }
    let used = done.isEmpty ? rows : done
    if used.isEmpty { return nil }
    let sum = used.reduce(Decimal(0)) { $0 + (Decimal(string: $1.value) ?? 0) }
    return rounded2(sum / Decimal(used.count)).double
  }
}

extension Decimal {
  /// decimal.js toFixed(2)
  var fixed2: String {
    let value = rounded2(self)
    var text = abs(value).description
    if !text.contains(".") { text += "." }
    let decimals = text.distance(from: text.firstIndex(of: ".")!, to: text.endIndex) - 1
    text += String(repeating: "0", count: max(0, 2 - decimals))
    return (self < 0 ? "-" : "") + text
  }
}
