import XCTest

/// Duplicates end to end on the seeded Roll-QA simulator: a set of copies can really be deleted, down to the one that
/// stays. Deletes seeded photos (into Recently Deleted), so re-seed afterwards.
final class DuplicatesFlowTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  /// Deletes photos, so never on someone's own phone.
  override func setUpWithError() throws {
    #if !targetEnvironment(simulator)
      throw XCTSkip("deletes photos: simulator only")
    #endif
  }

  @MainActor
  func testASetIsDeletedDownToTheKeptShot() throws {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestSkipPaywall", "-onboardingComplete", "YES", "-UITestStubEmbedder", "-UITestResetState"]
    app.launch()
    let allowInApp = app.buttons["home.photosAccess.continue"]
    if allowInApp.waitForExistence(timeout: 5) { allowInApp.tap() }
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Full Access'")).firstMatch
    if allow.waitForExistence(timeout: 10) { allow.tap() }

    for kind in ["duplicates", "similarShots"] {
      let card = app.buttons["home.card.\(kind)"]
      XCTAssertTrue(card.waitForExistence(timeout: 60))
      let counted = expectation(for: NSPredicate(format: "NOT label CONTAINS ' 0 extra'"), evaluatedWith: card)
      _ = XCTWaiter.wait(for: [counted], timeout: 45)
      attach("home-\(kind)")
      if card.label.contains(" 0 extra") { continue }
      if !card.isHittable { app.swipeUp() }
      card.tap()
      let set = app.buttons["duplicates.group"].firstMatch
      guard set.waitForExistence(timeout: 10) else { app.navigationBars.buttons.element(boundBy: 0).tap(); continue }
      set.tap()
      let deleteOthers = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete ' AND label CONTAINS 'other'")).firstMatch
      XCTAssertTrue(deleteOthers.waitForExistence(timeout: 10))
      let count = deleteOthers.label.firstMatch(of: /Delete (\d+)/).flatMap { Int($0.1) } ?? -1
      deleteOthers.tap()
      let apply = app.buttons["Delete \(count) \(count == 1 ? "item" : "items")"]
      XCTAssertTrue(apply.waitForExistence(timeout: 10), "the sheet plans fewer than \(count)")
      attach("sheet-\(kind)")
      XCTAssertTrue(apply.isEnabled)
      apply.tap()
      let confirm = springboard.alerts.buttons["Delete"]
      XCTAssertTrue(confirm.waitForExistence(timeout: 20))
      confirm.tap()
      XCTAssertTrue(app.staticTexts["Deleted \(count)"].waitForExistence(timeout: 30))
      return
    }
    XCTFail("the seeded library has no duplicate or similar set")
  }

  @MainActor private func attach(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
