import XCTest

/// Accounts against the demo server's made-up data. Skipped without it.
final class AccountsTests: XCTestCase {
  private static let demo = "http://localhost:3012"

  @MainActor
  func testShowingOneKindOfAccountLeavesTheTotalAlone() throws {
    let app = try Demo.open(tab: "Accounts")
    let net = app.descendants(matching: .any).matching(identifier: "accountsNet").firstMatch
    XCTAssertTrue(net.waitForExistence(timeout: 20))
    let total = net.label
    let investments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Investments ")).firstMatch
    XCTAssertTrue(investments.exists)

    app.buttons["accountFilter"].tap()
    app.buttons["Cash"].firstMatch.tap()
    XCTAssertTrue(investments.waitForNonExistence(timeout: 10))
    XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Cash ")).firstMatch.exists)
    XCTAssertEqual(net.label, total)
    // Adding an account is at the end of the list, filtered or not.
    XCTAssertTrue(app.buttons["Add an account"].waitForExistence(timeout: 5))

    app.buttons["accountFilter"].tap()
    app.buttons["All accounts"].firstMatch.tap()
    XCTAssertTrue(investments.waitForExistence(timeout: 10))
  }

  @MainActor
  func testExcludingAnAccountChangesNetWorthAndBack() throws {
    let passphrase = ProcessInfo.processInfo.environment["DEMO_PASSPHRASE"] ?? ""
    try XCTSkipIf(passphrase.isEmpty, "The demo server is not running.")
    let app = XCUIApplication()
    app.launchArguments = ["-ui-reset", "-ui-server", Self.demo]
    app.launch()
    let field = app.secureTextFields["passphrase"]
    XCTAssertTrue(field.waitForExistence(timeout: 20))
    field.tap()
    field.typeText(passphrase + "\n")
    let tab = app.tabBars.buttons["Accounts"]
    XCTAssertTrue(tab.waitForExistence(timeout: 30))
    let later = app.buttons["Not Now"]
    if later.waitForExistence(timeout: 3) { later.tap() }
    tab.tap()

    let net = app.descendants(matching: .any).matching(identifier: "accountsNet").firstMatch
    XCTAssertTrue(net.waitForExistence(timeout: 20))
    let before = net.label

    let row = app.descendants(matching: .any).matching(identifier: "account").firstMatch
    for _ in 0..<5 where !row.isHittable { app.swipeUp(velocity: .slow) }
    row.tap()
    let include = app.switches["Include in net worth"].firstMatch
    for _ in 0..<12 where !include.isHittable { app.swipeUp() }
    include.switches.firstMatch.tap()
    XCTAssertTrue(app.staticTexts["Net worth recalculated"].waitForExistence(timeout: 15))
    XCTAssertEqual(include.value as? String, "0")
    app.navigationBars.buttons.firstMatch.tap()
    for _ in 0..<5 where !net.isHittable { app.swipeDown() }
    XCTAssertNotEqual(net.label, before, "the excluded account no longer counts")

    for _ in 0..<5 where !row.isHittable { app.swipeUp(velocity: .slow) }
    let excluded = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Excluded"))
    for _ in 0..<8 where !excluded.firstMatch.isHittable { app.swipeUp(velocity: .slow) }
    excluded.firstMatch.tap()
    for _ in 0..<12 where !include.isHittable { app.swipeUp() }
    include.switches.firstMatch.tap()
    XCTAssertTrue(app.staticTexts["Net worth recalculated"].waitForExistence(timeout: 15))
    app.navigationBars.buttons.firstMatch.tap()
    for _ in 0..<8 where !net.isHittable { app.swipeDown() }
    XCTAssertEqual(net.label, before)
  }

  /// A hand-kept account is made on the demo server first: the sample data has none.
  @MainActor
  func testEditingABalanceAndTypingInHoldings() async throws {
    let passphrase = ProcessInfo.processInfo.environment["DEMO_PASSPHRASE"] ?? ""
    try XCTSkipIf(passphrase.isEmpty, "The demo server is not running.")
    let name = "Test brokerage \(Int.random(in: 1000...9999))"
    let session = URLSession(configuration: .ephemeral)
    try await post(session, "auth/login", ["passphrase": passphrase])
    try await post(session, "accounts", ["name": name, "kind": "investment", "balance": "500"])

    let app = XCUIApplication()
    app.launchArguments = ["-ui-reset", "-ui-server", Self.demo, "-ui-dataset", "connected"]
    app.launch()
    let field = app.secureTextFields["passphrase"]
    XCTAssertTrue(field.waitForExistence(timeout: 20))
    field.tap()
    field.typeText(passphrase + "\n")
    let tab = app.tabBars.buttons["Accounts"]
    XCTAssertTrue(tab.waitForExistence(timeout: 30))
    let later = app.buttons["Not Now"]
    if later.waitForExistence(timeout: 3) { later.tap() }
    tab.tap()
    let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    for _ in 0..<8 where !row.isHittable { app.swipeUp(velocity: .slow) }
    row.tap()

    // Holdings.
    let add = app.buttons["Add holdings"]
    for _ in 0..<8 where !add.isHittable { app.swipeUp(velocity: .slow) }
    add.tap()
    for (placeholder, value) in [("Symbol", "TEST"), ("Name", "Test fund"), ("Shares", "4"), ("Price", "25")] {
      let input = app.textFields[placeholder]
      input.tap()
      input.typeText(value)
    }
    app.buttons["Save"].tap()
    XCTAssertTrue(app.buttons["Edit holdings"].waitForExistence(timeout: 15))

    // Balance.
    let balance = app.textFields["balance"]
    for _ in 0..<10 where !balance.isHittable { app.swipeUp(velocity: .slow) }
    balance.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
    let old = (balance.value as? String)?.count ?? 0
    balance.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old) + "750.25")
    app.buttons["Save balance"].tap()
    let saved = app.staticTexts["Balance saved and net worth recalculated"]
    XCTAssertTrue(saved.waitForExistence(timeout: 15))
    let amount = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "$750.25")).firstMatch
    for _ in 0..<10 where !amount.exists { app.swipeDown() }
    XCTAssertTrue(amount.exists)
  }

  @MainActor
  private func post(_ session: URLSession, _ path: String, _ body: [String: String]) async throws {
    var request = URLRequest(url: URL(string: "\(Self.demo)/api/\(path)")!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (_, response) = try await session.data(for: request)
    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, path)
  }

  @MainActor
  func testSearchFindsAnAccount() throws {
    let app = try Demo.open(tab: "Accounts")
    let rows = app.descendants(matching: .any).matching(identifier: "account")
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
    app.textFields["search"].tap()
    app.textFields["search"].typeText("Roth")
    let others = rows.matching(NSPredicate(format: "NOT label CONTAINS %@", "Roth"))
    wait(for: [expectation(for: NSPredicate(format: "count == 0"), evaluatedWith: others)], timeout: 10)
    XCTAssertTrue(rows.firstMatch.exists)
  }
}
