// Mirrors src/web/lib/holdings.ts. Values are Double here, as in the web, so both show the same figures.
import Foundation

public struct PricePoint: Codable, Sendable, Equatable {
  public let date: String
  public let close: Double
}

/// A holding as the page lists it. Also a position: the same security added up across accounts.
public struct HoldingRow: Sendable, Equatable, Identifiable {
  public var accountID: String
  public var securityID: String
  public var date: String
  public var symbol: String?
  public var name: String
  public var assetClass: String
  public var accountName: String?
  public var quantity: Double?
  public var price: Double?
  public var value: Double?
  public var costBasis: Double?
  public var change: Double?
  public var priceDate: String?
  /// Positions only: every part has a cost basis.
  public var costKnown = true

  public var id: String { "\(accountID)|\(securityID)" }
  /// `h.symbol || h.name`
  public var securityKey: String { symbol.flatMap { $0.isEmpty ? nil : $0 } ?? name }
}

public struct HoldingSort: Codable, Sendable, Equatable {
  public enum Direction: String, Codable, Sendable { case asc, desc }
  public var key: String
  public var dir: Direction
  public init(key: String, dir: Direction) {
    self.key = key
    self.dir = dir
  }
  public static let `default` = HoldingSort(key: "value", dir: .desc)
}

public struct SecurityDetail: Sendable, Equatable {
  public struct Point: Sendable, Equatable {
    public let date: String
    public let change: Double?
  }
  public let symbol: String?
  public let name: String
  public let price: Double?
  public let amount: Double?
  public let change: Double?
  public let points: [Point]
  public let quantity: Double?
  public let value: Double
  public let accounts: [HoldingRow]
}

public struct Allocation: Codable, Sendable, Equatable {
  public let name: String
  public let value: Double
}

public enum Holdings {
  public static let unreported = "Unreported"

  /// Closes per ticker, oldest first.
  public static func priceHistory(_ prices: [SecurityPrice]) -> [String: [PricePoint]] {
    var bySymbol: [String: [PricePoint]] = [:]
    for p in prices { bySymbol[p.symbol, default: []].append(PricePoint(date: p.date.iso, close: p.close.double)) }
    // ISO days sort the same by `<` as by the web's localeCompare, and far faster.
    return bySymbol.mapValues { $0.sorted { $0.date < $1.date } }
  }

  private static func symbolOf(_ symbol: String?) -> String {
    (symbol ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
  }

  /// Latest holdings per account, plus a placeholder row for any balance the holdings don't explain.
  public static func buildHoldingRows(
    _ accounts: [Account], _ allHoldings: [Holding], _ start: String, _ prices: [SecurityPrice] = []
  ) -> [HoldingRow] {
    var rows: [HoldingRow] = []
    let history = priceHistory(prices)
    let byAccount = Dictionary(grouping: allHoldings, by: \.accountID)
    for a in accounts {
      let all = byAccount[a.id] ?? []
      let latest = a.holdingsAsOf?.iso ?? all.map(\.date.iso).max() ?? ""
      let current = all.filter { $0.date.iso == latest }
      var firstInRange: [String: Holding] = [:]
      for h in all where h.date.iso >= start && firstInRange[h.securityID] == nil { firstInRange[h.securityID] = h }

      for h in current {
        let closes = a.source == .simulated ? nil : history[symbolOf(h.symbol)]
        var row = HoldingRow(
          accountID: h.accountID, securityID: h.securityID, date: h.date.iso, symbol: h.symbol, name: h.name,
          assetClass: h.assetClass, accountName: a.name, quantity: h.quantity?.double, price: h.price?.double,
          value: h.value?.double, costBasis: h.costBasis?.double)
        // A close in the last week, and not more than double or less than half the bank's price.
        if let closes, let last = closes.last, let bank = h.price?.double, bank > 0, last.close >= bank * 0.5,
          last.close <= bank * 2, last.date >= CalendarMath.addDays(h.date.iso, -7)
        {
          let first = closes.first { $0.date >= start } ?? closes[0]
          row.price = last.close
          if let quantity = row.quantity { row.value = quantity * last.close }
          row.change = first.date != last.date ? MoneyFormat.pct(last.close, first.close) : nil
          row.priceDate = last.date
        } else if let old = firstInRange[h.securityID], old.date != h.date, let price = h.price?.double {
          row.change = MoneyFormat.pct(price, old.price?.double)
        }
        rows.append(row)
      }
      let total = current.reduce(0.0) { $0 + ($1.value?.double ?? 0) }
      // What the bank reports, not the balance priced at market closes.
      let remainder = (a.balance?.double ?? 0) - (a.balanceAdjustment?.double ?? 0) - total
      if abs(remainder) > 0.05 && a.balance != nil {
        rows.append(
          HoldingRow(
            accountID: a.id, securityID: "unreported:" + a.id, date: latest, symbol: "—",
            name: "Unreported account value", assetClass: unreported, accountName: a.name, value: remainder))
      }
    }
    return rows.stableSorted { ($1.value ?? 0) - ($0.value ?? 0) }
  }

  /// Sum the same security across accounts. Unreported rows stay separate, per account.
  public static func aggregatePositions(_ rows: [HoldingRow]) -> [HoldingRow] {
    var positions: [HoldingRow] = []
    var index: [String: Int] = [:]
    for h in rows {
      let isUnreported = h.assetClass == unreported
      let key = isUnreported ? h.securityID : h.securityKey
      guard let i = index[key] else {
        var p = h
        p.securityID = key
        p.accountID = key
        p.accountName = isUnreported ? h.accountName : nil
        p.costKnown = h.costBasis != nil
        index[key] = positions.count
        positions.append(p)
        continue
      }
      var p = positions[i]
      p.quantity = p.quantity == nil && h.quantity == nil ? nil : (p.quantity ?? 0) + (h.quantity ?? 0)
      p.value = p.value == nil && h.value == nil ? nil : (p.value ?? 0) + (h.value ?? 0)
      p.costKnown = p.costKnown && h.costBasis != nil
      p.costBasis = p.costKnown ? (p.costBasis ?? 0) + (h.costBasis ?? 0) : nil
      p.price = p.price ?? h.price
      p.change = p.change ?? h.change
      positions[i] = p
    }
    return positions
  }

  private enum SortValue {
    case text(String), number(Double)
  }

  private static func value(_ h: HoldingRow, _ key: String) -> SortValue? {
    switch key {
    case "symbol": return .text(h.symbol == "—" ? h.name : h.securityKey)
    case "name": return .text(h.name)
    case "gain":
      guard let cost = h.costBasis, let value = h.value else { return nil }
      return .number(value - cost)
    case "quantity": return h.quantity.map(SortValue.number)
    case "price": return h.price.map(SortValue.number)
    case "value": return h.value.map(SortValue.number)
    case "change": return h.change.map(SortValue.number)
    default: return nil
    }
  }

  /// Sort by a column; rows with no value always go last.
  public static func sortPositions(_ positions: [HoldingRow], _ sort: HoldingSort) -> [HoldingRow] {
    let factor: Double = sort.dir == .asc ? 1 : -1
    return positions.stableSorted { a, b in
      let x = value(a, sort.key)
      let y = value(b, sort.key)
      switch (x, y) {
      case (nil, nil): return 0
      case (nil, _): return 1
      case (_, nil): return -1
      case (.text(let s), .text(let t)): return localeCompare(s, t) * factor
      case (.number(let s), .number(let t)): return (s - t) * factor
      default: return 0
      }
    }
  }

  public static func nextSort(_ current: HoldingSort, _ key: String) -> HoldingSort {
    current.key == key
      ? HoldingSort(key: key, dir: current.dir == .asc ? .desc : .asc)
      : HoldingSort(key: key, dir: key == "symbol" ? .asc : .desc)
  }

  /// Everything the security detail sheet shows.
  public static func buildSecurityDetail(
    _ openSecurity: String?, _ rows: [HoldingRow], _ allHoldings: [Holding], _ accountIDs: Set<String>,
    _ start: String, _ prices: [SecurityPrice] = []
  ) -> SecurityDetail? {
    guard let openSecurity, !openSecurity.isEmpty else { return nil }
    let mine = rows.filter { $0.assetClass != unreported && $0.securityKey == openSecurity }
    guard let sample = mine.first else { return nil }
    var byDate: [String: Double] = [:]
    for h in allHoldings {
      let key = h.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? h.name
      guard accountIDs.contains(h.accountID), key == openSecurity, let price = h.price, h.date.iso >= start else {
        continue
      }
      if byDate[h.date.iso] == nil { byDate[h.date.iso] = price.double }
    }
    // One price history per ticker when it has been downloaded.
    let closes = (priceHistory(prices)[symbolOf(sample.symbol)] ?? []).filter { $0.date >= start }
    let series: [(date: String, price: Double)] =
      closes.isEmpty
      ? byDate.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } : closes.map { ($0.date, $0.close) }
    let first = series.first?.price
    let last = series.last?.price ?? sample.price
    let quantity = mine.allSatisfy { $0.quantity == nil } ? nil : mine.reduce(0.0) { $0 + ($1.quantity ?? 0) }
    let total = mine.reduce(0.0) { $0 + ($1.value ?? 0) }
    return SecurityDetail(
      symbol: sample.symbol, name: sample.name, price: last,
      amount: series.count > 1 && first != nil && last != nil ? last! - first! : nil,
      change: series.count > 1 ? MoneyFormat.pct(last!, first) : nil,
      points: series.map { point in
        .init(date: point.date, change: first.flatMap { $0 != 0 ? (point.price / $0 - 1) * 100 : nil })
      },
      quantity: quantity, value: total, accounts: mine.stableSorted { ($1.value ?? 0) - ($0.value ?? 0) })
  }

  /// Totals by security, asset class or account, largest first.
  public static func allocate(_ rows: [HoldingRow], _ grouping: String) -> [Allocation] {
    var sums = OrderedDictionaryOfSums()
    for h in rows {
      let key =
        grouping == "account"
        ? h.accountName ?? "" : grouping == "asset" ? h.assetClass : h.symbol == "—" ? h.name : h.securityKey
      sums.add(h.value ?? 0, to: key)
    }
    return sums.keys.map { Allocation(name: $0, value: sums[$0]) }.stableSorted { $1.value - $0.value }
  }
}
