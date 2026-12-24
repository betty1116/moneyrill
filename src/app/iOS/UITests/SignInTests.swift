import XCTest

/// Against the demo server (./src/app/scripts/demo-server.sh start); test.sh passes its passphrase in. Skipped without it.
final class SignInTests: XCTestCase {
  private static let demo = "http://localhost:3012"

  @MainActor
  func testSignInStaysAndSignOutForgets() throws {
    let passphrase = ProcessInfo.processInfo.environment["DEMO_PASSPHRASE"] ?? ""
    try XCTSkipIf(passphrase.isEmpty, "The demo server is not running.")

    let app = XCUIApplication()
    app.launchArguments = ["-ui-reset", "-ui-server", Self.demo]
    app.launch()

    let field = app.secureTextFields["passphrase"]
    XCTAssertTrue(field.waitForExistence(timeout: 20))
    field.tap()
    field.typeText("certainly not the passphrase\n")
    XCTAssertTrue(app.staticTexts["error"].waitForExistence(timeout: 20), "a wrong passphrase says why")

    // A secure field starts over when typed into again after losing focus, but not while it keeps it.
    field.tap()
    let typed = (field.value as? String)?.count ?? 0
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed) + passphrase + "\n")
    let accounts = app.tabBars.buttons["Accounts"]
    XCTAssertTrue(accounts.waitForExistence(timeout: 30))
    dismissPasswordOffer(app)
    XCTAssertTrue(app.staticTexts["staging"].exists || app.otherElements["staging"].exists)

    // Private mode and the session both survive a relaunch.
    let net = app.buttons["netWorth"]
    XCTAssertTrue(net.waitForExistence(timeout: 20))
    net.tap()
    XCTAssertTrue(net.label.contains("Amount hidden"))
    app.terminate()
    app.launchArguments = []
    app.launch()
    XCTAssertTrue(accounts.waitForExistence(timeout: 30), "still signed in")
    XCTAssertTrue(net.waitForExistence(timeout: 20))
    XCTAssertTrue(net.label.contains("Amount hidden"), "Private mode is remembered")

    app.buttons["Settings"].firstMatch.tap()
    let signOut = app.buttons["Sign out"]
    XCTAssertTrue(signOut.waitForExistence(timeout: 10))
    signOut.tap()
    XCTAssertTrue(field.waitForExistence(timeout: 20))
    app.terminate()
    app.launch()
    XCTAssertTrue(field.waitForExistence(timeout: 20), "still signed out")
  }

  @MainActor
  func testAScannedCodeLeadsToSignIn() throws {
    try XCTSkipIf((ProcessInfo.processInfo.environment["DEMO_PASSPHRASE"] ?? "").isEmpty, "The demo server is not running.")
    let app = XCUIApplication()
    app.launchArguments = ["-ui-reset", "-ui-scan", Self.demo]
    app.launch()
    XCTAssertTrue(app.buttons["Scan the code"].waitForExistence(timeout: 20))
    app.buttons["Scan the code"].tap()
    XCTAssertTrue(app.secureTextFields["passphrase"].waitForExistence(timeout: 20))
    XCTAssertEqual(app.staticTexts["serverHost"].label, "localhost", "says whose passphrase it asks for")
  }

  /// iOS may offer to save the passphrase.
  @MainActor
  private func dismissPasswordOffer(_ app: XCUIApplication) {
    let later = app.buttons["Not Now"]
    if later.waitForExistence(timeout: 3) { later.tap() }
  }
}
