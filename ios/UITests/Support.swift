import XCTest

/// Signing in to the demo server, shared by the UI tests.
@MainActor
enum Demo {
  static let server = "http://localhost:3012"

  static var passphrase: String { ProcessInfo.processInfo.environment["DEMO_PASSPHRASE"] ?? "" }

  /// Starts fresh and signs in. Skips the test when the demo server is not running.
  static func open(tab name: String, dataset: String? = nil) throws -> XCUIApplication {
    try XCTSkipIf(passphrase.isEmpty, "The demo server is not running.")
    let app = XCUIApplication()
    app.launchArguments = ["-ui-reset", "-ui-server", server] + (dataset.map { ["-ui-dataset", $0] } ?? [])
    app.launch()
    let field = app.secureTextFields["passphrase"]
    XCTAssertTrue(field.waitForExistence(timeout: 20))
    field.tap()
    field.typeText(passphrase + "\n")
    let tab = app.tabBars.buttons[name]
    XCTAssertTrue(tab.waitForExistence(timeout: 30))
    let later = app.buttons["Not Now"]
    if later.waitForExistence(timeout: 3) { later.tap() }
    tab.tap()
    return app
  }

  /// Swipes until the element can be tapped.
  static func reach(_ element: XCUIElement, in app: XCUIApplication, down: Bool = false, tries: Int = 10) {
    for _ in 0..<tries where !(element.exists && element.isHittable) {
      if down { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
    }
  }
}
