// Rules, the sync schedule, imports and the small answers to writes (src/lib/rules.ts, server/services/*).

public enum TextOperator: String, OpenEnum {
  case contains, equals, unknown
  case startsWith = "starts_with"
}
public enum AmountOperator: String, OpenEnum { case gt, lt, eq, between, unknown }
public enum AmountDirection: String, OpenEnum { case debit, credit, unknown }

public struct RuleConditions: Codable, Sendable, Hashable {
  public struct Text: Codable, Sendable, Hashable {
    public var op: TextOperator
    public var values: [String]
    public init(op: TextOperator, values: [String]) {
      self.op = op
      self.values = values
    }
  }
  public struct Amount: Codable, Sendable, Hashable {
    public var direction: AmountDirection
    public var op: AmountOperator
    public var value: String
    public var value2: String?
    public init(direction: AmountDirection, op: AmountOperator, value: String, value2: String? = nil) {
      self.direction = direction
      self.op = op
      self.value = value
      self.value2 = value2
    }
  }
  public var merchant: Text?
  public var statement: Text?
  public var amount: Amount?
  public var categories: [Int]?
  public var accounts: [String]?
  public init(
    merchant: Text? = nil, statement: Text? = nil, amount: Amount? = nil, categories: [Int]? = nil,
    accounts: [String]? = nil
  ) {
    self.merchant = merchant
    self.statement = statement
    self.amount = amount
    self.categories = categories
    self.accounts = accounts
  }
}

public struct NamedCategory: Codable, Sendable, Hashable {
  public let id: Int
  public let name: String
  public let emoji: String?
}

public struct Rule: Codable, Sendable, Hashable, Identifiable {
  public let id: Int
  public let sortOrder: Int
  public let conditions: RuleConditions
  public let categoryID: Int
  public let category: NamedCategory
  public let lastAppliedAt: String?
  public let lastAppliedCount: Int?

  enum CodingKeys: String, CodingKey {
    case id, conditions, category
    case sortOrder = "sort_order"
    case categoryID = "category_id"
    case lastAppliedAt = "last_applied_at"
    case lastAppliedCount = "last_applied_count"
  }
}

public struct RuleList: Codable, Sendable { public let rules: [Rule] }
public struct RuleSaved: Codable, Sendable {
  public let rule: Rule
  public let updated: Int?
}
public struct RuleApplied: Codable, Sendable { public let updated: Int }
public struct RuleDeleted: Codable, Sendable {
  public let ok: Bool
  public let reverted: Int
}

public struct RulePreview: Codable, Sendable {
  public struct Skipped: Codable, Sendable, Hashable {
    public let edited: Int
    public let split: Int
    public let manual: Int
  }
  public struct Change: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let date: Day
    public let merchant: String
    public let account: String
    public let amount: Money
    public let from: NamedCategory
    public let to: NamedCategory
  }
  public let matching: Int
  public let skipped: Skipped
  public let total: Int
  public let changes: [Change]
}

public enum SyncFrequency: String, OpenEnum { case hours, days, weekly, monthly, unknown }

public struct ScheduleSettings: Codable, Sendable, Hashable {
  public var enabled: Bool
  public var frequency: SyncFrequency?
  public var every: Int
  public var weekday: Int
  public var day: Int
  public var time: String
  public var timezone: String
  public init(
    enabled: Bool, frequency: SyncFrequency?, every: Int, weekday: Int, day: Int, time: String, timezone: String
  ) {
    self.enabled = enabled
    self.frequency = frequency
    self.every = every
    self.weekday = weekday
    self.day = day
    self.time = time
    self.timezone = timezone
  }
}

public struct SyncSchedule: Codable, Sendable {
  public let enabled: Bool
  public let frequency: SyncFrequency?
  public let every: Int
  public let weekday: Int
  public let day: Int
  public let time: String
  public let timezone: String
  public let cron: String
  public let source: String
  public let fallback: ScheduleSettings

  enum CodingKeys: String, CodingKey {
    case enabled, frequency, every, weekday, day, time, timezone, cron, source
    case fallback = "default"
  }
}

public struct MonarchSummary: Codable, Sendable {
  public struct Account: Codable, Sendable, Hashable {
    public let label: String
    public let rows: Int
    public let matched: String?
    public let skipped: String?
    public let toImport: Int
    public let toMerge: Int
    public let keptYours: Int
    public let leftOut: Int
    public let alreadyImported: Int
  }
  public struct NewCategory: Codable, Sendable, Hashable {
    public let name: String
    public let rows: Int
    public let income: Bool
  }
  public struct Totals: Codable, Sendable, Hashable {
    public let rows: Int
    public let notBankOrCard: Int
    public let toImport: Int
    public let toMerge: Int
    public let keptYours: Int
    public let leftOut: Int
    public let alreadyImported: Int
  }
  public struct Applied: Codable, Sendable, Hashable {
    public let imported: Int
    public let merged: Int
    public let categoriesCreated: Int
  }
  public let committed: Bool
  public let applied: Applied?
  public let accounts: [Account]
  public let newCategories: [NewCategory]
  public let futureRows: Int
  public let totals: Totals
  public let unreadableRows: Int
  public let unreadableLines: [Int]
}

public struct OKResult: Codable, Sendable { public let ok: Bool }
public struct MessageResult: Codable, Sendable { public let message: String }
public struct SyncResult: Codable, Sendable {
  public let status: String
  public let message: String
}
public struct CreatedID: Codable, Sendable { public let id: Int }
public struct CreatedAccount: Codable, Sendable { public let id: String }
public struct HoldingsSaved: Codable, Sendable {
  public let ok: Bool
  public let count: Int
}
