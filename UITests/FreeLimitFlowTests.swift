import XCTest

/// The free limit on the seeded simulator (`just seed-sim`): it's said while swiping, before it's passed; the done
/// screen says what it held back; and unlocking there finishes the rest. Deletes 5 seeded screenshots.
/// `TEST_RUNNER_ROLL_SHOTS=<folder>` also writes the screenshots there.
final class FreeLimitFlowTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testTheLimitIsSaidWhileSwipingAndOnTheDoneScreen() throws {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestSkipPaywall", "-UITestStubEmbedder", "-UITestResetState", "-UITestLocalPlan",
                            "-UITestFreeLeft", "3", "-onboardingComplete", "YES"]
    app.launch()
    let card = app.buttons["home.card.screenshots"]
    XCTAssertTrue(card.waitForExistence(timeout: 60))
    waitUntil(timeout: 60) { card.label.contains(/\d+ screenshots/) }
    // Home's card opens the pick grid (PickLimitFlowTests); the pile to swipe through is under Swipefiles.
    app.tabBars.buttons["Swipefiles"].tap()
    let pile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Screenshots'")).firstMatch
    XCTAssertTrue(pile.waitForExistence(timeout: 15))
    pile.tap()

    let left = app.staticTexts["swipe.freeLeft"], notice = app.buttons["swipe.freeLimit"]
    XCTAssertTrue(left.waitForExistence(timeout: 120), "the pile doesn't say how many are free")
    XCTAssertEqual(left.label, "3 free cleanups left")
    shot("limit-1-start")
    swipeAway(app, upTo: 2)
    waitUntil(timeout: 10) { left.label == "1 free cleanup left" }
    XCTAssertEqual(left.label, "1 free cleanup left")
    XCTAssertFalse(notice.exists)

    swipeAway(app, upTo: 3)
    XCTAssertTrue(notice.waitForExistence(timeout: 10), "nothing said the free ones ran out")
    XCTAssertTrue(notice.label.contains("No free cleanups left"), notice.label)
    shot("limit-2-reached")
    swipeAway(app, upTo: 5)
    waitUntil(timeout: 10) { notice.label.contains("2 of these need Roll Pro") }
    XCTAssertTrue(notice.label.contains("2 of these need Roll Pro"), notice.label)
    shot("limit-3-past")

    app.buttons["Review & apply"].tap()
    try delete(3, in: app)
    XCTAssertTrue(app.staticTexts["Deleted 3"].waitForExistence(timeout: 30))
    let held = app.buttons["commit.heldBack"]
    XCTAssertTrue(held.waitForExistence(timeout: 10), "the done screen hides what was held back")
    XCTAssertTrue(held.label.contains("2 more need Roll Pro"), held.label)
    shot("limit-4-done")

    // Closing the paywall keeps the done screen.
    held.tap()
    XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 10))
    app.buttons["Close"].tap()
    XCTAssertTrue(app.staticTexts["Deleted 3"].waitForExistence(timeout: 10), "the done screen went away")

    // Unlocking finishes the rest here, and the report covers both runs.
    held.tap()
    let unlock = app.buttons["Unlock for $14.99"]
    XCTAssertTrue(unlock.waitForExistence(timeout: 15))
    unlock.tap()
    try delete(2, in: app)
    XCTAssertTrue(app.staticTexts["Deleted 5"].waitForExistence(timeout: 30), "the second run forgot the first")
    XCTAssertFalse(held.exists)
    shot("limit-5-unlocked")
    app.buttons["Done"].tap()
    waitUntil(timeout: 10) { app.buttons["Keep"].exists && app.buttons["Keep"].isHittable }
    XCTAssertFalse(left.exists || notice.exists, "Roll Pro has no limit to talk about")
  }

  @MainActor
  private func swipeAway(_ app: XCUIApplication, upTo count: Int) {
    let queued = app.staticTexts["swipe.queued"], keep = app.buttons["Keep"]
    while !queued.label.hasPrefix("\(count) queued") {
      waitUntil(timeout: 30) { keep.exists && keep.isEnabled }
      XCTAssertTrue(keep.exists && keep.isEnabled, "the top card never became decidable (\(queued.label))")
      let before = queued.label
      app.buttons["Delete"].tap()
      waitUntil(timeout: 10) { queued.label != before }
      XCTAssertNotEqual(queued.label, before, "a swipe wasn't queued")
    }
  }

  @MainActor
  private func delete(_ count: Int, in app: XCUIApplication) throws {
    let apply = app.buttons.matching(NSPredicate(format: "identifier == 'commit.apply' AND label BEGINSWITH 'Delete \(count) photos'")).firstMatch
    XCTAssertTrue(apply.waitForExistence(timeout: 20), "the review doesn't offer \(count)")
    waitUntil(timeout: 10) { apply.isEnabled }
    apply.tap()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let deadline = Date().addingTimeInterval(90)  // just after seeding, the simulator's Photos can take a while to ask
    while Date() < deadline {
      for alert in [springboard.alerts.firstMatch, app.alerts.firstMatch] where alert.exists {
        if alert.buttons["Delete"].exists { return alert.buttons["Delete"].tap() }
      }
      RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }
    XCTFail("the delete confirmation never appeared")
  }

  @MainActor
  private func shot(_ name: String) {
    let png = XCUIScreen.main.screenshot().pngRepresentation
    let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    if let folder = ProcessInfo.processInfo.environment["ROLL_SHOTS"] {
      try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
  }

  @MainActor
  private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
  }
}
