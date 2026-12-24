// Mirrors src/web/lib/reportDates.ts: what the owner picked in the Date control, and the days it stands for.

public enum DateUnit: String, Codable, Sendable, CaseIterable {
  case day, week, month, quarter, year

  /// Largest N per unit, so a typo cannot reach before the 1900s.
  public var maxN: Int {
    switch self {
    case .day: 36500
    case .week: 5200
    case .month: 1200
    case .quarter: 400
    case .year: 100
    }
  }
}

public enum DatePreset: String, Codable, Sendable, CaseIterable {
  case last7, last30, thisMonth, lastMonth, thisYear, lastYear

  public var label: String {
    switch self {
    case .last7: "Last 7 days"
    case .last30: "Last 30 days"
    case .thisMonth: "This month"
    case .lastMonth: "Last month"
    case .thisYear: "This year"
    case .lastYear: "Last year"
    }
  }
}

/// Codable in the web's shape: {"mode": "last", "n": 3, "unit": "week"}.
public enum DateSpec: Codable, Sendable, Hashable {
  case all
  case preset(DatePreset)
  case last(n: Int, unit: DateUnit)
  case range(from: String, to: String)

  /// What Reports opens on when nothing names a range.
  public static let `default` = DateSpec.preset(.thisYear)
  public static let thisMonth = DateSpec.preset(.thisMonth)

  private enum Keys: String, CodingKey { case mode, id, n, unit, from, to }

  public init(from decoder: any Decoder) throws {
    // Like parseSpec: anything that is not a spec of this module reads as all time.
    guard let c = try? decoder.container(keyedBy: Keys.self), let mode = try? c.decode(String.self, forKey: .mode) else {
      self = .all
      return
    }
    switch mode {
    case "preset":
      self = (try? c.decode(DatePreset.self, forKey: .id)).map(DateSpec.preset) ?? .all
    case "last":
      if let n = try? c.decode(Int.self, forKey: .n), let unit = try? c.decode(DateUnit.self, forKey: .unit),
        n >= 1, n <= unit.maxN
      {
        self = .last(n: n, unit: unit)
      } else {
        self = .all
      }
    case "range":
      if let from = try? c.decode(String.self, forKey: .from), let to = try? c.decode(String.self, forKey: .to),
        CalendarMath.parseIso(from) != nil, CalendarMath.parseIso(to) != nil, from <= to
      {
        self = .range(from: from, to: to)
      } else {
        self = .all
      }
    default: self = .all
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch self {
    case .all: try c.encode("all", forKey: .mode)
    case .preset(let id):
      try c.encode("preset", forKey: .mode)
      try c.encode(id, forKey: .id)
    case .last(let n, let unit):
      try c.encode("last", forKey: .mode)
      try c.encode(n, forKey: .n)
      try c.encode(unit, forKey: .unit)
    case .range(let from, let to):
      try c.encode("range", forKey: .mode)
      try c.encode(from, forKey: .from)
      try c.encode(to, forKey: .to)
    }
  }
}

public struct DateBounds: Codable, Sendable, Equatable {
  public var from: String?
  public var to: String?
}

public enum ReportDates {
  /// The last N days, weeks, months, quarters or years up to and including `today`.
  public static func lastRange(_ n: Int, _ unit: DateUnit, _ today: String) -> DateBounds {
    let from =
      switch unit {
      case .day: CalendarMath.addDays(today, -(n - 1))
      case .week: CalendarMath.addDays(today, -(7 * n - 1))
      case .month: CalendarMath.addDays(CalendarMath.addMonths(today, -n), 1)
      case .quarter: CalendarMath.addDays(CalendarMath.addMonths(today, -n * 3), 1)
      case .year: CalendarMath.addDays(CalendarMath.addMonths(today, -n * 12), 1)
      }
    return DateBounds(from: from, to: today)
  }

  /// The first and last day a spec stands for; no bounds at all means all time.
  public static func resolveSpec(_ spec: DateSpec, _ today: String) -> DateBounds {
    switch spec {
    case .all: return DateBounds()
    case .range(let from, let to): return DateBounds(from: from, to: to)
    case .last(let n, let unit): return lastRange(n, unit, today)
    case .preset(let preset):
      let t = CalendarMath.parseIso(today)!
      let firstOfMonth = CalendarMath.toIso(t.y, t.m, 1)
      switch preset {
      case .last7: return lastRange(7, .day, today)
      case .last30: return lastRange(30, .day, today)
      case .thisMonth: return DateBounds(from: firstOfMonth, to: today)
      case .lastMonth:
        return DateBounds(
          from: CalendarMath.addMonths(firstOfMonth, -1), to: CalendarMath.addDays(firstOfMonth, -1))
      case .thisYear: return DateBounds(from: CalendarMath.toIso(t.y, 1, 1), to: today)
      case .lastYear:
        return DateBounds(from: CalendarMath.toIso(t.y - 1, 1, 1), to: CalendarMath.toIso(t.y - 1, 12, 31))
      }
    }
  }

  public static func specLabel(_ spec: DateSpec) -> String {
    switch spec {
    case .all: "All time"
    case .preset(let preset): preset.label
    case .last(let n, let unit): "Last \(n) \(unit.rawValue)\(n == 1 ? "" : "s")"
    case .range(let from, let to): rangeLabel(from, to)
    }
  }

  public static func rangeLabel(_ from: String?, _ to: String?) -> String {
    switch (from, to) {
    case (let from?, let to?): "\(shortDay(from)) – \(shortDay(to))"
    case (let from?, nil): "From \(shortDay(from))"
    case (nil, let to?): "Until \(shortDay(to))"
    default: "All time"
    }
  }

  /// "Jan 5, 2026"
  public static func shortDay(_ iso: String) -> String { MoneyFormat.dateLabelYear(iso) }
}
