import Vision
import XCTest

/// Every page with balances in the millions: an amount may never wrap or be cut off. The demo data must be enlarged first
/// (`demo-server.sh large`); `test.sh --ui` does that in a run of its own.
///
/// A wrapped amount is invisible to the accessibility tree, so this reads the screen's pixels and looks for each amount
/// the app says is there.
final class LargeAmountsTests: XCTestCase {
  private static var amount: Regex<(Substring, Substring?, Substring?)> { /\$\d{1,3}(,\d{3})*(\.\d{2})?/ }

  override func setUpWithError() throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["DEMO_LARGE"] == "1", "needs the enlarged demo data")
    continueAfterFailure = true
  }

  @MainActor
  func testHomeAndAccounts() throws {
    let app = try Demo.open(tab: "Home")
    XCTAssertTrue(app.buttons["All"].firstMatch.waitForExistence(timeout: 20))
    try check(app, "Home", screens: 4)
    app.tabBars.buttons["Accounts"].tap()
    try check(app, "Accounts", screens: 2)
    app.swipeDown()
    app.descendants(matching: .any).matching(identifier: "account").firstMatch.tap()
    try check(app, "Account page", screens: 3)
  }

  @MainActor
  func testInvestmentsOverEveryRange() throws {
    let app = try Demo.open(tab: "Investments")
    XCTAssertTrue(app.descendants(matching: .any)["portfolio"].waitForExistence(timeout: 20))
    for range in ["1M", "3M", "YTD", "1Y", "All"] {
      app.buttons[range].firstMatch.tap()
      try check(app, "Investments \(range)", screens: 1)
    }
    try check(app, "Investments", screens: 3)
  }

  @MainActor
  func testTransactionsAndReports() throws {
    let app = try Demo.open(tab: "Transactions")
    XCTAssertTrue(app.buttons.matching(identifier: "transaction").firstMatch.waitForExistence(timeout: 20))
    try check(app, "Transactions", screens: 2)
    app.tabBars.buttons["Reports"].tap()
    XCTAssertTrue(app.buttons["interval"].waitForExistence(timeout: 20))
    for report in ["Cash flow", "Spending", "Income"] {
      app.buttons[report].firstMatch.tap()
      try check(app, report, screens: 3)
      for _ in 0..<3 { app.swipeDown(velocity: .fast) }
    }
  }

  /// Compares the amounts in the page's elements with the ones painted, one screenful at a time.
  @MainActor
  private func check(_ app: XCUIApplication, _ page: String, screens: Int) throws {
    var checked = 0
    for screen in 1...screens {
      if screen > 1 { app.swipeUp(velocity: .slow) }
      sleep(2)
      // Between the bars, where nothing is blurred or covered.
      let window = app.windows.firstMatch.frame
      let top = app.navigationBars.firstMatch.frame.maxY + 4
      let tabBar = app.tabBars.firstMatch
      let clear = CGRect(
        x: 0, y: top, width: window.width, height: (tabBar.exists ? tabBar.frame.minY : window.maxY - 30) - 4 - top)
      let shot = app.screenshot()
      var missing: [String] = []
      let painted = try read(shot.image)
      for element in try elements(app.snapshot()) where clear.contains(element.frame) {
        for match in element.label.matches(of: Self.amount) {
          checked += 1
          let text = String(match.output.0)
          if painted.contains(where: { $0.contains(text) }) { continue }
          // Text on its own in a large picture can be overlooked: look again at just this element.
          let close = try read(enlarged(shot.image, element.frame))
          if !close.contains(where: { $0.contains(text) }) {
            missing.append("\(text) in \"\(element.label)\", read as \(close)")
          }
        }
      }
      if !missing.isEmpty {
        let picture = XCTAttachment(screenshot: shot)
        picture.name = "\(page) \(screen)"
        picture.lifetime = .keepAlways
        add(picture)
        XCTFail("\(page), screen \(screen): not whole on one line: \(missing.joined(separator: "; "))")
      }
    }
    XCTAssertGreaterThan(checked, 0, "\(page) has amounts to check")
  }

  /// What VoiceOver reads, except charts: their values are spoken and not written.
  @MainActor
  private func elements(_ root: XCUIElementSnapshot) -> [(label: String, frame: CGRect)] {
    if root.label.hasPrefix("Chart from") || root.identifier == "chart" { return [] }
    let own = root.children.isEmpty ? [(root.label, root.frame)] : []
    return own + root.children.flatMap { elements($0) }
  }

  /// One part of the screen, three times its size.
  private func enlarged(_ image: UIImage, _ frame: CGRect) -> UIImage {
    let area = frame.insetBy(dx: -12, dy: -8)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 3 * image.scale
    return UIGraphicsImageRenderer(size: area.size, format: format).image { _ in
      image.draw(at: CGPoint(x: -area.minX, y: -area.minY))
    }
  }

  /// The lines of text on a picture, without spaces. In the serif a 1 can be read as an l or an I.
  private func read(_ image: UIImage) throws -> [String] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.recognitionLanguages = ["en-US"]
    try VNImageRequestHandler(cgImage: XCTUnwrap(image.cgImage)).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string.filter { $0 != " " } }
      .map { $0.replacing(/([\d,.$])[lI]/) { "\($0.output.1)1" } }
  }
}
