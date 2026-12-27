import XCTest

/// The free limit on a pick-to-delete grid, on the seeded simulator: it's said above the button, "Try with 10 first" stays
/// inside it, the done screen says what it held back, and unlocking there finishes the rest. Deletes every seeded
/// screenshot, so re-seed afterwards. With 40 screenshots or more it tries 10 first; the plain seed (12) skips that part.
final class PickLimitFlowTests: XCTestCase {
  @MainActor private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

  override func setUpWithError() throws {
    continueAfterFailure = false
    #if !targetEnvironment(simulator)
      throw XCTSkip("deletes photos: simulator only")
    #endif
  }

  @MainActor
  func testTheGridSaysTheLimitAndUnlockingFinishesTheRest() throws {
    try run(free: 5, atLeast: 7, tries: false)
  }

  /// The trial and the unlock are two ways to run the sheet more than once: the report counts all three runs, and the
  /// last one isn't taken for the trial's rest.
  @MainActor
  func testTryingTenFirstWithinTheLimit() throws {
    try run(free: 25, atLeast: 40, tries: true)
  }

  @MainActor private func run(free: Int, atLeast: Int, tries: Bool) throws {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestSkipPaywall", "-UITestStubEmbedder", "-UITestResetState", "-UITestLocalPlan",
                            "-UITestFreeLeft", "\(free)", "-onboardingComplete", "YES"]
    app.launch()
    let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Full Access'")).firstMatch
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    let card = app.buttons["home.card.screenshots"]
    XCTAssertTrue(card.waitForExistence(timeout: 60))
    let reading = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Looking at' OR label BEGINSWITH 'Reading your library'")).firstMatch
    waitUntil(timeout: 300) { !reading.exists }
    sleep(7)  // Home rescans at most every 5 s
    let seeded = card.label.firstMatch(of: /(\d+) screenshots/).flatMap { Int($0.1) } ?? 0
    try XCTSkipIf(seeded < atLeast, "needs \(atLeast) screenshots, has \(seeded): \(card.label)")
    card.tap()

    let left = app.staticTexts["swipe.freeLeft"], notice = app.buttons["swipe.freeLimit"], pick = app.buttons["picks.delete"]
    XCTAssertTrue(left.waitForExistence(timeout: 30), "the grid doesn't say how many are free")
    XCTAssertEqual(left.label, "\(free) free cleanups left")
    app.buttons["pick.cell.0"].tap()
    waitUntil { left.label == "\(free - 1) free cleanups left" }
    XCTAssertEqual(left.label, "\(free - 1) free cleanups left")
    app.buttons["picks.all"].tap()
    XCTAssertTrue(notice.waitForExistence(timeout: 10), "nothing said the free ones ran out")
    let all = number(in: pick.label), held = all - free
    waitUntil { notice.label.contains("\(held) of these need Roll Pro") }
    XCTAssertTrue(notice.label.contains("\(held) of these need Roll Pro"), notice.label)
    shot("pick-limit-1-grid-\(free)")

    tapMiddle(pick)
    let apply = app.buttons["commit.apply"], stop = app.buttons["commit.stop"]
    if tries {
      let trial = app.buttons["commit.try"]
      XCTAssertTrue(trial.waitForExistence(timeout: 20))
      tapMiddle(trial)
      try allowDelete()
      XCTAssertTrue(app.buttons["Looks good, delete the other \(free - 10)"].waitForExistence(timeout: 30))
      shot("pick-limit-2-tried-\(free)")
    } else {
      XCTAssertTrue(apply.waitForExistence(timeout: 20))
      XCTAssertEqual(number(in: apply.label), free, apply.label)
    }
    waitUntil { apply.isEnabled }
    tapMiddle(apply)
    try allowDelete()
    XCTAssertTrue(app.staticTexts["Deleted \(free)"].waitForExistence(timeout: 30))
    let heldBack = app.buttons["commit.heldBack"]
    XCTAssertTrue(heldBack.waitForExistence(timeout: 10), "the done screen hides what was held back")
    XCTAssertTrue(heldBack.label.contains("\(held) more need Roll Pro"), heldBack.label)
    XCTAssertTrue(heldBack.label.contains("weren't deleted"), heldBack.label)
    shot("pick-limit-3-done-\(free)")

    heldBack.tap()
    let unlock = app.buttons["Unlock for $14.99"]
    XCTAssertTrue(unlock.waitForExistence(timeout: 15))
    unlock.tap()
    waitUntil(timeout: 20) { apply.exists && apply.isHittable && apply.isEnabled }
    XCTAssertTrue(apply.label.hasPrefix("Delete \(held) photos"), "a new check, not the trial's rest: \(apply.label)")
    XCTAssertFalse(stop.exists)
    XCTAssertFalse(app.buttons["commit.try"].exists)
    shot("pick-limit-4-rest-\(free)")
    tapMiddle(apply)
    try allowDelete()
    XCTAssertTrue(app.staticTexts["Deleted \(all)"].waitForExistence(timeout: 30), "the report forgot an earlier run")
    XCTAssertFalse(heldBack.exists)
    app.buttons["Done"].tap()
    XCTAssertTrue(app.staticTexts["Nothing left here"].waitForExistence(timeout: 10), "deleted photos stayed on the grid")
  }

  /// By coordinates: XCTest's own tap sometimes picks the corner outside the button's capsule.
  @MainActor private func tapMiddle(_ button: XCUIElement) {
    button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
  }

  @MainActor private func allowDelete() throws {
    let delete = springboard.alerts.buttons["Delete"]
    XCTAssertTrue(delete.waitForExistence(timeout: 30), "iOS never asked")
    sleep(1)  // a tap while the alert is still sliding in is ignored
    delete.tap()
    waitUntil { !delete.exists }
  }

  /// "Delete 1,716 photos" → 1716; 0 without a number.
  private func number(in label: String) -> Int {
    label.firstMatch(of: /[\d,]+/).flatMap { Int($0.0.replacingOccurrences(of: ",", with: "")) } ?? 0
  }

  @MainActor private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
  }

  @MainActor private func shot(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
