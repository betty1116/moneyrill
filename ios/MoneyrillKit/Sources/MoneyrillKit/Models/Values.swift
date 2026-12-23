import Foundation

/// A decimal value the API sends as a string ("12840.00000000"): money, prices, quantities. Never passes through Double.
public struct Money: Codable, Sendable, Hashable, Comparable {
  public let value: Decimal
  /// The same amount for percentages and charts: the closest Double to the text, as JavaScript's Number() gives it.
  public let double: Double

  public init(_ value: Decimal) {
    self.value = value
    double = Double(value.description) ?? .nan
  }

  public init?(_ text: String) {
    guard text.wholeMatch(of: /-?\d+(\.\d+)?([eE]-?\d+)?/) != nil,
      let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    else { return nil }
    self.value = value
    double = Double(text) ?? .nan
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    guard let money = Money(try container.decode(String.self)) else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a decimal string")
    }
    self = money
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(value.description)
  }

  public static func < (a: Money, b: Money) -> Bool { a.value < b.value }
}

/// A calendar day, "YYYY-MM-DD". Comparing the text compares the days.
public struct Day: Codable, Sendable, Hashable, Comparable, CustomStringConvertible {
  public let iso: String

  public init?(_ iso: String) {
    guard iso.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil else { return nil }
    self.iso = iso
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    guard let day = Day(try container.decode(String.self)) else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a YYYY-MM-DD day")
    }
    self = day
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(iso)
  }

  public var description: String { iso }
  public static func < (a: Day, b: Day) -> Bool { a.iso < b.iso }
}

/// A database id that arrives as a number, or as a string (PostgreSQL bigint columns).
public struct RowID: Codable, Sendable, Hashable {
  public let value: Int

  public init(_ value: Int) { self.value = value }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let number = try? container.decode(Int.self) {
      value = number
    } else if let number = Int(try container.decode(String.self)) {
      value = number
    } else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "not an id")
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(value)
  }
}

/// A server value from a known set. A value added by a later release reads as `unknown` instead of failing the response.
public protocol OpenEnum: RawRepresentable, Codable, Sendable, Hashable where RawValue == String {
  static var unknown: Self { get }
}

extension OpenEnum {
  public init(from decoder: any Decoder) throws {
    let text = try decoder.singleValueContainer().decode(String.self)
    self = Self(rawValue: text) ?? .unknown
  }
}
