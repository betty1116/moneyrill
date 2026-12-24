// Request bodies. The server's checks (src/server/internal/writeapi) are strict: send only what they list, and an explicit
// null where null means something.

/// A field of a change: leave it alone, set it, or send null.
public enum Change<Value: Encodable & Sendable>: Sendable {
  case keep
  case set(Value)
  case clear
}

extension KeyedEncodingContainer {
  mutating func encode<Value>(_ change: Change<Value>, forKey key: Key) throws {
    switch change {
    case .keep: break
    case .set(let value): try encode(value, forKey: key)
    case .clear: try encodeNil(forKey: key)
    }
  }
}

public enum Direction: String, Codable, Sendable { case moneyIn = "in", moneyOut = "out" }

/// PATCH /api/transactions/:id. `name`, `amount`, `direction` and `accountID` only for a transaction you added.
public struct TransactionChange: Encodable, Sendable {
  public var date: Change<Day> = .keep
  public var categoryID: Change<Int> = .keep
  public var notes: String?
  public var name: String?
  public var amount: String?
  public var direction: Direction?
  public var accountID: String?

  public init(
    date: Change<Day> = .keep, categoryID: Change<Int> = .keep, notes: String? = nil, name: String? = nil,
    amount: String? = nil, direction: Direction? = nil, accountID: String? = nil
  ) {
    self.date = date
    self.categoryID = categoryID
    self.notes = notes
    self.name = name
    self.amount = amount
    self.direction = direction
    self.accountID = accountID
  }

  enum CodingKeys: String, CodingKey {
    case date, notes, name, amount, direction
    case categoryID = "category_id"
    case accountID = "account_id"
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(date, forKey: .date)
    try c.encode(categoryID, forKey: .categoryID)
    try c.encodeIfPresent(notes, forKey: .notes)
    try c.encodeIfPresent(name, forKey: .name)
    try c.encodeIfPresent(amount, forKey: .amount)
    try c.encodeIfPresent(direction, forKey: .direction)
    try c.encodeIfPresent(accountID, forKey: .accountID)
  }
}

public struct NewTransaction: Encodable, Sendable {
  public var accountID: String
  public var date: Day
  public var amount: String
  public var direction: Direction
  public var name: String
  public var categoryID: Int?
  public var notes: String?

  public init(
    accountID: String, date: Day, amount: String, direction: Direction, name: String, categoryID: Int? = nil,
    notes: String? = nil
  ) {
    self.accountID = accountID
    self.date = date
    self.amount = amount
    self.direction = direction
    self.name = name
    self.categoryID = categoryID
    self.notes = notes
  }

  enum CodingKeys: String, CodingKey {
    case date, amount, direction, name, notes
    case accountID = "account_id"
    case categoryID = "category_id"
  }
}

public struct SplitPart: Encodable, Sendable {
  public var amount: String
  public var categoryID: Int?
  public var notes: String
  public var date: Day?

  public init(amount: String, categoryID: Int?, notes: String, date: Day?) {
    self.amount = amount
    self.categoryID = categoryID
    self.notes = notes
    self.date = date
  }

  enum CodingKeys: String, CodingKey {
    case amount, notes, date
    case categoryID = "category_id"
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(amount, forKey: .amount)
    try c.encode(categoryID, forKey: .categoryID)  // null = Uncategorized, and the field is required
    try c.encode(notes, forKey: .notes)
    try c.encode(date, forKey: .date)  // null = the transaction's own date
  }
}

public struct ManualHoldingInput: Encodable, Sendable {
  public var symbol: String
  public var name: String
  public var assetClass: String
  public var quantity: String
  public var price: String

  public init(symbol: String, name: String, assetClass: String, quantity: String, price: String) {
    self.symbol = symbol
    self.name = name
    self.assetClass = assetClass
    self.quantity = quantity
    self.price = price
  }

  enum CodingKeys: String, CodingKey {
    case symbol, name, quantity, price
    case assetClass = "asset_class"
  }
}

public struct NewAccount: Encodable, Sendable {
  public var name: String
  public var institution: String?
  public var kind: AccountKind
  public var balance: String

  public init(name: String, institution: String?, kind: AccountKind, balance: String) {
    self.name = name
    self.institution = institution
    self.kind = kind
    self.balance = balance
  }
}
