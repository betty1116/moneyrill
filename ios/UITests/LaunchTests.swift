import XCTest

final class LaunchTests: XCTestCase {
  @MainActor
  func testAFreshInstallAsksForTheServer() {
    let app = XCUIApplication()
    app.launchArguments = ["-ui-reset"]
    app.launch()
    XCTAssertTrue(app.staticTexts["Moneyrill"].waitForExistence(timeout: 20))
    XCTAssertEqual(app.textFields["server"].value as? String, "http://localhost:3002")
  }

  @MainActor
  func testRefusesPlainHttpToAnotherMachine() {
    let app = XCUIApplication()
    app.launchArguments = ["-ui-reset"]
    app.launch()
    let field = app.textFields["server"]
    XCTAssertTrue(field.waitForExistence(timeout: 20))
    // Tap past the end of the text, then rub it out.
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
    let old = (field.value as? String)?.count ?? 0
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old) + "http://money.example.test\n")
    XCTAssertTrue(app.staticTexts["error"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["error"].label.contains("https://"))
  }

  @MainActor
  func testAServerThatIsDownOffersRetry() {
    let app = XCUIApplication()
    // Nothing listens on this port.
    app.launchArguments = ["-ui-reset", "-ui-server", "http://localhost:3999"]
    app.launch()
    let retry = app.buttons["Retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 30))
    retry.tap()
    XCTAssertTrue(retry.waitForExistence(timeout: 30))
    XCTAssertTrue(app.buttons["Use a different server"].exists)
  }
}
