// Mirrors src/web/lib/summary.ts: the one plain sentence under each page's title. Each function returns parts rather than
// a string, so the page can give figures their own style: `money` is an amount (masked in private mode), `figure` a
// highlighted number, `warn` something that needs a look.

public struct SentencePart: Codable, Sendable, Hashable {
  public enum Style: String, Codable, Sendable { case money, figure, warn }
  public let text: String
  public var style: Style?
  /// A highlighted fall ("down 0.34%"), shown in the colour of a loss. The web highlights both the same way.
  public var isFall: Bool { style == .figure && text.hasPrefix("down ") }
}
public typealias Sentence = [SentencePart]

public enum Tab: String, Codable, Sendable, CaseIterable {
  case home = "Home", accounts = "Accounts", investments = "Investments", transactions = "Transactions"
  case reports = "Reports", settings = "Settings"
}

/// The days a change runs over: `early` when a short range had to open on an earlier snapshot.
public struct Span: Codable, Sendable, Hashable {
  public let from: String
  public let to: String
  public let early: Bool
  public init(from: String, to: String, early: Bool) {
    self.from = from
    self.to = to
    self.early = early
  }
}

public struct Summary: Sendable {
  public var format: MoneyFormat
  public init(format: MoneyFormat = MoneyFormat()) { self.format = format }

  private func text(_ t: String) -> SentencePart { .init(text: t) }
  private func money(_ v: Double) -> SentencePart { .init(text: format.cashWhole(v), style: .money) }
  private func figure(_ t: String) -> SentencePart { .init(text: t, style: .figure) }
  private func warn(_ t: String) -> SentencePart { .init(text: t, style: .warn) }

  private static let words = [
    "no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
  ]

  /// A number as JavaScript prints it: "32", not "32.0".
  static func js(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(v) }

  /// A small count in words ("ten"), a larger one in digits.
  public static func spell(_ n: Double) -> String {
    if n == n.rounded(), n >= 0, n < Double(words.count) { return words[Int(n)] }
    return js(n)
  }
  private static func spelled(_ n: Int) -> String {
    let word = spell(Double(n))
    return word.prefix(1).uppercased() + word.dropFirst()
  }

  public static func greeting(_ hour: Int) -> String {
    hour < 12 ? "Good morning." : hour < 18 ? "Good afternoon." : "Good evening."
  }

  public static func pageTitle(_ tab: Tab, _ hour: Int) -> String { tab == .home ? greeting(hour) : tab.rawValue }

  private static func sinceText(_ hours: Double) -> String {
    if hours <= 1 { return "hour" }
    if hours < 24 { return "\(Int(hours.rounded(.up))) hours" }
    let days = Int((hours / 24).rounded(.up))
    return days == 1 ? "day" : "\(days) days"
  }

  public func homeSentence() -> Sentence { [text("Here's where you stand today.")] }

  public func accountsSentence(count: Int, problems: Int, syncedHoursAgo: Double?) -> Sentence {
    if count == 0 { return [text("No accounts yet.")] }
    let noun = count == 1 ? "account" : "accounts"
    let spelled = Self.spelled(count)
    if problems > 0 {
      return [
        text("\(spelled) \(noun). "),
        warn(problems == 1 ? "One needs reconnecting." : "\(Self.spelled(problems)) need reconnecting."),
      ]
    }
    guard let syncedHoursAgo else { return [text("\(spelled) \(noun).")] }
    let all = count == 1 ? "" : "all "
    return [text("\(spelled) \(noun), \(all)synced within the last \(Self.sinceText(syncedHoursAgo)).")]
  }

  private static func spanPhrase(_ period: String, _ span: Span?) -> String? {
    guard let span else { return nil }
    if period == Periods.custom {
      return "from \(ReportDates.shortDay(span.from)) to \(ReportDates.shortDay(span.to))"
    }
    return span.early ? "since \(ReportDates.shortDay(span.from))" : nil
  }

  private static let periodPhrases = [
    "1W": "over the last week", "1M": "over the last month", "2M": "over the last 2 months",
    "3M": "over the last 3 months", "6M": "over the last 6 months", "YTD": "so far this year",
    "1Y": "over the last year", "ALL": "since the start",
  ]

  public static func periodPhrase(_ period: String, _ span: Span? = nil) -> String {
    spanPhrase(period, span) ?? periodPhrases[period] ?? "over this range"
  }

  public static func changePhrase(_ period: String, _ span: Span? = nil) -> String {
    spanPhrase(period, span) ?? ["1W": "since last week", "1M": "since last month"][period] ?? periodPhrase(period)
  }

  public static func periodName(_ period: String) -> String { period == "ALL" ? "All-time" : period }

  public func allocationSentence(_ top: (name: String, share: Double)?) -> Sentence {
    guard let top else { return [text("Nothing is allocated yet.")] }
    let pct = "\(Int((top.share + 0.5).rounded(.down)))%"  // Math.round
    return top.share >= 50
      ? [text("Mostly "), figure(top.name), text(", \(pct) of the portfolio.")]
      : [text("Your largest share is "), figure(top.name), text(" at \(pct).")]
  }

  public func bestPeriodSentence(_ best: (unit: String, name: String, kept: Double)?) -> Sentence {
    guard let best, best.kept > 0 else { return [] }
    return [
      text("Your best \(best.unit) was "), figure(best.name), text(", when you kept "), money(best.kept), text("."),
    ]
  }

  public enum ChangeKind: String, Sendable { case `return`, value }

  public func investmentsSentence(
    hasAccounts: Bool, value: Double, change: Double?, kind: ChangeKind, period: String
  ) -> Sentence {
    if !hasAccounts { return [text("No investment accounts yet.")] }
    let parts = [text("Your portfolio is worth "), money(value)]
    guard let change, change.isFinite else { return parts + [text(".")] }
    let move = figure("\(change >= 0 ? "up" : "down") \(MoneyFormat.toFixed(abs(change), 2))%")
    return parts + [
      text(kind == .return ? ", " : ", with its value "), move, text(" \(Self.periodPhrase(period))."),
    ]
  }

  public func transactionsSentence(count: Int, more: Bool, out: Double, inn: Double, pending: Int) -> Sentence {
    if count == 0 { return [text("Nothing yet this month.")] }
    var parts = [text("\(count)\(more ? "+" : "") this month, "), money(out), text(" out and "), money(inn), text(" in.")]
    if pending > 0 {
      parts.append(text(" \(pending == 1 ? "One is" : "\(Self.spelled(pending)) are") still pending."))
    }
    return parts
  }

  private static let leads = [
    "last7": "In the last 7 days", "last30": "In the last 30 days", "thisMonth": "This month",
    "lastMonth": "Last month", "thisYear": "This year", "lastYear": "Last year",
  ]

  public static func reportLead(_ spec: DateSpec) -> String {
    switch spec {
    case .all: "Over all time"
    case .preset(let id): leads[id.rawValue] ?? "Over this range"
    case .last(let n, let unit): "In the last \(n == 1 ? unit.rawValue : "\(n) \(unit.rawValue)s")"
    case .range(let from, let to):
      "From \(MoneyFormat.dateLabelYear(from)) to \(MoneyFormat.dateLabelYear(to)),"
    }
  }

  public func reportsSentence(lead: String, income: Double, spending: Double, rate: Double?, filtered: Bool) -> Sentence {
    if filtered {
      return [
        text("\(lead) your filters match "), money(income), text(" earned and "), money(spending), text(" spent."),
      ]
    }
    if income <= 0 && spending <= 0 { return [text("\(lead) there was no income or spending.")] }
    if income <= 0 { return [text("\(lead) you spent "), money(spending), text(".")] }
    let parts = [text("\(lead) you earned "), money(income), text(" and spent "), money(spending), text(".")]
    guard let rate else { return parts }
    return rate < 0
      ? parts + [text(" You spent more than you earned.")]
      : parts + [text(" You kept "), figure("\(Self.js(rate))%"), text(".")]
  }

  public func monthSentence(income: Double, expenses: Double, rate: Double?) -> Sentence {
    if income <= 0 {
      return expenses > 0
        ? [text("No income yet this month. You have spent "), money(expenses), text(".")]
        : [text("No income or spending yet this month.")]
    }
    guard let rate else { return [text("Nothing to compare yet this month.")] }
    if rate < 0 { return [text("You spent "), money(expenses - income), text(" more than you earned this month.")] }
    return [text("You've kept "), figure("\(Self.js(rate))%"), text(" of your income this month.")]
  }

  public func assetsSentence(assets: Double, liabilities: Double) -> Sentence {
    let own = [text("You own "), money(assets)]
    if liabilities <= 0 { return own + [text(" and owe nothing.")] }
    return own + [text(" and owe "), warn(format.cashWhole(liabilities)), text(".")]
  }

  public func portfolioSentence(change: Double?, period: String, span: Span? = nil) -> Sentence {
    guard let change, change.isFinite else { return [text("Not enough history yet.")] }
    return [
      text("Your portfolio's value is "),
      figure("\(change >= 0 ? "up" : "down") \(MoneyFormat.toFixed(abs(change), 2))%"),
      text(" \(Self.periodPhrase(period, span))."),
    ]
  }

  private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

  /// "13:00" as "1:00 PM".
  public static func clock(_ time: String) -> String {
    let parts = time.split(separator: ":").map { Int($0) }
    guard parts.count >= 2, let h = parts[0], let m = parts[1] else { return time }
    return "\(h % 12 == 0 ? 12 : h % 12):\(CalendarMath.pad(m)) \(h < 12 ? "AM" : "PM")"
  }

  private static func ordinal(_ n: Int) -> String {
    if (11...13).contains(n % 100) { return "\(n)th" }
    return "\(n)\([1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th")"
  }

  /// `frequency` is nil when the deployment sets its own schedule.
  public func scheduleSentence(
    enabled: Bool, frequency: SyncFrequency?, every: Int, weekday: Int, day: Int, time: String
  ) -> Sentence {
    if !enabled { return [text("Automatic sync is "), warn("off"), text(". Sync accounts runs one on demand.")] }
    let lead = "Moneyrill checks your banks "
    guard let frequency else { return [text(lead), figure("on a schedule set by the deployment"), text(".")] }
    if frequency == .hours {
      let minute = time.count > 3 ? String(time.dropFirst(3)) : "00"
      return [
        text(lead), figure(every == 1 ? "every hour" : "every \(every) hours"),
        text(minute == "00" ? "." : " at \(minute) minutes past."),
      ]
    }
    let at = " at \(Self.clock(time))."
    switch frequency {
    case .days: return [text(lead), figure(every == 1 ? "every day" : "every \(every) days"), text(at)]
    case .weekly:
      let name = Self.weekdays.indices.contains(weekday) ? Self.weekdays[weekday] : "week"
      return [text(lead), figure("every \(name)"), text(at)]
    default: return [text(lead), figure("on the \(Self.ordinal(day)) of each month"), text(at)]
    }
  }

  public func settingsSentence(attention: Int) -> Sentence {
    let base = text("Everything stays on this machine, in your own database.")
    if attention == 0 { return [base] }
    return [
      base, text(" "),
      warn(
        attention == 1
          ? "One connection needs your attention." : "\(Self.spelled(attention)) connections need your attention."),
    ]
  }
}
