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
    app.buttons["business.menu.3"].tap()
    XCTAssertTrue(app.navigationBars["Stock"].waitForExistence(timeout: 8))
    let search = app.textFields["business.product.search"]
    XCTAssertTrue(search.waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["business.product.inlineAdd"].exists)
    search.tap()
    search.typeText("TestProduct" + String(UUID().uuidString.prefix(8)))
    XCTAssertTrue(app.buttons["business.product.inlineAdd"].waitForExistence(timeout: 8))
    app.buttons["business.product.inlineAdd"].tap()
    XCTAssertTrue(app.navigationBars["New product"].waitForExistence(timeout: 8))
    for index in 0...4 {
      XCTAssertTrue(app.buttons["business.menu.\(index)"].isHittable, "Business menu \(index) covered by modal")
    }
    app.navigationBars["New product"].buttons["Cancel"].tap()
    XCTAssertTrue(app.navigationBars["Stock"].waitForExistence(timeout: 8))
    app.buttons["business.menu.2"].tap()
    XCTAssertTrue(app.navigationBars["New sale"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["business.menu.3"].isHittable)
    app.navigationBars["New sale"].buttons["Cancel"].tap()
    XCTAssertTrue(app.navigationBars["Stock"].waitForExistence(timeout: 8))
    // Launch argument is process-local; the test never switches the persisted workspace.
  }
}
