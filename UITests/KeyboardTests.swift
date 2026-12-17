import XCTest

final class KeyboardTests: XCTestCase {
  @MainActor func testMenuAboveKeyboard() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    let new = app.buttons["menu.2"]
    XCTAssertTrue(new.waitForExistence(timeout: 15))
    new.tap()
    let keyboard = app.keyboards.firstMatch
    for field in ["amount", "recipient"] {
      let input = app.textFields[field]
      XCTAssertTrue(input.waitForExistence(timeout: 8))
      input.tap()
      XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
      input.typeText(field == "amount" ? "1000" : "Shop")
      for i in 0...4 {
        let button = app.buttons["menu.\(i)"]
        let visible = NSPredicate { _, _ in
          button.isHittable && button.frame.maxY <= keyboard.frame.minY + 1
        }
        let check = XCTNSPredicateExpectation(predicate: visible, object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [check], timeout: 5), .completed)
      }
      if field == "amount" { app.buttons["Done"].firstMatch.tap() }
    }
    app.buttons["menu.4"].tap()
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 6))
    new.tap()
    XCTAssertEqual(app.textFields["amount"].value as? String, "1000")
  }
}
