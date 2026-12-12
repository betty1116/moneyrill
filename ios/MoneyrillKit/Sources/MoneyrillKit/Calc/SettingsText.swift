// The words and checks behind the settings pages, from src/components/SettingsPages.tsx and friends.
import Foundation

public enum SettingsText {
  public static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
  public static let hourSteps = [1, 2, 3, 4, 6, 8, 12]

  public static func frequencyLabel(_ frequency: SyncFrequency) -> String {
    switch frequency {
    case .hours: "Every few hours"
    case .days, .unknown: "Every day or every few days"
    case .weekly: "Every week"
    case .monthly: "Every month"
    }
  }

  /// The form for a saved schedule. A deployment's own schedule opens as "every day".
  public static func form(_ saved: SyncSchedule) -> ScheduleSettings {
    ScheduleSettings(
      enabled: saved.enabled, frequency: saved.frequency ?? .days, every: saved.every, weekday: saved.weekday,
      day: saved.day, time: saved.time, timezone: saved.timezone)
  }

  public static func changed(_ form: ScheduleSettings, from saved: SyncSchedule) -> Bool {
    saved.frequency == nil || form != self.form(saved)
  }

  /// "13:05" as hours and minutes, and back.
  public static func clockParts(_ time: String) -> (hour: Int, minute: Int) {
    let parts = time.split(separator: ":").compactMap { Int($0) }
    return parts.count >= 2 ? (parts[0], parts[1]) : (0, 0)
  }

  public static func clockText(hour: Int, minute: Int) -> String {
    "\(CalendarMath.pad(hour)):\(CalendarMath.pad(minute))"
  }

  public static func ago(_ iso: String, now: Date = Date()) -> String {
    let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    guard let then = try? Date(iso, strategy: style) else { return "" }
    let days = Int((now.timeIntervalSince(then) / 86400).rounded(.down))
    return days < 1 ? "today" : days == 1 ? "yesterday" : "\(days) days ago"
  }

  public static func ruleApplied(_ rule: Rule, now: Date = Date()) -> String {
    guard let at = rule.lastAppliedAt, let count = rule.lastAppliedCount else {
      return "Not applied to existing transactions"
    }
    return "\(count) transaction\(count == 1 ? "" : "s") updated · \(ago(at, now: now))"
  }

  public static func deleteCategory(_ category: Category) -> String {
    "Delete \"\(category.name)\"? \(category.transactionCount) transactions will go back to their automatic category."
  }

  public static func monarchDone(_ applied: MonarchSummary.Applied) -> String {
    "Added \(applied.imported) transactions, filled in \(applied.merged) from Monarch"
      + (applied.categoriesCreated > 0 ? ", created \(applied.categoriesCreated) categories" : "") + "."
  }

  /// What a Monarch dry run found, a line each.
  public static func monarchLines(_ summary: MonarchSummary) -> [String] {
    let t = summary.totals
    var lines = [
      "\(t.toImport) older transactions would be added",
      "\(t.toMerge) Plaid transactions would get Monarch's category or notes",
    ]
    if t.keptYours > 0 {
      lines.append("\(t.keptYours) match Plaid transactions that already have your own category and notes (left alone)")
    }
    if t.alreadyImported > 0 { lines.append("\(t.alreadyImported) were imported before") }
    if t.leftOut > 0 {
      lines.append("\(t.leftOut) fall inside Plaid's history without a match and are left out, to avoid duplicates")
    }
    if t.notBankOrCard > 0 {
      lines.append("\(t.notBankOrCard) are for accounts that are not bank or card accounts here (skipped)")
    }
    if summary.futureRows > 0 { lines.append("\(summary.futureRows) are dated in the future (skipped)") }
    if summary.unreadableRows > 0 {
      let numbers = summary.unreadableLines.map(String.init).joined(separator: ", ")
      let more = summary.unreadableRows > summary.unreadableLines.count ? ", …" : ""
      lines.append("\(summary.unreadableRows) could not be read (lines \(numbers)\(more))")
    }
    return lines
  }
}

/// What a chosen JSON archive holds, checked before anything is sent. The server validates it again.
public struct ArchivePreview: Sendable, Equatable {
  public static let maxBytes = 12 * 1024 * 1024

  public let accounts: Int
  public let balances: Int
  public let holdings: Int

  public struct Invalid: LocalizedError, Equatable {
    public let errorDescription: String?
    public init(errorDescription: String?) { self.errorDescription = errorDescription }
  }

  public static func read(_ data: Data) throws -> ArchivePreview {
    if data.count > maxBytes { throw Invalid(errorDescription: "File is too large") }
    guard
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      (json["version"] as? NSNumber)?.intValue == 1,
      let tables = json["tables"] as? [String: Any],
      let accounts = tables["accounts"] as? [Any]
    else { throw Invalid(errorDescription: "Invalid Moneyrill archive") }
    let count = { (name: String) in (tables[name] as? [Any])?.count ?? 0 }
    return ArchivePreview(
      accounts: accounts.count, balances: count("balance_snapshots"), holdings: count("holding_snapshots"))
  }

  public var sentence: String {
    "\(accounts) accounts · \(balances) balance snapshots · \(holdings) holdings snapshots"
  }
}
