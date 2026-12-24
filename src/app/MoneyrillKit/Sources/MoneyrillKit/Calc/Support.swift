// Small things the ports need to behave like JavaScript.
import Foundation

extension Sequence {
  /// Array.prototype.sort: equal elements keep their order. `compare` returns <0, 0 or >0.
  func stableSorted(_ compare: (Element, Element) -> Double) -> [Element] {
    enumerated().sorted { a, b in
      let order = compare(a.element, b.element)
      return order == 0 ? a.offset < b.offset : order < 0
    }.map(\.element)
  }
}

/// String.prototype.localeCompare (ICU collation), which is not `<`.
func localeCompare(_ a: String, _ b: String) -> Double {
  switch a.compare(b, options: [], range: nil, locale: Locale(identifier: "en_US")) {
  case .orderedAscending: -1
  case .orderedSame: 0
  case .orderedDescending: 1
  }
}

/// Sums by key, remembering the order the keys first appeared (a JavaScript Map).
struct OrderedDictionaryOfSums {
  private(set) var keys: [String] = []
  private var sums: [String: Double] = [:]
  mutating func add(_ value: Double, to key: String) {
    if sums[key] == nil { keys.append(key) }
    sums[key, default: 0] += value
  }
  subscript(_ key: String) -> Double { sums[key] ?? 0 }
}

func rounded2(_ value: Decimal) -> Decimal {
  var input = value
  var output = Decimal()
  NSDecimalRound(&output, &input, 2, .plain)
  return output
}

extension Decimal {
  /// The closest Double, as JavaScript's Number("...") gives it.
  public var double: Double { description.asDouble }
}

extension String {
  var asDouble: Double { Double(self) ?? .nan }
}
