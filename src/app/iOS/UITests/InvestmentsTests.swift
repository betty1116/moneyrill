import XCTest

final class InvestmentsTests: XCTestCase {
  @MainActor
  func testOneAccountChangesTheWordingAndPrivateModeHidesDollars() throws {
    let app = try Demo.open(tab: "Investments")
    func element(_ text: String) -> XCUIElement {
      app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
    XCTAssertTrue(element("Contributed").waitForExistence(timeout: 20))
    app.buttons["accountPicker"].tap()
    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Roth")).firstMatch.tap()
    // A tap outside closes the menu.
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.95)).tap()
    XCTAssertTrue(element("value change").waitForExistence(timeout: 10))
    XCTAssertFalse(element("Contributed").exists)
    XCTAssertTrue(element("Portfolio value · 1 of 2 accounts").exists, "the card says what it covers")

    app.buttons["Settings"].firstMatch.tap()
    app.buttons["Display"].tap()
    app.switches["Private mode"].firstMatch.switches.firstMatch.tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["Done"].firstMatch.tap()
    let dollars = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", ".*\\$[0-9].*"))
    XCTAssertEqual(dollars.count, 0, "no dollar figure in Private mode")
  }

  @MainActor
  func testTheRangeIsUnderTheChartAndAllAccountsComesBack() throws {
    let app = try Demo.open(tab: "Investments")
    func element(_ text: String) -> XCUIElement {
      app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
    let range = app.segmentedControls.buttons["1Y"].firstMatch
    XCTAssertTrue(range.waitForExistence(timeout: 20))
    XCTAssertGreaterThan(range.frame.minY, element("Counted from").frame.maxY + 100)
    XCTAssertTrue(range.isHittable, "on screen without scrolling")
    let holding = app.buttons.matching(identifier: "holding").firstMatch
    Demo.reach(holding, in: app)
    XCTAssertTrue(holding.label.contains("of the portfolio"), holding.label)
    XCTAssertFalse(element("Allocation").exists)
    Demo.reach(range, in: app, down: true)
    range.tap()
    XCTAssertTrue(element("1Y return").waitForExistence(timeout: 10))

    func pick(_ name: String) {
      app.buttons["accountPicker"].tap()
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.tap()
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.95)).tap()
    }
    pick("Roth")
    XCTAssertTrue(element("1 of 2 accounts").waitForExistence(timeout: 10))
    pick("All accounts")
    XCTAssertTrue(element("1 of 2 accounts").waitForNonExistence(timeout: 10))
  }
}
