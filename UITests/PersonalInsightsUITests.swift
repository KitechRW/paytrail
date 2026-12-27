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
}
