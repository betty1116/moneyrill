// Mirrors src/web/lib/splits.ts: splits are handled in whole cents so the parts always add up exactly.
import Foundation

/// `date` nil means the same date as the transaction.
public struct DraftPart: Codable, Sendable, Equatable {
  public var amount: String
  public var categoryID: Int?
  public var notes: String
  public var date: String?
  public init(amount: String, categoryID: Int?, notes: String = "", date: String? = nil) {
    self.amount = amount
    self.categoryID = categoryID
    self.notes = notes
    self.date = date
  }
  enum CodingKeys: String, CodingKey {
    case amount, notes, date
    case categoryID = "category_id"
  }
}

public enum DateSpacing: String, Codable, Sendable, CaseIterable { case same, weekly, monthly }

public enum Splits {
  /// "12.5" -> 1250. Nil when the text is not an amount with at most two decimals.
  public static func parseCents(_ text: String) -> Int? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard t.wholeMatch(of: /[0-9]{1,15}(\.[0-9]{1,2})?/) != nil, let value = Double(t) else { return nil }
    return Int((value * 100 + 0.5).rounded(.down))
  }

  public static func formatCents(_ cents: Int) -> String {
    let magnitude = abs(cents)
    return "\(cents < 0 ? "-" : "")\(magnitude / 100).\(CalendarMath.pad(magnitude % 100))"
  }

  /// The transaction's amount in cents, ignoring its sign; nil if it is not a whole number of cents.
  public static func totalCents(_ amount: String) -> Int? {
    guard let value = Double(amount) else { return nil }
    let n = abs(value) * 100
    return n.isFinite && abs(n - n.rounded()) < 1e-6 ? Int(n.rounded()) : nil
  }

  public static func remainingCents(_ total: Int, _ parts: [DraftPart]) -> Int {
    total - parts.reduce(0) { $0 + (parseCents($1.amount) ?? 0) }
  }

  /// Why the split cannot be saved yet, or nil.
  public static func draftProblem(_ total: Int, _ parts: [DraftPart]) -> String? {
    if parts.count < 2 { return "A split needs at least two parts" }
    let left = remainingCents(total, parts)
    if left > 0 { return "\(formatCents(left)) left to assign" }
    if left < 0 { return "\(formatCents(-left)) too much" }
    if parts.contains(where: { (parseCents($0.amount) ?? 0) == 0 }) { return "Every part needs an amount" }
    return nil
  }

  /// The parts for PUT /transactions/:id/splits: amounts take the transaction's sign.
  public static func splitBody(_ amount: String, _ parts: [DraftPart]) -> [SplitPart] {
    let sign = (Double(amount) ?? 0) < 0 ? "-" : ""
    return parts.map {
      SplitPart(
        amount: sign + formatCents(parseCents($0.amount) ?? 0), categoryID: $0.categoryID, notes: $0.notes,
        date: $0.date.flatMap { Day($0) })
    }
  }

  /// Cents for n equal shares; leftover cents go one each to the first parts.
  public static func evenShares(_ total: Int, _ n: Int) -> [Int] {
    let base = Int((Double(total) / Double(n)).rounded(.down))
    let extra = total - base * n
    return (0..<n).map { base + ($0 < extra ? 1 : 0) }
  }

  /// Dates for n parts; the first always keeps the transaction's own date (nil).
  public static func spreadDates(_ start: String, _ n: Int, _ spacing: DateSpacing) -> [String?] {
    (0..<n).map { i in
      if i == 0 || spacing == .same { return nil }
      return spacing == .weekly ? CalendarMath.addDays(start, 7 * i) : CalendarMath.addMonths(start, i)
    }
  }
}
