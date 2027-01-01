import XCTest

/// Takes the App Store screenshots from the demo server's made-up data. Run by `scripts/screenshots.sh`; skipped otherwise.
final class ScreenshotTests: XCTestCase {
  @MainActor func testTakeTheScreenshots() throws {
    let folder = ProcessInfo.processInfo.environment["SCREENSHOTS_DIR"] ?? ""
    try XCTSkipIf(folder.isEmpty, "Only for scripts/screenshots.sh.")
    func take(_ name: String) throws {
      sleep(2) // charts and fades settle
      try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: folder).appending(path: name + ".png"))
    }
    // Nothing that is empty early in a month or a year, whatever day this runs: Home without its two cards about this
    // month (as in Customize Home) and all-time reports. Quoted, or the launch argument is read as a property list.
    let home = #"{"v":2,"order":["investments","assets","transactions"],"hidden":["month","categories","spending","accounts"]}"#
    let options = ["-ui-no-badge", "-moneyrill.home", "\"" + home.replacing("\"", with: "\\\"") + "\"", "-moneyrill.theme"]

    let app = try Demo.open(tab: "Home", arguments: options + ["light"])
    XCTAssertTrue(app.buttons["netWorth"].waitForExistence(timeout: 20))
    XCTAssertFalse(app.staticTexts["demo"].exists)
    XCTAssertFalse(app.otherElements["card This month"].exists)
    app.segmentedControls.buttons["1Y"].firstMatch.tap()
    try take("1-home")

    app.tabBars.buttons["Investments"].tap()
    let range = app.segmentedControls.buttons["1Y"].firstMatch
    XCTAssertTrue(range.waitForExistence(timeout: 20))
    range.tap()
    app.buttons["accountPicker"].tap()
    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Individual")).firstMatch.tap()
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.95)).tap() // closes the menu
    try take("2-investments")

    app.tabBars.buttons["Reports"].tap()
    let spending = app.buttons["Spending"].firstMatch
    XCTAssertTrue(spending.waitForExistence(timeout: 20))
    spending.tap()
    app.buttons["reportDate"].tap()
    app.buttons["All time"].firstMatch.tap()
    app.buttons["Apply"].tap()
    XCTAssertTrue(app.buttons.matching(identifier: "slice").firstMatch.waitForExistence(timeout: 20))
    try take("3-reports")

    app.tabBars.buttons["Transactions"].tap()
    XCTAssertTrue(app.buttons.matching(identifier: "transaction").firstMatch.waitForExistence(timeout: 20))
    try take("4-transactions")

    app.tabBars.buttons["Accounts"].tap()
    try take("5-accounts")

    // Still signed in; dark, with every amount hidden.
    app.terminate()
    app.launchArguments = options + ["dark"]
    app.launch()
    XCTAssertTrue(app.buttons["netWorth"].waitForExistence(timeout: 30))
    app.buttons["netWorth"].tap()
    XCTAssertEqual(app.buttons["netWorth"].label, "Net worth. Amount hidden")
    app.segmentedControls.buttons["1Y"].firstMatch.tap()
    try take("6-private")
  }
}
