import XCTest

final class PersonalCategoryPinsTests: XCTestCase {
  @MainActor private func expose(_ element: XCUIElement, in app: XCUIApplication) {
    for _ in 0..<10 where !element.isHittable { app.swipeUp() }
    XCTAssertTrue(element.waitForExistence(timeout: 8))
    XCTAssertTrue(element.isHittable)
  }

  @MainActor private func inlinePin(_ label: String, key: String, in app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label == %@ AND identifier BEGINSWITH %@", label,
      "personal.\(key).pin.")).firstMatch
  }

  @MainActor func testPinAndUnpinQuickPayCategoriesWithoutCustomize() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Personal"]
    app.launch()

    let quickPay = app.buttons["Quick Pay"]
    XCTAssertTrue(quickPay.waitForExistence(timeout: 30))
    expose(quickPay, in: app)
    quickPay.tap()
    XCTAssertTrue(app.navigationBars["Quick Pay"].waitForExistence(timeout: 8))

    let name = "PinTest" + String(UUID().uuidString.prefix(8))
    XCTAssertFalse(app.buttons["Customize"].exists)
    let categoryToggle = app.buttons["personal.category.toggle"]
    expose(categoryToggle, in: app)
    categoryToggle.tap()
    let category = app.textFields["personal.category.search"]
    expose(category, in: app)
    category.tap()
    category.typeText(name)
    let addCategory = app.buttons["personal.category.inlineAdd"]
    XCTAssertTrue(addCategory.waitForExistence(timeout: 8))
    addCategory.tap()

    let pin = inlinePin("Pin " + name, key: "category", in: app)
    expose(pin, in: app)
    pin.tap()
    let unpin = inlinePin("Unpin " + name, key: "category", in: app)
    XCTAssertTrue(unpin.waitForExistence(timeout: 8))
    let shortcut = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier BEGINSWITH %@",
      "Unpin " + name, "personal.shortcut.pin.")).firstMatch
    XCTAssertTrue(shortcut.waitForExistence(timeout: 8))
    expose(unpin, in: app)
    unpin.tap()
    XCTAssertTrue(pin.waitForExistence(timeout: 8))

    let subcategoryToggle = app.buttons["personal.subcategory.toggle"]
    expose(subcategoryToggle, in: app)
    subcategoryToggle.tap()
    let subcategory = app.textFields["personal.subcategory.search"]
    expose(subcategory, in: app)
    subcategory.tap()
    subcategory.typeText("Cab")
    let addSubcategory = app.buttons["personal.subcategory.inlineAdd"]
    XCTAssertTrue(addSubcategory.waitForExistence(timeout: 8))
    addSubcategory.tap()
    XCTAssertFalse(subcategory.exists)
    let purpose = app.textFields["personal.quickPay.purpose"]
    expose(purpose, in: app)
    XCTAssertEqual(purpose.value as? String, "Cab")

    let subPin = inlinePin("Pin Cab", key: "subcategory", in: app)
    expose(subPin, in: app)
    subPin.tap()
    let subUnpin = inlinePin("Unpin Cab", key: "subcategory", in: app)
    XCTAssertTrue(subUnpin.waitForExistence(timeout: 8))
    expose(subUnpin, in: app)
    subUnpin.tap()
    XCTAssertTrue(subPin.waitForExistence(timeout: 8))
  }
}
