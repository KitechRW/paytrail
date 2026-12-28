import XCTest

final class BusinessWorkspaceTests: XCTestCase {
  @MainActor func testBusinessModalKeepsMenuAndSearchShowsAddOnlyForNoMatch() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Business"]
    app.launch()
    XCTAssertTrue(app.buttons["business.menu.3"].waitForExistence(timeout: 30))
    let setup = app.buttons["Set up Business"]
    if setup.exists { setup.tap() }
    app.buttons["business.menu.4"].tap()
    let products = app.switches["business.catalog.productsEnabled"]
    for _ in 0..<2 where !products.isHittable { app.swipeUp() }
    XCTAssertTrue(products.waitForExistence(timeout: 8))
    if products.value as? String == "0" { products.tap() }
    app.buttons["business.menu.3"].tap()
    let catalog = app.navigationBars["Catalog"]
    XCTAssertTrue(catalog.waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["business.catalog.add"].exists)
    let search = app.textFields["business.product.search"]
    XCTAssertTrue(search.waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["business.product.inlineAdd"].exists)
    search.tap()
    search.typeText("TestProduct" + String(UUID().uuidString.prefix(8)))
    XCTAssertTrue(app.buttons["business.product.inlineAdd"].waitForExistence(timeout: 8))
    app.buttons["business.product.inlineAdd"].tap()
    let create = app.navigationBars.matching(NSPredicate(format: "identifier IN %@", ["New product", "New service"])).firstMatch
    XCTAssertTrue(create.waitForExistence(timeout: 8))
    for index in 0...4 {
      XCTAssertTrue(app.buttons["business.menu.\(index)"].isHittable, "Business menu \(index) covered by modal")
    }
    create.buttons["Cancel"].tap()
    XCTAssertTrue(catalog.waitForExistence(timeout: 8))
    app.buttons["business.menu.2"].tap()
    XCTAssertTrue(app.navigationBars["New sale"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["business.menu.3"].isHittable)
    app.navigationBars["New sale"].buttons["Cancel"].tap()
    XCTAssertTrue(catalog.waitForExistence(timeout: 8))
    let bulk = app.buttons["business.stock.bulk"]
    // A service-only or empty catalog deliberately hides bulk inventory receiving.
    guard bulk.exists else { return }
    bulk.tap()
    XCTAssertTrue(app.navigationBars["Bulk stock receive"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.segmentedControls["Operation"].exists)
    XCTAssertFalse(app.staticTexts["Adjustment reason"].exists)
    XCTAssertTrue(app.buttons["Receive stock"].exists)
    app.navigationBars["Bulk stock receive"].buttons["Cancel"].tap()
    // Launch argument is process-local; the test never switches the persisted workspace.
  }
}
