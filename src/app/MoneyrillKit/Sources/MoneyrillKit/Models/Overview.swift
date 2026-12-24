// Mirrors src/web/types.ts and the overview query in src/server/internal/overview.

public enum AccountKind: String, OpenEnum { case cash, credit, investment, loan, unknown }

/// Where an account's data comes from. `unknown` covers imports under another name (shown as "Imported").
public enum AccountSource: String, OpenEnum {
  case plaidProduction = "plaid_production"
  case plaidSandbox = "plaid_sandbox"
  case simulated, manual, imported, unknown
}

public struct Health: Codable, Sendable, Equatable {
  public struct Version: Codable, Sendable, Equatable {
    public let commit: String
    public let builtAt: String?
  }
  public let ok: Bool
  public let mode: String
  public let version: Version
}

public struct AuthStatus: Codable, Sendable, Equatable {
  public let configured: Bool
  public let authenticated: Bool
}

public struct Account: Codable, Sendable, Hashable, Identifiable {
  public let id: String
  public let connectionID: String?
  public let name: String
  public let institution: String
  public let kind: AccountKind
  public let currency: String
  public let mask: String?
  public let included: Bool
  public let source: AccountSource
  public let lastSynced: String?
  public let lastError: String?
  public let providerAsOf: String?
  public let holdingsAsOf: Day?
  public let balance: Money?
  public let balanceAdjustment: Money?
  public let balanceDate: Day?
  public let provenance: String?

  enum CodingKeys: String, CodingKey {
    case id, name, institution, kind, currency, mask, included, source, balance, provenance
    case connectionID = "connection_id"
    case lastSynced = "last_synced"
    case lastError = "last_error"
    case providerAsOf = "provider_as_of"
    case holdingsAsOf = "holdings_as_of"
    case balanceAdjustment = "balance_adjustment"
    case balanceDate = "balance_date"
  }
}

public struct BalanceSnapshot: Codable, Sendable, Hashable {
  public let accountID: String
  public let date: Day
  public let currentBalance: Money?
  public let provenance: String

  enum CodingKeys: String, CodingKey {
    case date, provenance
    case accountID = "account_id"
    case currentBalance = "current_balance"
  }
}

public struct Holding: Codable, Sendable, Hashable {
  public let accountID: String
  public let securityID: String
  public let date: Day
  public let quantity: Money?
  public let price: Money?
  public let value: Money?
  public let costBasis: Money?
  public let symbol: String?
  public let name: String
  public let assetClass: String
  public let provenance: String

  enum CodingKeys: String, CodingKey {
    case date, quantity, price, value, symbol, name, provenance
    case accountID = "account_id"
    case securityID = "security_id"
    case costBasis = "cost_basis"
    case assetClass = "asset_class"
  }
}

public struct SecurityPrice: Codable, Sendable, Hashable {
  public let symbol: String
  public let date: Day
  public let close: Money
}

public struct Benchmark: Codable, Sendable, Hashable {
  public let symbol: String
  public let date: Day
  public let level: Money
  public let provenance: String
}

public struct Connection: Codable, Sendable, Hashable, Identifiable {
  public let id: String
  public let institution: String
  public let products: [String]
  public let environment: String
  public let disconnectedAt: String?
  public let lastSynced: String?
  public let lastError: String?
  public let consentExpiresAt: String?
  public let createdAt: String?

  enum CodingKeys: String, CodingKey {
    case id, institution, products, environment
    case disconnectedAt = "disconnected_at"
    case lastSynced = "last_synced"
    case lastError = "last_error"
    case consentExpiresAt = "consent_expires_at"
    case createdAt = "created_at"
  }
}

public struct SyncRun: Codable, Sendable, Hashable, Identifiable {
  public let id: RowID
  public let startedAt: String?
  public let finishedAt: String?
  public let status: String
  public let message: String

  enum CodingKeys: String, CodingKey {
    case id, status, message
    case startedAt = "started_at"
    case finishedAt = "finished_at"
  }
}

public struct NetWorthPoint: Codable, Sendable, Hashable {
  public let date: Day
  public let netWorth: Money

  enum CodingKeys: String, CodingKey {
    case date
    case netWorth = "net_worth"
  }
}

public struct Overview: Codable, Sendable {
  public let accounts: [Account]
  public let balances: [BalanceSnapshot]
  public let holdings: [Holding]
  public let prices: [SecurityPrice]
  public let benchmarks: [Benchmark]
  public let runs: [SyncRun]
  public let connections: [Connection]
  /** Merged imported and live daily totals; empty unless totals were imported. */
  public let netWorth: [NetWorthPoint]
  public let mode: String
  public let environment: String
  public let hasSandboxKeys: Bool
  public let hasPlaidKeys: Bool
}

public struct CashFlows: Codable, Sendable, Equatable {
  public struct Flow: Codable, Sendable, Hashable {
    public let date: Day
    public let amount: Money
  }
  public let flows: [Flow]
  public let from: Day?
  public let autoFrom: Day?
  public let override: Day?

  enum CodingKeys: String, CodingKey {
    case flows, from, override
    case autoFrom = "auto_from"
  }
}
