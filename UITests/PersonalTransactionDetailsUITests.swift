import XCTest

final class PersonalTransactionDetailsUITests: XCTestCase {
  @MainActor private func reveal(_ element: XCUIElement, _ app: XCUIApplication) {
    for _ in 0..<8 where !element.isHittable { app.swipeUp() }
    XCTAssertTrue(element.waitForExistence(timeout: 8))
    XCTAssertTrue(element.isHittable)
  }

  @MainActor func testNewTransactionOpensDetailAndCancelProtectsSavedRecord() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Personal"]
    app.launch()
    let new = app.buttons["menu.2"]
    XCTAssertTrue(new.waitForExistence(timeout: 30))
    new.tap()
    let amount = app.textFields["amount"]
    XCTAssertTrue(amount.waitForExistence(timeout: 8))
    amount.tap()
    amount.typeText("1000")
    app.buttons["editorDone"].tap()
    let recipient = app.textFields["recipient"]
    reveal(recipient, app)
    recipient.tap()
    recipient.typeText("Test shop")
    app.buttons["editorDone"].tap()
    let reference = app.textFields["Rwandan mobile, 07… or +2507…"]
    reveal(reference, app)
    reference.tap()
    reference.typeText("0781234567")
    app.buttons["editorDone"].tap()
    app.buttons["personal.transaction.save"].tap()

    let edit = app.buttons["personal.transaction.edit"]
    XCTAssertTrue(edit.waitForExistence(timeout: 8))
    XCTAssertTrue(app.navigationBars["Transaction"].exists)
    XCTAssertFalse(app.textFields["amount"].exists, "Viewing a record must not enter edit mode")
    reveal(app.buttons["personal.transaction.pdf.save"], app)
    reveal(app.buttons["personal.transaction.pdf.share"], app)
    edit.tap()
    XCTAssertTrue(app.navigationBars["Edit transaction"].waitForExistence(timeout: 8))
    let editingAmount = app.textFields["amount"]
    XCTAssertTrue(editingAmount.waitForExistence(timeout: 8))
    editingAmount.tap()
    editingAmount.typeText("0")
    app.buttons["editorDone"].tap()
    app.buttons["personal.transaction.cancel"].tap()
    let keep = app.buttons["Keep editing"]
    XCTAssertTrue(keep.waitForExistence(timeout: 8))
    keep.tap()
    XCTAssertTrue(editingAmount.exists)
    app.buttons["personal.transaction.cancel"].tap()
    app.buttons["Discard changes"].tap()
    XCTAssertTrue(edit.waitForExistence(timeout: 8))
    edit.tap()
    XCTAssertTrue(editingAmount.waitForExistence(timeout: 8))
    XCTAssertEqual(editingAmount.value as? String, "1000", "Discard must preserve the saved amount")
  }

  @MainActor func testOverviewEyeCoversSummaryAndRetainsPeriodControl() {
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Personal", "-hideBalances", "YES"]
    app.launch()
    let eye = app.buttons["privacy.visibility.toggle"]
    let net = app.staticTexts["personal.overview.netSpending"]
    XCTAssertTrue(eye.waitForExistence(timeout: 30))
    XCTAssertTrue(app.descendants(matching: .any)["personal.filters.period"].firstMatch.exists)
    XCTAssertTrue(net.waitForExistence(timeout: 8))
    XCTAssertEqual(net.label, "••••")
    eye.tap()
    XCTAssertNotEqual(net.label, "••••")
    XCTAssertEqual(eye.label, "Hide balances")
  }
}
