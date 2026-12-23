import XCTest

final class SplitTests: XCTestCase {
  @MainActor
  func testAddSplitThreeWaysRemoveAndDelete() throws {
    let app = try Demo.open(tab: "Transactions")
    let name = "Test entry \(Int.random(in: 1000...9999))"
    app.buttons["Add transaction"].tap()
    let account = app.buttons["newAccountPicker"]
    XCTAssertTrue(account.waitForExistence(timeout: 10))
    account.tap()
    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Everyday")).firstMatch.tap()
    let amount = app.textFields["newAmount"]
    amount.tap()
    amount.typeText("100")
    let title = app.textFields["newName"]
    title.tap()
    title.typeText(name)
    app.buttons["saveNew"].tap()

    let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 15))
    Demo.reach(row, in: app)
    row.tap()
    let split = app.buttons["Split"]
    Demo.reach(split, in: app)
    split.tap()
    let more = app.steppers.buttons.element(boundBy: 1)
    XCTAssertTrue(more.waitForExistence(timeout: 10))
    more.tap()
    app.buttons["Split evenly"].tap()
    app.buttons["saveSplit"].tap()
    let edit = app.buttons["Edit split"]
    XCTAssertTrue(edit.waitForExistence(timeout: 15))
    let third = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "33.34")).firstMatch
    Demo.reach(third, in: app)
    XCTAssertTrue(third.exists, "the cent left over goes to the first part")

    Demo.reach(edit, in: app)
    edit.tap()
    let remove = app.buttons["Remove split"]
    Demo.reach(remove, in: app)
    remove.tap()
    app.buttons.matching(identifier: "Remove split").element(boundBy: 1).tap()
    XCTAssertTrue(edit.waitForNonExistence(timeout: 15))

    let delete = app.buttons["Delete transaction"]
    Demo.reach(delete, in: app)
    delete.tap()
    app.buttons["Delete"].firstMatch.tap()
    XCTAssertTrue(row.waitForNonExistence(timeout: 15))
  }
}
