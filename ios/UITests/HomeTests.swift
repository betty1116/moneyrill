import XCTest

/// Home against the demo server's made-up data. Skipped without it.
final class HomeTests: XCTestCase {
  private static let demo = "http://localhost:3012"

  @MainActor
  private func signedIn() throws -> XCUIApplication {
    let passphrase = ProcessInfo.processInfo.environment["DEMO_PASSPHRASE"] ?? ""
    try XCTSkipIf(passphrase.isEmpty, "The demo server is not running.")
    let app = XCUIApplication()
    app.launchArguments = ["-ui-reset", "-ui-server", Self.demo]
    app.launch()
    let field = app.secureTextFields["passphrase"]
    XCTAssertTrue(field.waitForExistence(timeout: 20))
    field.tap()
    field.typeText(passphrase + "\n")
    XCTAssertTrue(app.buttons["netWorth"].waitForExistence(timeout: 30))
    let later = app.buttons["Not Now"]
    if later.waitForExistence(timeout: 3) { later.tap() }
    return app
  }

  @MainActor
  func testEveryRange() throws {
    let app = try signedIn()
    for range in ["3M", "YTD", "1Y", "All", "1M"] {
      let button = app.segmentedControls.buttons[range]
      button.tap()
      XCTAssertTrue(button.isSelected, range)
      XCTAssertTrue(app.buttons["netWorth"].exists, range)
    }
    XCTAssertFalse(app.segmentedControls.buttons["1W"].exists)
  }

  @MainActor
  func testPrivateModeLeavesNoAmountOnThePage() throws {
    let app = try signedIn()
    XCTAssertTrue(app.buttons["netWorth"].label.hasPrefix("Net worth, $"))
    app.buttons["netWorth"].tap()
    XCTAssertEqual(app.buttons["netWorth"].label, "Net worth. Amount hidden")
    // The chart's marks are part of what must go: they give the net worth away.
    // The old ones fade out first.
    sleep(1)
    let painted = try Screen.read(app.screenshot().image).filter { $0.contains(/\$\d/) }
    XCTAssertEqual(painted, [])
    let amounts = NSPredicate(format: "label MATCHES %@", ".*[$][0-9].*")
    for _ in 0..<5 {
      XCTAssertEqual(app.staticTexts.matching(amounts).count, 0)
      XCTAssertEqual(app.buttons.matching(amounts).count, 0)
      app.swipeUp()
    }
  }

  @MainActor
  func testHidingAndReorderingCardsIsRemembered() throws {
    let app = try signedIn()
    app.buttons["Settings"].firstMatch.tap()
    app.buttons["Display"].tap()
    app.buttons["Customize Home"].tap()
    let month = app.switches["This month"].firstMatch
    XCTAssertTrue(month.waitForExistence(timeout: 10))
    month.switches.firstMatch.tap()
    // Drag "Recent transactions" to the top by its handle.
    let handle = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder Recent")).firstMatch
    let first = app.cells.element(boundBy: 0)
    handle.press(forDuration: 0.5, thenDragTo: first)
    app.buttons["Done"].firstMatch.tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["Done"].firstMatch.tap()

    app.terminate()
    app.launchArguments = []
    app.launch()
    let recent = app.otherElements["card Recent transactions"]
    XCTAssertTrue(recent.waitForExistence(timeout: 30))
    let assets = app.otherElements["card Assets and debt"]
    XCTAssertLessThan(recent.frame.minY, assets.frame.minY, "the dragged card is still first")
    XCTAssertFalse(app.otherElements["card This month"].exists, "the hidden card stays hidden")
  }

  @MainActor
  func testTheSpendingTrendOffersEveryComparison() throws {
    let app = try signedIn()
    app.buttons["Settings"].firstMatch.tap()
    app.buttons["Display"].tap()
    app.buttons["Customize Home"].tap()
    let spending = app.switches["Spending trend"].firstMatch
    for _ in 0..<3 where !spending.exists { app.swipeUp() }
    spending.switches.firstMatch.tap()
    app.buttons["Done"].firstMatch.tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["Done"].firstMatch.tap()

    var current = "This month vs. last month"
    let menu = { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", current)).firstMatch }
    for _ in 0..<8 where !menu().isHittable { app.swipeUp(velocity: .slow) }
    for mode in [
      "This week vs. last week", "This month vs. last year", "This month vs. average month", "This year vs. last year",
      "This month vs. last month",
    ] {
      menu().tap()
      app.buttons[mode].tap()
      current = mode
      XCTAssertTrue(menu().waitForExistence(timeout: 10), mode)
    }
  }
}
