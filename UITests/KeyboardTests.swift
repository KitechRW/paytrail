import XCTest

final class KeyboardTests: XCTestCase {
  @MainActor private func checkMenu(_ app: XCUIApplication) {
    XCTAssertTrue(app.staticTexts["brand.title"].isHittable)
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
    for index in 0...4 {
      let button = app.buttons["menu.\(index)"]
      XCTAssertTrue(button.isHittable, "Menu item \(index) is covered")
      XCTAssertLessThanOrEqual(button.frame.maxY, keyboard.frame.minY + 1)
    }
  }

  @MainActor func testPersistentHeader() {
    let app = XCUIApplication()
    app.launch()
    let title = app.staticTexts["brand.title"]
    XCTAssertTrue(title.waitForExistence(timeout: 30))
    let top = title.frame.minY
    for index in [1, 2, 3, 4, 0] {
      app.buttons["menu.\(index)"].tap()
      XCTAssertTrue(title.isHittable)
      XCTAssertEqual(title.frame.minY, top, accuracy: 1)
    }
    let quickPay = app.buttons["Quick Pay"]
    if !quickPay.isHittable { app.swipeUp() }
    quickPay.tap()
    XCTAssertTrue(app.navigationBars["Quick Pay"].waitForExistence(timeout: 5))
    XCTAssertTrue(title.isHittable)
    XCTAssertEqual(title.frame.minY, top, accuracy: 1)
  }

  @MainActor func testMenuAboveKeyboard() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    let settings = app.buttons["menu.4"]
    XCTAssertTrue(settings.waitForExistence(timeout: 30))
    settings.tap()
    app.buttons["templates.MTN MoMo"].tap()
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
      if field == "recipient" {
        // SwiftUI does not create this lower Form row until it scrolls onscreen.
        for _ in 0..<6 where !input.exists { app.swipeUp() }
      }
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
    // The retained editor can reopen at the lower scroll position. SwiftUI
    // lazily creates Form rows, so reveal Amount before asserting its value.
    let amount = app.textFields["amount"]
    for _ in 0..<6 {
      if amount.exists && amount.isHittable { break }
      app.swipeDown()
    }
    XCTAssertTrue(amount.waitForExistence(timeout: 10), "Amount should remain available after returning to New")
    XCTAssertEqual(amount.value as? String, "1000", "The draft amount must survive tab navigation")
  }
}
