import Foundation

/// The wording and order of Settings → Connections.
public enum ConnectionText {
  public static func isLive(_ c: Connection) -> Bool { c.disconnectedAt == nil }

  /// The connection needs the owner.
  public static func isFailing(_ c: Connection) -> Bool { isLive(c) && c.lastError?.isEmpty == false }

  public static func kind(_ c: Connection) -> String { c.products.contains("investments") ? "Investments" : "Bank" }

  public static func status(_ c: Connection) -> String {
    !isLive(c) ? "Disconnected" : isFailing(c) ? "Needs attention" : "Connected"
  }

  /// Why it needs attention: the provider's code, or words where the code does not say what to do.
  public static func problem(_ c: Connection) -> String {
    c.lastError == "TOKEN_UNREADABLE" ? "Its key is gone: disconnect it, then add the bank again" : c.lastError ?? ""
  }

  /// Those that need attention first and the disconnected last, otherwise in the server's order.
  public static func sorted(_ connections: [Connection]) -> [Connection] {
    connections.filter(isFailing) + connections.filter { isLive($0) && !isFailing($0) }
      + connections.filter { !isLive($0) }
  }

  /// The newest sync of a connection still in use.
  public static func lastSynced(_ connections: [Connection]) -> String? {
    connections.filter(isLive).compactMap { c in date(c.lastSynced).map { (text: c.lastSynced, date: $0) } }
      .max { $0.date < $1.date }?.text
  }

  /// Whether all is well. Counts are in the text's own colour, like amounts elsewhere.
  public static func sentence(_ connections: [Connection], syncing: Bool = false, now: Date = Date()) -> Sentence {
    let live = connections.filter(isLive)
    if connections.isEmpty { return [part("No connections yet.")] }
    if live.isEmpty { return [part("Nothing is connected now.")] }
    if syncing { return [part("Syncing your "), strong(counted(live.count)), part("…")] }

    let failing = live.filter(isFailing).count
    // "Up to date" would be untrue of these, though nothing failed.
    let old = live.filter { !isFailing($0) && isOld($0, now: now) }.count
    let fresh = live.count - failing - old
    if fresh == live.count {
      switch fresh {
      case 1: return [part("Your "), strong("connection"), part(" is up to date.")]
      case 2: return [part("Both "), strong("connections"), part(" are up to date.")]
      default: return [part("All "), strong(counted(fresh)), part(" are up to date.")]
      }
    }
    var parts: Sentence = []
    if fresh > 0 { parts += [strong(capital(counted(fresh))), part(" \(fresh == 1 ? "is" : "are") up to date.")] }
    if old > 0 {
      let who = fresh + failing > 0 ? number(old) : counted(old)
      parts.append(part("\(parts.isEmpty ? "" : " ")\(capital(who)) \(old == 1 ? "has" : "have") not synced lately."))
    }
    if failing > 0 {
      let who = fresh + old > 0 ? number(failing) : counted(failing)
      let text = "\(capital(who)) \(failing == 1 ? "needs" : "need") you."
      parts.append(SentencePart(text: parts.isEmpty ? text : " \(text)", style: .warn))
    }
    return parts
  }

  /// The same limit as an account's "Stale · sync needed".
  private static func isOld(_ c: Connection, now: Date) -> Bool {
    date(c.lastSynced).map { now.timeIntervalSince($0) > 36 * 3600 } ?? true
  }

  private static func date(_ iso: String?) -> Date? {
    iso.flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
  }

  private static func number(_ n: Int) -> String { Summary.spell(Double(n)) }
  private static func counted(_ n: Int) -> String { "\(number(n)) \(n == 1 ? "connection" : "connections")" }
  private static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
  private static func part(_ text: String) -> SentencePart { SentencePart(text: text) }
  private static func strong(_ text: String) -> SentencePart { SentencePart(text: text, style: .money) }
}
