// Against the running demo server (./src/app/scripts/demo-server.sh start); skipped when it is not there.
import Foundation
import Testing

@testable import MoneyrillKit

/// src/app/.demo/passphrase, found from this file's place in the repository.
private let demoPassphrase: String? = {
  var folder = URL(filePath: #filePath)
  for _ in 0..<4 { folder.deleteLastPathComponent() }
  return try? String(contentsOf: folder.appending(path: ".demo/passphrase"), encoding: .utf8)
}()

@Test(.enabled(if: demoPassphrase != nil, "demo server not running"))
func demoServerAnswersEveryRead() async throws {
  let api = APIClient(server: try ServerAddress("http://localhost:3012"), store: MemorySessionStore())
  _ = try await api.verifyServer(allowsProduction: false)
  await #expect(throws: APIError.self) { _ = try await api.overview() }
  try await api.signIn(passphrase: try #require(demoPassphrase))
  #expect(try await api.authStatus().authenticated)

  let overview = try await api.overview()
  #expect(!overview.accounts.isEmpty)
  var filter = TransactionFilter()
  filter.limit = 2
  let first = try await api.transactions(filter)
  filter.cursor = first.nextCursor
  let second = try await api.transactions(filter)
  #expect(Set(first.transactions.map(\.id)).isDisjoint(with: second.transactions.map(\.id)))
  _ = try await api.categories()
  _ = try await api.rules()
  _ = try await api.cashFlows()
  _ = try await api.syncSchedule()
  _ = try await api.cashFlowReport(ReportQuery())
  var spending = ReportQuery()
  spending.type = .expense
  _ = try await api.categoryReport(spending)
  #expect(!(try await api.exportAccountsCSV()).isEmpty)
  try await api.signOut()
  #expect(await api.hasSession == false)
}

/// The plan's speed limit for the whole page model on the full demo data, measured in a release build.
@Test(.enabled(if: demoPassphrase != nil, "demo server not running"))
func derivesTheFullOverviewQuickly() async throws {
  let api = APIClient(server: try ServerAddress("http://localhost:3012"), store: MemorySessionStore())
  try await api.signIn(passphrase: try #require(demoPassphrase))
  let overview = try await api.overview()
  let flows = try await api.cashFlows()
  var input = DerivedInput()
  input.homePeriod = "ALL"
  let clock = ContinuousClock()
  let time = clock.measure { _ = Derived.compute(overview, flows, input) }
  print("Derived.compute on \(overview.balances.count) balances and \(overview.holdings.count) holdings: \(time)")
  #if !DEBUG
    #expect(time < .milliseconds(100))
  #endif
}
