// Mirrors src/web/lib/homeLayout.ts: which modules Home shows and in what order. Kept on this device only.
import Foundation

public enum CompareMode: String, Codable, Sendable, CaseIterable {
  case week, month
  case monthYear = "month-year"
  case average, year

  public static let `default` = CompareMode.month

  public var label: String {
    switch self {
    case .week: "This week vs. last week"
    case .month: "This month vs. last month"
    case .monthYear: "This month vs. last year"
    case .average: "This month vs. average month"
    case .year: "This year vs. last year"
    }
  }
}

public enum WidgetID: String, Codable, Sendable, CaseIterable {
  case month, assets, investments, categories, transactions, spending, accounts

  public var label: String {
    switch self {
    case .month: "This month"
    case .assets: "Assets and debt"
    case .investments: "Investments"
    case .categories: "Where it went this month"
    case .transactions: "Recent transactions"
    case .spending: "Spending trend"
    case .accounts: "Accounts"
    }
  }
}

public struct HomeLayout: Codable, Sendable, Equatable {
  /// 2: Home follows the Zen mockup (Spending and Accounts are off until chosen).
  public static let version = 2
  /// The name it is stored under, as in the web's localStorage.
  public static let key = "moneyrill.home"

  /// All modules, shown or not, in display order.
  public var order: [WidgetID]
  public var hidden: [WidgetID]
  public var compare: CompareMode
  public var v = HomeLayout.version

  public static let `default` = HomeLayout(
    order: WidgetID.allCases, hidden: [.spending, .accounts], compare: .default)

  public init(order: [WidgetID], hidden: [WidgetID], compare: CompareMode) {
    self.order = order
    self.hidden = hidden
    self.compare = compare
  }

  /// The saved layout, repaired: unknown or repeated modules are dropped and new ones appended (shown).
  public static func parse(_ raw: String?) -> HomeLayout {
    guard let raw, let value = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
      let version = value["v"] as? NSNumber, version === kCFBooleanTrue ? false : version.doubleValue == 2,
      let saved = value["order"] as? [Any]
    else { return .default }
    func widgets(_ list: [Any]) -> [WidgetID] {
      var seen: [WidgetID] = []
      for item in list {
        if let id = (item as? String).flatMap(WidgetID.init), !seen.contains(id) { seen.append(id) }
      }
      return seen
    }
    var order = widgets(saved)
    order += WidgetID.allCases.filter { !order.contains($0) }
    return HomeLayout(
      order: order, hidden: widgets(value["hidden"] as? [Any] ?? []),
      compare: (value["compare"] as? String).flatMap(CompareMode.init) ?? .default)
  }

  /// The modules to show, in order.
  public var visibleWidgets: [WidgetID] { order.filter { !hidden.contains($0) } }

  public func toggling(_ id: WidgetID) -> HomeLayout {
    var next = self
    next.hidden = hidden.contains(id) ? hidden.filter { $0 != id } : hidden + [id]
    return next
  }

  /// Put `id` where `target` is (dragging a row onto another).
  public func moving(_ id: WidgetID, onto target: WidgetID) -> HomeLayout {
    guard let from = order.firstIndex(of: id), let to = order.firstIndex(of: target), from != to else { return self }
    var next = self
    next.order.remove(at: from)
    next.order.insert(id, at: to)
    return next
  }

  /// Where a dragged module lands: its position among the others, given their middles and where the pointer is.
  public static func dropIndex(_ otherMiddles: [Double], _ pointerY: Double) -> Int {
    otherMiddles.count { $0 < pointerY }
  }

  /// Move a module to a position (0 = first) among the others.
  public func moving(_ id: WidgetID, to index: Int) -> HomeLayout {
    guard let from = order.firstIndex(of: id) else { return self }
    var others = order.filter { $0 != id }
    let at = max(0, min(index, others.count))
    if at == from { return self }
    others.insert(id, at: at)
    var next = self
    next.order = others
    return next
  }

  /// One step up or down.
  public func nudging(_ id: WidgetID, by: Int) -> HomeLayout {
    guard let from = order.firstIndex(of: id), order.indices.contains(from + by) else { return self }
    return moving(id, onto: order[from + by])
  }
}
