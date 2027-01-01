import XCTest

/// The settings pages against the demo server.
final class SettingsTests: XCTestCase {
  @MainActor private func open(_ page: String) throws -> XCUIApplication {
    let app = try Demo.open(tab: "Accounts")
    app.buttons["Settings"].firstMatch.tap()
    let link = app.buttons[page].firstMatch
    XCTAssertTrue(link.waitForExistence(timeout: 10))
    link.tap()
    XCTAssertTrue(app.navigationBars.element(matching: NSPredicate(format: "identifier CONTAINS %@", page)).waitForExistence(timeout: 10))
    return app
  }

  @MainActor private func text(_ value: String, in app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
  }

  @MainActor func testLinksToThePrivacyPolicy() throws {
    let app = try Demo.open(tab: "Accounts")
    app.buttons["Settings"].firstMatch.tap()
    let link = app.descendants(matching: .any)["Privacy policy"].firstMatch
    XCTAssertTrue(link.waitForExistence(timeout: 10))
    Demo.reach(link, in: app)
    XCTAssertTrue(link.isHittable)
  }

  @MainActor func testCreateAndDeleteACategory() throws {
    let app = try open("Categories")
    let create = app.buttons["Create category"].firstMatch
    XCTAssertTrue(create.waitForExistence(timeout: 20))
    Demo.reach(create, in: app)
    create.tap()
    let name = app.textFields["categoryName"]
    XCTAssertTrue(name.waitForExistence(timeout: 10))
    let unique = "Zz test \(Int.random(in: 1000...9999))"
    name.tap()
    name.typeText(unique)
    app.buttons["Save"].tap()
    let row = text(unique, in: app)
    XCTAssertTrue(row.waitForExistence(timeout: 20))
    Demo.reach(row, in: app)
    row.tap()
    let delete = app.buttons["Delete category"]
    XCTAssertTrue(app.textFields["categoryName"].waitForExistence(timeout: 10))
    Demo.reach(delete, in: app, tries: 30)
    delete.tap()
    app.buttons["Delete"].firstMatch.tap()
    XCTAssertTrue(row.waitForNonExistence(timeout: 20))
  }

  @MainActor func testCreateAndDeleteARule() throws {
    let app = try open("Rules")
    app.buttons["Create rule"].firstMatch.tap()
    let merchant = app.textFields["Merchant name text 1"]
    XCTAssertTrue(merchant.waitForExistence(timeout: 10))
    let unique = "zzrule\(Int.random(in: 1000...9999))"
    merchant.tap()
    merchant.typeText(unique + "\n")
    let category = text("Category to apply", in: app)
    Demo.reach(category, in: app)
    category.tap()
    let groceries = text("Groceries", in: app)
    Demo.reach(groceries, in: app, tries: 25)
    XCTAssertTrue(groceries.exists)
    groceries.tap()
    let save = app.buttons["Save"]
    XCTAssertTrue(save.waitForExistence(timeout: 10))
    save.tap()
    let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", unique)).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 20))
    row.tap()
    let delete = app.buttons["Delete rule"]
    XCTAssertTrue(app.textFields["Merchant name text 1"].waitForExistence(timeout: 10))
    Demo.reach(delete, in: app)
    delete.tap()
    app.buttons["Delete and keep the categories"].tap()
    XCTAssertTrue(row.waitForNonExistence(timeout: 20))
  }

  @MainActor func testSyncAndConnectionsAndData() throws {
    let app = try open("Sync")
    XCTAssertTrue(text("Sync automatically", in: app).waitForExistence(timeout: 20))
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["Connections"].firstMatch.tap()
    // The demo server has no bank connections: nothing to sync, and no button that does nothing.
    XCTAssertTrue(text("No connections yet.", in: app).waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Sync now"].exists)
    XCTAssertTrue(app.buttons["Add an account"].exists)
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["Data"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Import JSON archive"].waitForExistence(timeout: 10))
    app.buttons["Add manual account"].tap()
    XCTAssertTrue(app.textFields["accountName"].waitForExistence(timeout: 10))
  }

  /// The demo server has no Plaid keys, so Link never opens: the page's signed-in call is refused, the sheet closes and the
  /// screen under it says why. Never "Sign in required": the page has the app's sign-in.
  @MainActor func testConnectingABankOpensItsSheetAndSaysWhyItFailed() throws {
    let app = try Demo.open(tab: "Accounts")
    let add = app.buttons["Add an account"].firstMatch
    Demo.reach(add, in: app, tries: 25)
    add.tap()
    let sheet = app.navigationBars["Connect a bank"]
    XCTAssertTrue(sheet.waitForExistence(timeout: 10))
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 30))
    let reason = text("MISSING_FIELDS", in: app)
    Demo.reach(reason, in: app, down: true, tries: 25)
    XCTAssertTrue(reason.exists)
  }
}
