import XCTest

final class PersonalInsightsUITests: XCTestCase {
  @MainActor func testInsightsReplacesCategoriesAndOffersPeriodAndExport() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Personal"]
    app.launch()
    let insights = app.buttons["menu.3"]
    XCTAssertTrue(insights.waitForExistence(timeout: 30))
    XCTAssertEqual(insights.label, "Insights")
    insights.tap()
    XCTAssertTrue(app.navigationBars["Insights"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.navigationBars["Insights"].buttons["Export PDF"].exists)
    XCTAssertTrue(app.descendants(matching: .any)["personal.filters.period"].firstMatch.exists)
    XCTAssertTrue(app.staticTexts["Income"].firstMatch.exists)
    app.buttons["menu.0"].tap()
    XCTAssertTrue(app.navigationBars["Overview"].waitForExistence(timeout: 8))
  }

  @MainActor func testOverviewShowsQuickPayAndCompactPeriodFilters() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Personal"]
    app.launch()
    XCTAssertTrue(app.navigationBars["Overview"].waitForExistence(timeout: 30))
    XCTAssertTrue(app.buttons["Quick Pay"].isHittable)
    let options = app.buttons["personal.overview.controls"]
    XCTAssertTrue(options.isHittable)
    options.tap()
    XCTAssertTrue(app.navigationBars["Period and filters"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.descendants(matching: .any)["personal.overview.controls.period"].firstMatch.exists)
    app.navigationBars["Period and filters"].buttons["Done"].tap()
    XCTAssertTrue(app.buttons["Quick Pay"].isHittable)
  }
}
