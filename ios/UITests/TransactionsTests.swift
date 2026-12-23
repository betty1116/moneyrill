import XCTest

/// Transactions against the demo server's made-up data. Skipped without it.
final class TransactionsTests: XCTestCase {
  private static let demo = "http://localhost:3012"

  @MainActor
  func testACategoryADateAndANoteAreStillThereAfterARelaunch() throws {
    let passphrase = ProcessInfo.processInfo.environment["DEMO_PASSPHRASE"] ?? ""
    try XCTSkipIf(passphrase.isEmpty, "The demo server is not running.")
    let app = XCUIApplication()
    let note = "Checked \(Int.random(in: 1000...9999))"
    open(app, passphrase)

    // A posted bank or card row, so all three can be changed.
    let rows = app.buttons.matching(identifier: "transaction")
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
    let posted = rows.matching(NSPredicate(format: "NOT label CONTAINS %@", "Pending")).firstMatch
    for _ in 0..<5 where !posted.isHittable { app.swipeUp(velocity: .slow) }
    // "Merchant, category · account, $7.49": the merchant and the amount find the row again.
    let parts = posted.label.components(separatedBy: ", ")
    posted.tap()

    let category = app.buttons["category"]
    XCTAssertTrue(category.waitForExistence(timeout: 10))
    category.tap()
    let search = app.searchFields["Find a category"]
    XCTAssertTrue(search.waitForExistence(timeout: 5))
    search.tap()
    search.typeText("Travel")
    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Travel")).firstMatch.tap()
    let chosen = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "category", "Travel"))
    XCTAssertTrue(chosen.firstMatch.waitForExistence(timeout: 15))

    // The date: the 1st of the month shown.
    app.datePickers.firstMatch.buttons.firstMatch.tap()
    let first = app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*\\b1$|.*\\b1,.*")).firstMatch
    XCTAssertTrue(first.waitForExistence(timeout: 5))
    first.tap()
    app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    let reset = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reset to bank date")).firstMatch
    XCTAssertTrue(reset.waitForExistence(timeout: 15))

    let notes = app.descendants(matching: .any).matching(identifier: "notes").firstMatch
    for _ in 0..<5 where !notes.isHittable { app.swipeUp(velocity: .slow) }
    notes.tap()
    notes.typeText(note)
    app.buttons["Done"].firstMatch.tap()
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15))

    app.terminate()
    open(app, passphrase)
    let changed = rows.matching(
      NSPredicate(
        format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@", parts[0], parts.last!, "Travel ·"))
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
    var found = false
    for _ in 0..<20 where !found {
      for index in 0..<changed.count where !found {
        let row = changed.element(boundBy: index)
        guard row.isHittable else { continue }
        row.tap()
        let saved = app.descendants(matching: .any).matching(identifier: "notes").firstMatch
        for _ in 0..<4 where !saved.exists { app.swipeUp(velocity: .slow) }
        found = saved.exists && saved.value as? String == note
        if found {
          for _ in 0..<4 where !reset.exists { app.swipeDown(velocity: .slow) }
        } else {
          app.buttons["Done"].firstMatch.tap()
        }
      }
      if !found { app.swipeUp(velocity: .slow) }
    }
    XCTAssertTrue(found, "the note and category are saved")
    XCTAssertTrue(reset.exists, "the date is still yours")
  }

  @MainActor
  private func open(_ app: XCUIApplication, _ passphrase: String) {
    app.launchArguments = ["-ui-reset", "-ui-server", Self.demo]
    app.launch()
    let field = app.secureTextFields["passphrase"]
    XCTAssertTrue(field.waitForExistence(timeout: 20))
    field.tap()
    field.typeText(passphrase + "\n")
    let tab = app.tabBars.buttons["Transactions"]
    XCTAssertTrue(tab.waitForExistence(timeout: 30))
    let later = app.buttons["Not Now"]
    if later.waitForExistence(timeout: 3) { later.tap() }
    tab.tap()
  }

  @MainActor
  func testSearchUnderTheHeadingNarrowsTheList() throws {
    let app = try Demo.open(tab: "Transactions")
    let rows = app.buttons.matching(identifier: "transaction")
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
    XCTAssertTrue(app.navigationBars.buttons["Add transaction"].exists, "adding is in the bar, over nothing")
    app.textFields["search"].tap()
    app.textFields["search"].typeText("Roast")
    let others = rows.matching(NSPredicate(format: "NOT label CONTAINS %@", "Roast"))
    let gone = expectation(for: NSPredicate(format: "count == 0"), evaluatedWith: others)
    wait(for: [gone], timeout: 15)
    XCTAssertTrue(rows.firstMatch.exists)
    app.buttons["Clear search"].tap()
    XCTAssertTrue(others.firstMatch.waitForExistence(timeout: 15))
  }

  @MainActor
  func testFilterChipsNarrowTheListAndResetClearsThem() throws {
    let app = try Demo.open(tab: "Transactions")
    let rows = app.buttons.matching(identifier: "transaction")
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
    app.buttons["filters"].tap()
    app.buttons["Everyday card"].firstMatch.tap()
    app.buttons["This month"].tap()
    XCTAssertTrue(app.buttons["Everyday card"].firstMatch.isSelected)
    XCTAssertFalse(app.buttons["All accounts"].isSelected)
    // The button says how many are waiting.
    let show = app.buttons["showTransactions"]
    wait(
      for: [expectation(for: NSPredicate(format: "label MATCHES %@", "Show [1-9][0-9]* transactions?"), evaluatedWith: show)],
      timeout: 15)
    show.tap()
    let on = NSPredicate(format: "identifier == %@ AND value == %@", "filters", "On")
    XCTAssertTrue(app.buttons.matching(on).firstMatch.waitForExistence(timeout: 10))
    XCTAssertEqual(rows.matching(NSPredicate(format: "label CONTAINS %@", "Travel rewards")).count, 0)

    app.buttons["filters"].tap()
    app.buttons["Reset"].tap()
    XCTAssertTrue(app.buttons["All accounts"].isSelected)
    XCTAssertTrue(app.buttons["All time"].isSelected)
  }
}
