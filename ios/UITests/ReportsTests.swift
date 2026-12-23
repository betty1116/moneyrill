import XCTest

final class ReportsTests: XCTestCase {
  @MainActor
  func testHomeToCategoryToTransactionAndTheReportFollowsTheChange() throws {
    let app = try Demo.open(tab: "Home")
    let category = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "category ")).firstMatch
    Demo.reach(category, in: app, tries: 20)
    category.tap()

    let row = app.buttons.matching(identifier: "transaction").matching(
      NSPredicate(format: "NOT label CONTAINS %@", "Pending")
    ).firstMatch
    Demo.reach(row, in: app)
    XCTAssertTrue(row.exists)
    let label = row.label
    row.tap()
    // An earlier run on the same demo data may have moved it to Gifts already.
    let other = label.contains("Gifts") ? "Shopping" : "Gifts"
    let button = app.buttons["category"]
    Demo.reach(button, in: app)
    button.tap()
    let search = app.searchFields["Find a category"]
    XCTAssertTrue(search.waitForExistence(timeout: 5))
    search.tap()
    search.typeText(other)
    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", other)).firstMatch.tap()
    XCTAssertTrue(
      app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "category", other)).firstMatch
        .waitForExistence(timeout: 15))
    app.buttons["Done"].firstMatch.tap()
    // It belongs to another category now, so this one's list no longer has it.
    XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
      .waitForNonExistence(timeout: 20))
  }

  @MainActor
  func testThePagesAndTheirDateRange() throws {
    let app = try Demo.open(tab: "Reports")
    func text(_ value: String) -> XCUIElement {
      app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
    }
    XCTAssertTrue(app.buttons["reportDate"].waitForExistence(timeout: 20))
    Demo.reach(text("Total income"), in: app)
    XCTAssertTrue(text("Total income").exists)
    Demo.reach(app.buttons["Spending"].firstMatch, in: app, down: true)
    app.buttons["Spending"].firstMatch.tap()
    let slice = app.buttons.matching(identifier: "slice").firstMatch
    XCTAssertTrue(slice.waitForExistence(timeout: 20))
    app.buttons["reportDate"].tap()
    app.buttons["All time"].firstMatch.tap()
    app.buttons["Apply"].tap()
    XCTAssertTrue(app.buttons["reportDate"].waitForExistence(timeout: 10))
    Demo.reach(slice, in: app)
    slice.tap()
    // The category's page has the same controls as Reports.
    let interval = app.buttons.matching(identifier: "historyInterval").firstMatch
    XCTAssertTrue(interval.waitForExistence(timeout: 20))
    XCTAssertTrue(app.buttons["reportDate"].firstMatch.label.contains("All time"))
    interval.tap()
    app.buttons["Quarterly"].firstMatch.tap()
    XCTAssertTrue(app.buttons.matching(
      NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "historyInterval", "Quarterly")).firstMatch
      .waitForExistence(timeout: 10))
    app.buttons["reportFilters"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Apply"].waitForExistence(timeout: 5))
  }

  @MainActor
  func testTheChartsMenus() throws {
    let app = try Demo.open(tab: "Reports")
    let interval = app.buttons["interval"]
    XCTAssertTrue(interval.waitForExistence(timeout: 20))
    interval.tap()
    app.buttons["Quarterly"].tap()
    XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "interval", "Quarterly"))
      .firstMatch.waitForExistence(timeout: 10))
    app.buttons["More"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Export CSV"].waitForExistence(timeout: 5))
  }
}
