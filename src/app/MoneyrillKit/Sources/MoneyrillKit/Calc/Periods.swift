// Mirrors src/web/lib/periods.ts.

public enum Periods {
  public static let all = ["1M", "2M", "3M", "6M", "YTD", "1Y", "ALL"]
  /// Home's own range: a From and To picked in the hero; the dates live next to the period, not in it.
  public static let custom = "CUSTOM"
  /// Short ranges and a custom range open on the last snapshot on or before their first day.
  private static let openOnSnapshot: Set<String> = ["1W", custom]
  private static let months = ["1M": 1, "2M": 2, "3M": 3, "6M": 6, "1Y": 12]

  public static func startDate(_ end: String, _ period: String) -> String {
    let p = CalendarMath.parseIso(end)!
    if period == "ALL" { return "1900-01-01" }
    if period == "YTD" { return "\(p.y)-01-01" }
    if period == "1W" { return CalendarMath.addDays(end, -7) }
    let to = CalendarMath.shiftMonth(p.y, p.m, -(months[period] ?? 1))
    // Like setUTCMonth, a day the month does not have runs on into the next one (March 31 less a month is March 3).
    return CalendarMath.iso(CalendarMath.dayNumber(to.y, to.m, p.d))
  }

  /// The day a period's chart opens on, given every day there is a snapshot for (any order).
  public static func openingDate(_ start: String, _ period: String, _ dates: some Sequence<String>) -> String {
    if !openOnSnapshot.contains(period) { return start }
    var best = ""
    for d in dates where d <= start && d > best { best = d }
    return best.isEmpty ? start : best
  }
}
