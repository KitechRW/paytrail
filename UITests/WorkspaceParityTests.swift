import XCTest

final class WorkspaceParityTests: XCTestCase {
  @MainActor func testBothWorkspacesExposeSharedPrivacyAndScopedBackup() {
    continueAfterFailure = false
    let app = XCUIApplication()
    for workspace in ["Personal", "Business"] {
      app.launchArguments = ["-paytrailWorkspace", workspace]
      app.launch()
      let settings = app.buttons[workspace == "Business" ? "business.menu.4" : "menu.4"]
      XCTAssertTrue(settings.waitForExistence(timeout: 30))
      let setup = app.buttons["Set up Business"]
      if workspace == "Business", setup.exists { setup.tap() }
      settings.tap()
      let lock = app.switches["Require device unlock"]
      let hide = app.switches["privacy.visibility.default"]
      let mask = app.switches["Mask numbers in lists"]
      for _ in 0..<8 where !lock.isHittable { app.swipeUp() }
      XCTAssertTrue(lock.exists)
      for _ in 0..<5 where !hide.isHittable { app.swipeUp() }
      XCTAssertTrue(hide.exists)
      for _ in 0..<5 where !mask.isHittable { app.swipeUp() }
      XCTAssertTrue(mask.exists)
      let prefix = workspace.lowercased() + ".backup."
      let importBackup = app.buttons[prefix + "import"]
      for _ in 0..<20 where !importBackup.isHittable { app.swipeUp() }
      XCTAssertTrue(importBackup.exists)
      let clear = app.buttons[prefix + "clear"]
      for _ in 0..<3 where !clear.isHittable { app.swipeUp() }
      XCTAssertTrue(clear.exists)
      // Never perform an actual export, replace or clear in this visibility test.
      app.terminate()
    }
  }
}
