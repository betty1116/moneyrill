import XCTest

final class LaunchTests: XCTestCase {
  /// Fresh, with a code for the camera to "see" (the Simulator has none).
  @MainActor
  private func launch(seeing code: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-ui-reset", "-ui-scan", code]
    app.launch()
    return app
  }

  @MainActor
  func testAFreshInstallOffersToScanOrType() {
    let app = launch(seeing: "nothing")
    XCTAssertTrue(app.buttons["Scan the code"].waitForExistence(timeout: 20))
    app.buttons["Type the address instead"].tap()
    let field = app.textFields["server"]
    XCTAssertTrue(field.waitForExistence(timeout: 10))
    XCTAssertEqual(field.value as? String, "http://localhost:3002")
    app.buttons["Scan the code instead"].tap()
    XCTAssertTrue(app.buttons["Scan the code"].waitForExistence(timeout: 10))
  }

  @MainActor
  func testWithoutACameraTheAddressIsTyped() {
    let app = XCUIApplication()
    app.launchArguments = ["-ui-reset"]
    app.launch()
    XCTAssertTrue(app.textFields["server"].waitForExistence(timeout: 20))
    XCTAssertFalse(app.buttons["Scan the code instead"].exists)
  }

  @MainActor
  func testACodeThatIsNotAnAddressIsRefused() {
    let app = launch(seeing: "WIFI:S:cafe;;")
    XCTAssertTrue(app.buttons["Scan the code"].waitForExistence(timeout: 20))
    app.buttons["Scan the code"].tap()
    let hint = app.staticTexts["scanHint"]
    XCTAssertTrue(hint.waitForExistence(timeout: 10))
    XCTAssertTrue(hint.label.contains("not a Moneyrill code"))
    app.buttons["Cancel"].tap()
    XCTAssertTrue(app.buttons["Scan the code"].waitForExistence(timeout: 10))
  }

  @MainActor
  func testAScannedServerThatIsDownSaysSo() {
    let app = launch(seeing: "http://localhost:3999")
    XCTAssertTrue(app.buttons["Scan the code"].waitForExistence(timeout: 20))
    app.buttons["Scan the code"].tap()
    XCTAssertTrue(app.staticTexts["error"].waitForExistence(timeout: 30))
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
