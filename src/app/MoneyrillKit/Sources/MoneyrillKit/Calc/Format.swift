// Mirrors src/web/lib/format.ts. Always en_US and US dollars, whatever the phone's region, and halves round away from zero
// as Intl.NumberFormat does. Private mode is a value passed in (not a global) so that views update when it changes.
import Foundation

public struct MoneyFormat: Sendable, Equatable {
  public static let mask = "••••••"
  public var isPrivate: Bool

  public init(isPrivate: Bool = false) { self.isPrivate = isPrivate }

  // MARK: Amounts

  /// Plain dollars. Use directly only for public figures such as a security's price.
  public func price(_ v: Double?, compact: Bool = false) -> String {
    guard let v, v.isFinite else { return "—" }
    return compact ? Self.compactDollars(v) : Self.dollars(NSNumber(value: v), fraction: 2)
  }

  /// Your own money: masked in private mode.
  public func cash(_ v: Double?, compact: Bool = false) -> String {
    guard let v, v.isFinite else { return "—" }
    return isPrivate ? Self.mask : price(v, compact: compact)
  }

  /// A mark on a chart's scale. Marks are round numbers, so this keeps the decimals they need: two marks close
  /// together on a large balance never read the same ("$9.95M" and "$10M"). Nothing in private mode.
  public func axis(_ v: Double) -> String { isPrivate || !v.isFinite ? "" : Self.compactDollars(v, digits: 3) }

  /// An exact amount from the API.
  public func cash(_ v: Decimal?) -> String {
    guard let v else { return "—" }
    return isPrivate ? Self.mask : Self.dollars(v as NSDecimalNumber, fraction: 2)
  }

  /// Whole dollars, for a figure inside a sentence ("$80,940"); masked like cash.
  public func cashWhole(_ v: Double?) -> String {
    guard let v, v.isFinite else { return "—" }
    return isPrivate ? Self.mask : Self.dollars(NSNumber(value: v), fraction: 0)
  }

  /// Share counts (or any quantity you hold): masked in private mode.
  public func shares(_ v: Double?) -> String {
    guard let v, v.isFinite else { return "—" }
    if isPrivate { return Self.mask }
    let formatter = Self.formatter(.decimal)
    formatter.maximumFractionDigits = 5
    return formatter.string(from: NSNumber(value: v))!
  }

  private static func formatter(_ style: NumberFormatter.Style) -> NumberFormatter {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en_US")
    formatter.numberStyle = style
    formatter.roundingMode = .halfUp
    return formatter
  }

  private static func dollars(_ v: NSNumber, fraction: Int) -> String {
    let formatter = formatter(.currency)
    formatter.currencyCode = "USD"
    formatter.minimumFractionDigits = fraction
    formatter.maximumFractionDigits = fraction
    return formatter.string(from: v)!
  }

  /// "$1.3M": Intl's compact notation with at most one decimal.
  private static func compactDollars(_ v: Double, digits: Int = 1) -> String {
    let suffixes = ["", "K", "M", "B", "T"]
    // The number's shortest decimal form, which is what Intl rounds.
    var scaled = Decimal(string: "\(abs(v))", locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(abs(v))
    var tier = 0
    while tier < suffixes.count - 1 && scaled >= 1000 {
      scaled /= 1000
      tier += 1
    }
    var rounded = Decimal()
    NSDecimalRound(&rounded, &scaled, digits, .plain)
    if rounded >= 1000 && tier < suffixes.count - 1 {
      rounded /= 1000
      tier += 1
    }
    let formatter = formatter(.decimal)
    formatter.maximumFractionDigits = digits
    let sign = v.sign == .minus && v != 0 ? "-" : ""
    return "\(sign)$\(formatter.string(from: rounded as NSDecimalNumber)!)\(suffixes[tier])"
  }

  // MARK: Percentages (never masked)

  /// JavaScript's toFixed: rounds the exact binary value, a true tie going away from zero.
  public static func toFixed(_ v: Double, _ digits: Int) -> String {
    // 60 decimals print a double of everyday size exactly.
    let exact = String(format: "%.60f", abs(v))
    let point = exact.firstIndex(of: ".")!
    let keep = exact[..<point] + exact[exact.index(after: point)...].prefix(digits)
    let next = exact[exact.index(after: point)...].dropFirst(digits).first!
    var all = keep.map { $0.wholeNumberValue! }
    if next.wholeNumberValue! >= 5 {
      var i = all.count - 1
      while i >= 0 && all[i] == 9 {
        all[i] = 0
        i -= 1
      }
      if i < 0 { all.insert(1, at: 0) } else { all[i] += 1 }
    }
    var text = all.map(String.init).joined()
    if digits > 0 { text.insert(".", at: text.index(text.endIndex, offsetBy: -digits)) }
    return (v < 0 ? "-" : "") + text
  }

  public static func percent(_ v: Double?) -> String {
    guard let v, v.isFinite else { return "—" }
    return "\(v >= 0 ? "+" : "")\(toFixed(v, 2))%"
  }

  /// A part's share of a whole as "35.9%"; unavailable when the whole is not positive.
  public static func share(_ part: Double, _ whole: Double) -> String {
    whole > 0 && part.isFinite ? "\(toFixed(part / whole * 100, 1))%" : "—"
  }

  public static func delta(_ end: Double, _ start: Double?) -> Double? { start.map { end - $0 } }

  /// Percent change; unavailable when the baseline is zero, negative or unknown.
  public static func pct(_ end: Double, _ start: Double?) -> Double? {
    guard let start, start > 0 else { return nil }
    return (end / start - 1) * 100
  }

  public static func number(_ v: String?) -> Double? { v.flatMap(Double.init) }

  // MARK: Dates

  /// "Jan 9"
  public static func dateLabel(_ iso: String) -> String {
    let p = CalendarMath.parseIso(iso)!
    return "\(CalendarMath.monthNames[p.m - 1].prefix(3)) \(p.d)"
  }

  /// With the year ("Jan 9, 2026"), for chart tooltips: a long history crosses years.
  public static func dateLabelYear(_ iso: String) -> String { "\(dateLabel(iso)), \(CalendarMath.parseIso(iso)!.y)" }
}
