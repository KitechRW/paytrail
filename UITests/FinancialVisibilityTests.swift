import XCTest

final class FinancialVisibilityTests: XCTestCase {
  @MainActor func testBusinessVisibilityIsTemporaryAndMasksBothTotals() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Business", "-hideBalances", "YES"]
    app.launch()
    let menu = app.buttons["business.menu.0"]
    XCTAssertTrue(menu.waitForExistence(timeout: 30))
    let setup = app.buttons["Set up Business"]
    if setup.exists { setup.tap() }
    menu.tap()
    let eye = app.buttons["privacy.visibility.toggle"]
    let sales = app.staticTexts["business.overview.salesToday"]
    let collected = app.staticTexts["business.overview.collectedToday"]
    XCTAssertTrue(eye.waitForExistence(timeout: 8))
    XCTAssertEqual(sales.label, "••••")
    XCTAssertEqual(collected.label, "••••")
    eye.tap()
    XCTAssertNotEqual(sales.label, "••••")
    XCTAssertNotEqual(collected.label, "••••")
    app.buttons["business.menu.4"].tap()
    let setting = app.switches["privacy.visibility.default"]
    for _ in 0..<3 where !setting.exists { app.swipeUp() }
    XCTAssertTrue(setting.waitForExistence(timeout: 8))
    XCTAssertEqual(setting.value as? String, "1")
    menu.tap()
    XCTAssertTrue(eye.waitForExistence(timeout: 8))
    XCTAssertNotEqual(sales.label, "••••")
    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertTrue(eye.waitForExistence(timeout: 30))
    XCTAssertEqual(sales.label, "••••")
    XCTAssertEqual(collected.label, "••••")
  }

  @MainActor func testPersonalEyeDoesNotChangeDefault() {
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Personal", "-hideBalances", "YES"]
    app.launch()
    let eye = app.buttons["privacy.visibility.toggle"]
    XCTAssertTrue(eye.waitForExistence(timeout: 30))
    XCTAssertEqual(eye.label, "Show balances")
    eye.tap()
    XCTAssertEqual(eye.label, "Hide balances")
    app.buttons["menu.4"].tap()
    let setting = app.switches["privacy.visibility.default"]
    for _ in 0..<8 where !setting.exists { app.swipeUp() }
    XCTAssertTrue(setting.waitForExistence(timeout: 8))
    XCTAssertEqual(setting.value as? String, "1")
    app.terminate()
    app.launch()
    XCTAssertTrue(eye.waitForExistence(timeout: 30))
    XCTAssertEqual(eye.label, "Show balances")
  }
}
