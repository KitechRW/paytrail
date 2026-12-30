import XCTest

final class BusinessWorkspaceTests: XCTestCase {
  @MainActor func testBusinessDedicatedScreensKeepMenuAndSearchShowsAddOnlyForNoMatch() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Business"]
    app.launch()
    XCTAssertTrue(app.buttons["business.menu.3"].waitForExistence(timeout: 30))
    let setup = app.buttons["Set up Business"]
    if setup.exists { setup.tap() }
    app.buttons["business.menu.4"].tap()
    let products = app.switches["business.catalog.productsEnabled"]
    for _ in 0..<6 where !products.isHittable { app.swipeUp() }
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
      XCTAssertTrue(app.buttons["business.menu.\(index)"].isHittable, "Business menu \(index) covered by form screen")
    }
    XCTAssertFalse(app.descendants(matching: .any)["business.modal"].exists)
    create.buttons["Cancel"].tap()
    let discard = app.buttons["Discard and continue"]
    XCTAssertTrue(discard.waitForExistence(timeout: 5)); discard.tap()
    XCTAssertTrue(catalog.waitForExistence(timeout: 8))
    app.buttons["business.menu.2"].tap()
    XCTAssertTrue(app.navigationBars["New sale"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["business.menu.3"].isHittable)
    app.buttons["business.menu.0"].tap()
    XCTAssertTrue(app.buttons["Keep editing"].waitForExistence(timeout: 5))
    app.buttons["Keep editing"].tap()
    XCTAssertTrue(app.navigationBars["New sale"].exists)
    app.navigationBars["New sale"].buttons["Cancel"].tap()
    XCTAssertTrue(discard.waitForExistence(timeout: 5)); discard.tap()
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
    XCTAssertTrue(discard.waitForExistence(timeout: 5)); discard.tap()
    // Launch argument is process-local; the test never switches the persisted workspace.
  }
  @MainActor func testBusinessInsightsAndHistoryAreReachableFromSharedNavigation() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Business"]
    app.launch()
    XCTAssertTrue(app.buttons["business.menu.0"].waitForExistence(timeout: 30))
    if app.buttons["Set up Business"].exists { app.buttons["Set up Business"].tap() }
    app.buttons["business.menu.0"].tap()
    XCTAssertTrue(app.navigationBars["Overview"].waitForExistence(timeout: 8))
    let insights = app.buttons["business.overview.openInsights"]
    for _ in 0..<4 where !insights.isHittable { app.swipeUp() }
    XCTAssertTrue(insights.waitForExistence(timeout: 8))
    insights.tap()
    XCTAssertTrue(app.navigationBars["Insights"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["business.menu.1"].isHittable)
    app.buttons["business.menu.1"].tap()
    XCTAssertTrue(app.navigationBars["Transactions"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["business.report.export"].exists)
    app.swipeDown()
    XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
  }

  @MainActor func testOverviewShowsActionsAndCompactPeriodFilters() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Business"]
    app.launch()
    XCTAssertTrue(app.buttons["business.menu.0"].waitForExistence(timeout: 30))
    if app.buttons["Set up Business"].exists { app.buttons["Set up Business"].tap() }
    app.buttons["business.menu.0"].tap()
    XCTAssertTrue(app.buttons["business.overview.newSale"].isHittable)
    let options = app.buttons["business.overview.controls"]
    XCTAssertTrue(options.isHittable)
    options.tap()
    XCTAssertTrue(app.navigationBars["Period and filters"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.descendants(matching: .any)["business.overview.controls.period"].firstMatch.exists)
    app.navigationBars["Period and filters"].buttons["Done"].tap()
    XCTAssertTrue(app.buttons["business.overview.newSale"].isHittable)
  }
  @MainActor func testNewExpenseUsesDedicatedScreenAndProtectsDraft() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Business"]
    app.launch()
    XCTAssertTrue(app.buttons["business.menu.2"].waitForExistence(timeout: 30))
    if app.buttons["Set up Business"].exists { app.buttons["Set up Business"].tap() }
    app.buttons["business.menu.2"].tap()
    XCTAssertTrue(app.navigationBars["New sale"].waitForExistence(timeout: 8))
    let type = app.segmentedControls["business.new.kind"]
    XCTAssertTrue(type.waitForExistence(timeout: 8))
    type.buttons["Expense"].tap()
    XCTAssertTrue(app.navigationBars["New expense"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["business.menu.1"].isHittable)
    let amount = app.textFields["business.expense.amount"]
    XCTAssertTrue(amount.waitForExistence(timeout: 8))
    amount.tap()
    amount.typeText("1500")
    app.buttons["business.menu.1"].tap()
    XCTAssertTrue(app.buttons["Keep editing"].waitForExistence(timeout: 5))
    app.buttons["Keep editing"].tap()
    XCTAssertTrue(app.navigationBars["New expense"].exists)
    app.navigationBars["New expense"].buttons["Cancel"].tap()
    XCTAssertTrue(app.buttons["Discard and continue"].waitForExistence(timeout: 5))
    app.buttons["Discard and continue"].tap()
    app.buttons["business.menu.1"].tap()
    XCTAssertTrue(app.navigationBars["Transactions"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.segmentedControls["business.transactions.scope"].waitForExistence(timeout: 5))
  }
}
