import XCTest

final class KeyboardTests: XCTestCase {
  @MainActor private func checkMenu(_ app: XCUIApplication) {
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
    for index in 0...4 {
      let button = app.buttons["menu.\(index)"]
      XCTAssertTrue(button.isHittable, "Menu item \(index) is covered")
      XCTAssertLessThanOrEqual(button.frame.maxY, keyboard.frame.minY + 1)
    }
  }

  @MainActor func testMenuAboveKeyboard() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    let settings = app.buttons["menu.4"]
    XCTAssertTrue(settings.waitForExistence(timeout: 30))
    settings.tap()
    let template = app.textFields["template"]
    XCTAssertTrue(template.waitForExistence(timeout: 10))
    template.tap()
    checkMenu(app)
    // Save the empty template in the fresh simulator without contacting Phone.
    app.buttons["saveTemplate"].tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))
    XCTAssertEqual(app.buttons["saveTemplate"].label, "Saved")
    template.tap()
    checkMenu(app)
    app.navigationBars.buttons["Done"].firstMatch.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))

    let new = app.buttons["menu.2"]
    new.tap()
    for field in ["amount", "recipient"] {
      let input = app.textFields[field]
      XCTAssertTrue(input.waitForExistence(timeout: 10))
      input.tap()
      input.typeText(field == "amount" ? "1000" : "Shop")
      checkMenu(app)
      if field == "amount" {
        app.buttons["editorDone"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))
      }
    }
    settings.tap()
    XCTAssertTrue(template.waitForExistence(timeout: 8))
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))
    new.tap()
    XCTAssertEqual(app.textFields["amount"].value as? String, "1000")
  }
}
