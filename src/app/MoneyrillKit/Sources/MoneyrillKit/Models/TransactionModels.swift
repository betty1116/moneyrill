// Mirrors the transaction and category shapes in src/web/types.ts.

public enum TransactionSource: String, OpenEnum { case plaid, monarch, manual, unknown }
public enum TransactionActivity: String, OpenEnum { case bank, investment, unknown }
public enum CategorySource: String, OpenEnum {
  case user, rule, auto
  case uncategorized = "none"
  case unknown
}
public enum CategoryType: String, OpenEnum { case income, expense, transfer, unknown }

public struct CategoryRef: Codable, Sendable, Hashable {
  public let id: Int
  public let name: String
  public let emoji: String?
  public let group: String
}

public struct Split: Codable, Sendable, Hashable, Identifiable {
  public let id: Int
  /** Provider sign, like the transaction: positive = money out. */
  public let amount: Money
  public let notes: String
  /** This part's own date; nil means the same date as the transaction. */
  public let date: Day?
  public let category: CategoryRef
}

public struct BrokerageDetail: Codable, Sendable, Hashable {
  public struct Security: Codable, Sendable, Hashable {
    public let symbol: String?
    public let name: String?
  }
  public let type: String
  public let subtype: String?
  public let quantity: Money
  public let price: Money?
  public let fees: Money?
  public let security: Security?
}

public struct Transaction: Codable, Sendable, Hashable, Identifiable {
  public let id: String
  public let accountID: String
  public let accountName: String
  public let accountMask: String?
  public let institution: String
  public let accountIncluded: Bool
  public let accountKind: AccountKind
  /** The date shown: your date if you changed it, otherwise the bank's. */
  public let date: Day
  public let providerDate: Day
  public let userDate: Day?
  /** Provider sign: positive = money out. */
  public let amount: Money
  public let currency: String
  public let name: String
  public let merchantName: String?
  public let pending: Bool
  public let notes: String
  public let category: CategoryRef?
  public let categorySource: CategorySource
  public let ruleID: RowID?
  public let source: TransactionSource
  public let splits: [Split]
  public let splitBalanced: Bool
  public let activity: TransactionActivity
  public let investment: BrokerageDetail?

  enum CodingKeys: String, CodingKey {
    case id, institution, date, amount, currency, name, pending, notes, category, source, splits, activity, investment
    case accountID = "account_id"
    case accountName = "account_name"
    case accountMask = "account_mask"
    case accountIncluded = "account_included"
    case accountKind = "account_kind"
    case providerDate = "provider_date"
    case userDate = "user_date"
    case merchantName = "merchant_name"
    case categorySource = "category_source"
    case ruleID = "rule_id"
    case splitBalanced = "split_balanced"
  }
}

public struct TransactionPage: Codable, Sendable {
  public let transactions: [Transaction]
  public let nextCursor: String?
  /** Only with a merchant filter: how many there are, ignoring paging. */
  public let total: Int?
}

public struct CategoryGroup: Codable, Sendable, Hashable, Identifiable {
  public let id: Int
  public let type: CategoryType
  public let name: String
  public let sortOrder: Int

  enum CodingKeys: String, CodingKey {
    case id, type, name
    case sortOrder = "sort_order"
  }
}

public struct Category: Codable, Sendable, Hashable, Identifiable {
  public let id: Int
  public let name: String
  public let emoji: String?
  public let groupID: Int
  public let groupName: String
  public let type: CategoryType
  public let key: String?
  public let sortOrder: Int
  public let transactionCount: Int

  enum CodingKeys: String, CodingKey {
    case id, name, emoji, type, key
    case groupID = "group_id"
    case groupName = "group_name"
    case sortOrder = "sort_order"
    case transactionCount = "transaction_count"
  }
}

public struct CategoryList: Codable, Sendable {
  public let groups: [CategoryGroup]
  public let categories: [Category]
}
