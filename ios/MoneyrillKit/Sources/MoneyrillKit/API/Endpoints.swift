// One typed function per endpoint (server/routes/*). Connecting a bank (link, exchange, sandbox samples) is left to
// the web app on purpose.
import Foundation

public struct TransactionFilter: Sendable, Equatable {
  public var from: Day?
  public var to: Day?
  public var account: String?
  public var accounts: [String] = []
  public var category: Int?
  public var categories: [Int] = []
  public var merchant: String?
  public var type: CategoryType?
  public var q = ""
  public var hideInvestments = false
  public var limit = 100
  public var cursor: String?
  public init() {}

  var query: [(String, String?)] {
    let search = q.trimmingCharacters(in: .whitespacesAndNewlines)
    return [
      ("limit", String(limit)), ("q", search.isEmpty ? nil : search), ("account", account),
      ("category", category.map(String.init)), ("from", from?.iso), ("to", to?.iso), ("type", type?.rawValue),
      ("merchant", merchant), ("categories", list(categories.map(String.init))), ("accounts", list(accounts)),
      ("investments", hideInvestments ? "hide" : nil), ("cursor", cursor),
    ]
  }
}

public struct ReportQuery: Sendable, Equatable {
  public var from: Day?
  public var to: Day?
  public var accounts: [String] = []
  public var categories: [Int] = []
  public var merchant: String?
  public var interval: String?
  public var type: CategoryType?
  public var breakdownFrom: Day?
  public var breakdownTo: Day?
  public var today: Day?
  public init() {}

  var query: [(String, String?)] {
    [
      ("from", from?.iso), ("to", to?.iso), ("categories", list(categories.map(String.init))),
      ("accounts", list(accounts)), ("today", today?.iso), ("merchant", merchant), ("interval", interval),
      ("type", type?.rawValue), ("breakdownFrom", breakdownFrom?.iso), ("breakdownTo", breakdownTo?.iso),
    ]
  }
}

private func list(_ values: [String]) -> String? { values.isEmpty ? nil : values.joined(separator: ",") }

private struct RuleBody: Encodable {
  let conditions: RuleConditions
  let category_id: Int
  var rule_id: Int?
  var apply: Bool?
}
private struct DateBody: Encodable {
  let date: Change<Day>
  enum CodingKeys: String, CodingKey { case date }
  func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(date, forKey: .date)
  }
}

extension APIClient {
  private func path(_ parts: String...) -> String { parts.map(Self.encode).joined(separator: "/") }

  // MARK: Server and sign-in

  public func health() async throws -> Health { try await value("GET", "health") }

  /// Ask who the server is, and refuse production from a development build.
  public func verifyServer(allowsProduction: Bool) async throws -> Health {
    let health = try await health()
    try ServerAddress.check(health, allowsProduction: allowsProduction)
    return health
  }

  public func authStatus() async throws -> AuthStatus { try await value("GET", "auth/status") }

  public func signIn(passphrase: String) async throws {
    let _: OKResult = try await value("POST", "auth/login", body: ["passphrase": passphrase])
  }

  public func createPassphrase(_ passphrase: String) async throws {
    let _: OKResult = try await value("POST", "auth/setup", body: ["passphrase": passphrase])
  }

  public func changePassphrase(current: String, new: String) async throws {
    let _: OKResult = try await value("POST", "auth/passphrase", body: ["current": current, "passphrase": new])
  }

  public func signOut() async throws {
    let _: OKResult = try await value("POST", "auth/logout", body: [String: String]())
  }

  // MARK: Overview and accounts

  public func overview() async throws -> Overview { try await value("GET", "overview") }
  public func cashFlows() async throws -> CashFlows { try await value("GET", "investments/cash-flows") }

  /// nil returns to the automatic day.
  public func setCashFlowsFrom(_ date: Day?) async throws {
    let _: OKResult = try await value(
      "PUT", "investments/cash-flows-from", body: DateBody(date: date.map { .set($0) } ?? .clear))
  }

  public func createAccount(_ account: NewAccount) async throws -> CreatedAccount {
    try await value("POST", "accounts", body: account)
  }

  public func setIncluded(_ included: Bool, account id: String) async throws {
    let _: OKResult = try await value("PATCH", path("accounts", id), body: ["included": included])
  }

  public func setBalance(_ balance: String, account id: String) async throws {
    let _: OKResult = try await value("PATCH", path("accounts", id), body: ["balance": balance])
  }

  public func setHoldings(_ holdings: [ManualHoldingInput], account id: String) async throws -> HoldingsSaved {
    try await value("PUT", path("accounts", id, "holdings"), body: ["holdings": holdings])
  }

  // MARK: Sync and connections

  public func sync() async throws -> SyncResult { try await value("POST", "sync", body: [String: String]()) }
  public func syncSchedule() async throws -> SyncSchedule { try await value("GET", "sync/schedule") }

  public func setSyncSchedule(_ settings: ScheduleSettings) async throws -> SyncSchedule {
    try await value("PUT", "sync/schedule", body: settings)
  }

  public func resetSyncSchedule() async throws -> SyncSchedule {
    try await value("PUT", "sync/schedule", body: ["reset": true])
  }

  public func disconnect(connection id: String) async throws -> MessageResult {
    try await value("POST", path("connections", id, "disconnect"), body: [String: String]())
  }

  // MARK: Transactions

  public func transactions(_ filter: TransactionFilter) async throws -> TransactionPage {
    try await value("GET", "transactions", query: filter.query)
  }

  public func createTransaction(_ transaction: NewTransaction) async throws -> Transaction {
    try await value("POST", "transactions", body: transaction)
  }

  public func updateTransaction(_ id: String, _ change: TransactionChange) async throws -> Transaction {
    try await value("PATCH", path("transactions", id), body: change)
  }

  public func deleteTransaction(_ id: String) async throws {
    let _: OKResult = try await value("DELETE", path("transactions", id))
  }

  public func setSplits(_ parts: [SplitPart], transaction id: String) async throws -> Transaction {
    try await value("PUT", path("transactions", id, "splits"), body: ["splits": parts])
  }

  public func removeSplits(transaction id: String) async throws -> Transaction {
    try await value("DELETE", path("transactions", id, "splits"))
  }

  public func importMonarch(csv: String, commit: Bool) async throws -> MonarchSummary {
    struct Body: Encodable {
      let csv: String
      let commit: Bool
    }
    return try await value("POST", "transactions/import-monarch", body: Body(csv: csv, commit: commit))
  }

  // MARK: Categories

  public func categories() async throws -> CategoryList { try await value("GET", "categories") }

  public func createCategory(name: String, groupID: Int, emoji: String?) async throws -> CreatedID {
    try await value("POST", "categories", body: CategoryBody(name: name, group_id: groupID, emoji: emoji))
  }

  public func updateCategory(_ id: Int, name: String? = nil, groupID: Int? = nil, emoji: String? = nil) async throws {
    let body = CategoryBody(name: name, group_id: groupID, emoji: emoji)
    let _: OKResult = try await value("PATCH", "categories/\(id)", body: body)
  }

  public func deleteCategory(_ id: Int) async throws {
    let _: OKResult = try await value("DELETE", "categories/\(id)")
  }

  public func createCategoryGroup(name: String, type: CategoryType) async throws -> CreatedID {
    try await value("POST", "category-groups", body: ["name": name, "type": type.rawValue])
  }

  public func renameCategoryGroup(_ id: Int, name: String) async throws {
    let _: OKResult = try await value("PATCH", "category-groups/\(id)", body: ["name": name])
  }

  public func deleteCategoryGroup(_ id: Int) async throws {
    let _: OKResult = try await value("DELETE", "category-groups/\(id)")
  }

  // MARK: Rules

  public func rules() async throws -> RuleList { try await value("GET", "rules") }

  public func previewRule(_ conditions: RuleConditions, categoryID: Int, ruleID: Int? = nil) async throws
    -> RulePreview
  {
    try await value(
      "POST", "rules/preview", body: RuleBody(conditions: conditions, category_id: categoryID, rule_id: ruleID))
  }

  public func createRule(_ conditions: RuleConditions, categoryID: Int, apply: Bool) async throws -> RuleSaved {
    try await value("POST", "rules", body: RuleBody(conditions: conditions, category_id: categoryID, apply: apply))
  }

  public func updateRule(_ id: Int, _ conditions: RuleConditions, categoryID: Int, apply: Bool) async throws
    -> RuleSaved
  {
    try await value(
      "PATCH", "rules/\(id)", body: RuleBody(conditions: conditions, category_id: categoryID, apply: apply))
  }

  public func applyRule(_ id: Int) async throws -> RuleApplied {
    try await value("POST", "rules/\(id)/apply", body: [String: String]())
  }

  public func reorderRules(_ ids: [Int]) async throws -> RuleList {
    try await value("POST", "rules/order", body: ["ids": ids])
  }

  public func deleteRule(_ id: Int, revert: Bool) async throws -> RuleDeleted {
    try await value("DELETE", "rules/\(id)", query: [("revert", revert ? "true" : "false")])
  }

  // MARK: Reports and archive

  public func cashFlowReport(_ query: ReportQuery) async throws -> CashFlowReport {
    try await value("GET", "reports/cash-flow", query: query.query)
  }

  public func categoryReport(_ query: ReportQuery) async throws -> CategoryReport {
    try await value("GET", "reports/categories", query: query.query)
  }

  public func exportArchive() async throws -> Data { try await data("GET", "export") }
  public func exportAccountsCSV() async throws -> Data { try await data("GET", "export.csv") }

  /// The JSON archive exactly as chosen: the server validates it.
  public func importArchive(_ archive: Data) async throws -> MessageResult {
    try await value("POST", "import", body: try JSONDecoder().decode(JSONValue.self, from: archive))
  }
}

private struct CategoryBody: Encodable {
  let name: String?
  let group_id: Int?
  let emoji: String?
}

/// Any JSON, passed through. Numbers keep their value as Decimal.
enum JSONValue: Codable, Sendable {
  case null, bool(Bool), number(Decimal), string(String), array([JSONValue]), object([String: JSONValue])

  init(from decoder: any Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() {
      self = .null
    } else if let v = try? c.decode(Bool.self) {
      self = .bool(v)
    } else if let v = try? c.decode(Decimal.self) {
      self = .number(v)
    } else if let v = try? c.decode(String.self) {
      self = .string(v)
    } else if let v = try? c.decode([JSONValue].self) {
      self = .array(v)
    } else {
      self = .object(try c.decode([String: JSONValue].self))
    }
  }

  func encode(to encoder: any Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .null: try c.encodeNil()
    case .bool(let v): try c.encode(v)
    case .number(let v): try c.encode(v)
    case .string(let v): try c.encode(v)
    case .array(let v): try c.encode(v)
    case .object(let v): try c.encode(v)
    }
  }
}
