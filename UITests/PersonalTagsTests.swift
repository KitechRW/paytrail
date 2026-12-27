import XCTest

final class PersonalTagsTests: XCTestCase {
  @MainActor func testTagsCanBeAddedAndRemovedInTransactionDraft() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments += ["-paytrailWorkspace", "Personal"]
    app.launch()
    let new = app.buttons["menu.2"]
    XCTAssertTrue(new.waitForExistence(timeout: 30))
    new.tap()
    let toggle = app.buttons["personal.tags.toggle"]
    for _ in 0..<10 where !toggle.isHittable { app.swipeUp() }
    XCTAssertTrue(toggle.waitForExistence(timeout: 8))
    toggle.tap()
    let search = app.textFields["personal.tags.search"]
    for _ in 0..<5 where !search.isHittable { app.swipeUp() }
    XCTAssertTrue(search.waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["personal.tags.inlineAdd"].exists)
    let tag = "test-" + String(UUID().uuidString.prefix(8)).lowercased()
    search.tap()
    search.typeText(tag)
    let add = app.buttons["personal.tags.inlineAdd"]
    XCTAssertTrue(add.waitForExistence(timeout: 8))
    add.tap()
    let remove = app.buttons["Remove tag " + tag]
    XCTAssertTrue(remove.waitForExistence(timeout: 8))
    remove.tap()
    XCTAssertFalse(remove.exists)
  }
}
