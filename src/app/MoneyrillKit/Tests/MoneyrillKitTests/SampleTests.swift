import Foundation
import Testing

@testable import MoneyrillKit

func sample<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
  let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "TestData/samples"))
  return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

@Suite struct SampleTests {
  @Test func serverAndSignIn() throws {
    let health: Health = try sample("health")
    #expect(health.mode == "sandbox")
    let status: AuthStatus = try sample("auth-status")
    #expect(status.configured)
  }

  @Test func overview() throws {
    let overview: Overview = try sample("overview")
    #expect(!overview.accounts.isEmpty && !overview.balances.isEmpty && !overview.holdings.isEmpty)
    #expect(!overview.benchmarks.isEmpty)
    // Nothing fell through to `unknown`.
    #expect(overview.accounts.allSatisfy { $0.kind != .unknown && $0.source != .unknown })
  }

  @Test func transactions() throws {
    let page: TransactionPage = try sample("transactions")
    let rows = page.transactions
    #expect(rows.contains { $0.pending })
    #expect(rows.contains { $0.splits.count > 1 })
    #expect(rows.contains { $0.investment != nil && $0.activity == .investment })
    #expect(rows.contains { $0.source == .manual })
    #expect(rows.allSatisfy { $0.categorySource != .unknown && $0.activity != .unknown })
    let paged: TransactionPage = try sample("transactions-page")
    #expect(paged.nextCursor != nil)
  }

  @Test func categoriesRulesAndReports() throws {
    let categories: CategoryList = try sample("categories")
    #expect(categories.categories.allSatisfy { $0.type != .unknown })
    let rules: RuleList = try sample("rules")
    #expect(rules.rules.first?.conditions.merchant?.op == .contains)
    let cashFlow: CashFlowReport = try sample("report-cash-flow")
    #expect(!cashFlow.series.isEmpty)
    let spending: CategoryReport = try sample("report-categories")
    #expect(spending.type == .expense && !spending.slices.isEmpty)
    let flows: CashFlows = try sample("cash-flows")
    #expect(!flows.flows.isEmpty)
    let schedule: SyncSchedule = try sample("sync-schedule")
    #expect(!schedule.cron.isEmpty)
  }

  @Test func moneyNeverPassesThroughDouble() throws {
    let money = try JSONDecoder().decode([Money].self, from: Data(#"["0.10000000","0.2","-12840.00000000"]"#.utf8))
    #expect(money[0].value + money[1].value == Decimal(string: "0.3"))
    #expect(money[2].value == -12840)
    #expect(Money("12abc") == nil && Money("") == nil && Money("1,5") == nil)
  }

  @Test func newServerValuesDoNotBreakDecoding() throws {
    let kinds = try JSONDecoder().decode([AccountKind].self, from: Data(#"["cash","crypto"]"#.utf8))
    #expect(kinds == [.cash, .unknown])
  }
}
