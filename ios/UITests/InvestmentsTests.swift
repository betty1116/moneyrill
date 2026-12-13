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

    app.buttons["Settings"].firstMatch.tap()
    app.buttons["Display"].tap()
    app.switches["Private mode"].firstMatch.switches.firstMatch.tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["Done"].firstMatch.tap()
    let dollars = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", ".*\\$[0-9].*"))
    XCTAssertEqual(dollars.count, 0, "no dollar figure in Private mode")
  }
}
