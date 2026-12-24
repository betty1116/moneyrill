// Mirrors src/web/lib/spendingCompare.ts: money out so far in one period against another, as running totals.
import Foundation

public struct ComparisonPlan: Codable, Sendable, Equatable {
  public let from: String
  public let to: String
  public let interval: String
}

public struct SpendPoint: Codable, Sendable, Equatable {
  public let start: String
  public let expenses: String
  public init(start: String, expenses: String) {
    self.start = start
    self.expenses = expenses
  }
}

public struct CompareRow: Sendable, Equatable {
  public let label: String
  public let current: Decimal?
  public let previous: Decimal?
}

public struct Comparison: Sendable, Equatable {
  public let rows: [CompareRow]
  public let currentLabel: String
  public let previousLabel: String
  public let current: Decimal
  public let previousSoFar: Decimal
  public let any: Bool
}

public enum SpendingCompare {
  /// The months that make up the "average month".
  public static let averageMonths = 12

  public static func comparisonPlan(_ mode: CompareMode, _ today: String) -> ComparisonPlan {
    let t = CalendarMath.parseIso(today)!
    if mode == .week {
      return .init(from: CalendarMath.addDays(weekStart(today), -7), to: today, interval: "day")
    }
    if mode == .year { return .init(from: CalendarMath.toIso(t.y - 1, 1, 1), to: today, interval: "month") }
    let back =
      mode == .month
      ? CalendarMath.shiftMonth(t.y, t.m, -1)
      : mode == .monthYear ? YearMonth(y: t.y - 1, m: t.m) : CalendarMath.shiftMonth(t.y, t.m, -averageMonths)
    return .init(from: CalendarMath.toIso(back.y, back.m, 1), to: today, interval: "day")
  }

  /// The Sunday that starts the week containing `iso`.
  public static func weekStart(_ iso: String) -> String {
    CalendarMath.addDays(iso, -CalendarMath.weekday(CalendarMath.dayNumber(iso)))
  }

  private static func running(_ amounts: [Decimal], _ count: Int) -> [Decimal?] {
    var sum: Decimal = 0
    return amounts.enumerated().map { i, a in
      guard i < count else { return nil }
      sum += a
      return sum
    }
  }

  public static func buildComparison(_ mode: CompareMode, _ today: String, _ series: [SpendPoint]) -> Comparison {
    var spent: [String: Decimal] = [:]
    for p in series { spent[p.start] = Decimal(string: p.expenses) ?? 0 }
    func on(_ iso: String) -> Decimal { spent[iso] ?? 0 }
    let t = CalendarMath.parseIso(today)!
    let labels: [String]
    let cur: [Decimal]
    let curCount: Int
    var prev: [Decimal?]
    let currentLabel: String
    let previousLabel: String
    switch mode {
    case .week:
      let start = weekStart(today)
      let before = CalendarMath.addDays(start, -7)
      labels = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
      cur = (0..<7).map { on(CalendarMath.addDays(start, $0)) }
      curCount = CalendarMath.weekday(CalendarMath.dayNumber(today)) + 1
      prev = running((0..<7).map { on(CalendarMath.addDays(before, $0)) }, 7)
      (currentLabel, previousLabel) = ("This week", "Last week")
    case .year:
      labels = CalendarMath.monthNames.map { String($0.prefix(3)) }
      cur = (1...12).map { on(CalendarMath.toIso(t.y, $0, 1)) }
      curCount = t.m
      prev = running((1...12).map { on(CalendarMath.toIso(t.y - 1, $0, 1)) }, 12)
      (currentLabel, previousLabel) = (String(t.y), String(t.y - 1))
    default:
      let length = CalendarMath.daysInMonth(t.y, t.m)
      func monthDays(_ y: Int, _ m: Int) -> [Decimal] {
        (1...CalendarMath.daysInMonth(y, m)).map { on(CalendarMath.toIso(y, m, $0)) }
      }
      let other = mode == .month ? CalendarMath.shiftMonth(t.y, t.m, -1) : YearMonth(y: t.y - 1, m: t.m)
      let previousSlots: [Decimal?]
      if mode == .average {
        // Only months from the first one with spending count.
        let all = (0..<averageMonths).map { i -> [Decimal] in
          let month = CalendarMath.shiftMonth(t.y, t.m, -averageMonths + i)
          return monthDays(month.y, month.m)
        }
        let began = all.firstIndex { $0.contains { $0 != 0 } } ?? all.count
        let months = all[began...].map { running($0, $0.count) }
        previousSlots = (0..<31).map { d in
          let have = months.compactMap { d < $0.count ? $0[d] : nil }
          return have.isEmpty ? nil : have.reduce(0, +) / Decimal(have.count)
        }
        previousLabel = "Average month"
      } else {
        let days = monthDays(other.y, other.m)
        previousSlots = running(days, days.count)
        let name = CalendarMath.monthNames[other.m - 1]
        previousLabel = mode == .month ? name : "\(name) \(other.y)"
      }
      let slots = max(length, mode == .average ? 28 : CalendarMath.daysInMonth(other.y, other.m))
      labels = (1...slots).map { "Day \($0)" }
      cur = (1...slots).map { $0 <= length ? on(CalendarMath.toIso(t.y, t.m, $0)) : 0 }
      curCount = t.d
      prev = Array(previousSlots.prefix(slots))
      prev += Array(repeating: nil, count: max(0, slots - prev.count))
      currentLabel = "This month"
    }
    let now = running(cur, curCount)
    let rows = labels.indices.map { i in
      CompareRow(label: labels[i], current: now[i].map(rounded2), previous: prev[i].map(rounded2))
    }
    let current = (curCount >= 1 && curCount <= now.count ? now[curCount - 1] : nil) ?? 0
    let previousSoFar = (curCount >= 1 && curCount <= prev.count ? prev[curCount - 1] : nil) ?? 0
    let any = series.contains { (Decimal(string: $0.expenses) ?? 0) != 0 }
    return Comparison(
      rows: rows, currentLabel: currentLabel, previousLabel: previousLabel, current: current,
      previousSoFar: previousSoFar, any: any)
  }
}
