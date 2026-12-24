// Mirrors src/web/lib/calendar.ts: calendar maths on plain "YYYY-MM-DD" strings, so no time zone can shift a day.
import Foundation

public struct DateParts: Codable, Sendable, Equatable {
  public let y: Int
  public let m: Int
  public let d: Int
}

public struct YearMonth: Codable, Sendable, Equatable {
  public let y: Int
  public let m: Int
}

public struct GridDay: Codable, Sendable, Equatable {
  public let iso: String
  public let day: Int
  public let inMonth: Bool
}

public enum CalendarMath {
  static let monthNames = [
    "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November",
    "December",
  ]

  /// Days since 1970-01-01. `m` must be 1...12; `d` may run past either end of the month, like JavaScript's Date.
  static func dayNumber(_ y: Int, _ m: Int, _ d: Int) -> Int {
    let year = m <= 2 ? y - 1 : y
    let era = (year >= 0 ? year : year - 399) / 400
    let yearOfEra = year - era * 400
    let dayOfYear = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1
    let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
    return era * 146097 + dayOfEra - 719468
  }

  static func parts(ofDayNumber number: Int) -> DateParts {
    let z = number + 719468
    let era = (z >= 0 ? z : z - 146096) / 146097
    let dayOfEra = z - era * 146097
    let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146096) / 365
    let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
    let mp = (5 * dayOfYear + 2) / 153
    let m = mp < 10 ? mp + 3 : mp - 9
    return DateParts(y: yearOfEra + era * 400 + (m <= 2 ? 1 : 0), m: m, d: dayOfYear - (153 * mp + 2) / 5 + 1)
  }

  /// 0 = Sunday.
  static func weekday(_ number: Int) -> Int { ((number + 4) % 7 + 7) % 7 }

  static func daysInMonth(_ y: Int, _ m: Int) -> Int {
    let next = shiftMonth(y, m, 1)
    return dayNumber(next.y, next.m, 1) - dayNumber(y, m, 1)
  }

  public static func pad(_ n: Int) -> String { n < 10 && n >= 0 ? "0\(n)" : "\(n)" }

  public static func toIso(_ y: Int, _ m: Int, _ d: Int) -> String { "\(y)-\(pad(m))-\(pad(d))" }

  public static func parseIso(_ text: String) -> DateParts? {
    // By hand: a regular expression here costs most of the page model's time.
    var numbers = [0, 0, 0]
    var field = 0
    var index = 0
    for byte in text.utf8 {
      if index == 4 || index == 7 {
        guard byte == UInt8(ascii: "-") else { return nil }
        field += 1
      } else {
        guard index < 10, byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") else { return nil }
        numbers[field] = numbers[field] * 10 + Int(byte - UInt8(ascii: "0"))
      }
      index += 1
    }
    guard index == 10 else { return nil }
    let (y, m, d) = (numbers[0], numbers[1], numbers[2])
    guard (1...12).contains(m), d >= 1, d <= daysInMonth(y, m) else { return nil }
    return DateParts(y: y, m: m, d: d)
  }

  /// The local date, as the browser's clock gives it.
  public static func todayIso(now: Date = Date(), timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let c = calendar.dateComponents([.year, .month, .day], from: now)
    return toIso(c.year!, c.month!, c.day!)
  }

  static func iso(_ number: Int) -> String {
    let p = parts(ofDayNumber: number)
    return toIso(p.y, p.m, p.d)
  }

  /// Requires a valid day, as the web's version does.
  static func dayNumber(_ iso: String) -> Int {
    let p = parseIso(iso)!
    return dayNumber(p.y, p.m, p.d)
  }

  public static func addDays(_ iso: String, _ days: Int) -> String { self.iso(dayNumber(iso) + days) }

  public static func monthTitle(_ y: Int, _ m: Int) -> String { "\(monthNames[m - 1]) \(y)" }

  /// "January 5, 2026"
  public static func dayLabel(_ iso: String) -> String {
    let p = parseIso(iso)!
    return "\(monthNames[p.m - 1]) \(p.d), \(p.y)"
  }

  /// The weeks (Sunday first) shown for a month, including the neighbouring months' days.
  public static func monthGrid(_ y: Int, _ m: Int) -> [[GridDay]] {
    let first = weekday(dayNumber(y, m, 1))
    let start = dayNumber(y, m, 1) - first
    let weeks = (first + daysInMonth(y, m) + 6) / 7
    return (0..<weeks).map { week in
      (0..<7).map { day in
        let p = parts(ofDayNumber: start + week * 7 + day)
        return GridDay(iso: toIso(p.y, p.m, p.d), day: p.d, inMonth: p.m == m)
      }
    }
  }

  public static func shiftMonth(_ y: Int, _ m: Int, _ by: Int) -> YearMonth {
    let total = y * 12 + (m - 1) + by
    let year = Int((Double(total) / 12).rounded(.down))
    return YearMonth(y: year, m: total % 12 + 1)
  }

  /// The same day-of-month some months later, or the month's last day when it has no such day.
  public static func addMonths(_ iso: String, _ months: Int) -> String {
    let p = parseIso(iso)!
    let to = shiftMonth(p.y, p.m, months)
    return toIso(to.y, to.m, min(p.d, daysInMonth(to.y, to.m)))
  }
}
