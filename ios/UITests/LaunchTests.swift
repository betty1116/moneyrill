import XCTest

final class LaunchTests: XCTestCase {
  @MainActor
  func testShowsTheWordmark() {
    let app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.staticTexts["Moneyrill"].waitForExistence(timeout: 10))
  }
}
