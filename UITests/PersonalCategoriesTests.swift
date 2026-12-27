import XCTest

final class PersonalCategoriesTests: XCTestCase {
  @MainActor private func expose(_ element: XCUIElement, in app: XCUIApplication) {
    for _ in 0..<8 where !element.isHittable { app.swipeUp() }
    XCTAssertTrue(element.waitForExistence(timeout: 8))
  }

  @MainActor func testCreateCategoryAndSubcategoryInline() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Personal"]
    app.launch()
    let new = app.buttons["menu.2"]
    XCTAssertTrue(new.waitForExistence(timeout: 30))
    new.tap()
    let category = app.textFields["personal.category.search"]
    let categoryToggle = app.buttons["personal.category.toggle"]
    expose(categoryToggle, in: app)
    XCTAssertFalse(category.exists)
    categoryToggle.tap()
    expose(category, in: app)
    let addCategory = app.buttons["personal.category.inlineAdd"]
    XCTAssertFalse(addCategory.exists)
    let name = "Test" + String(UUID().uuidString.prefix(8))
    category.tap()
    category.typeText(String(name))
    XCTAssertTrue(addCategory.waitForExistence(timeout: 8))
    addCategory.tap()
    XCTAssertFalse(category.exists)
    let subcategory = app.textFields["personal.subcategory.search"]
    let subcategoryToggle = app.buttons["personal.subcategory.toggle"]
    expose(subcategoryToggle, in: app)
    subcategoryToggle.tap()
    expose(subcategory, in: app)
    let addSubcategory = app.buttons["personal.subcategory.inlineAdd"]
    XCTAssertFalse(addSubcategory.exists)
    subcategory.tap()
    subcategory.typeText("Test child")
    XCTAssertTrue(addSubcategory.waitForExistence(timeout: 8))
    addSubcategory.tap()
    XCTAssertFalse(subcategory.exists)

    // The new category remains available in Quick Pay, without creating a sale.
    app.buttons["menu.0"].tap()
    let quickPay = app.buttons["Quick Pay"]
    expose(quickPay, in: app)
    quickPay.tap()
    XCTAssertTrue(app.navigationBars["Quick Pay"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["Customize"].exists)
    expose(categoryToggle, in: app)
    XCTAssertFalse(category.exists)
    categoryToggle.tap()
    expose(category, in: app)
    category.tap()
    category.typeText(String(name))
    XCTAssertFalse(addCategory.exists)
  }
}
