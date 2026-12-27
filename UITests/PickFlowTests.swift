import XCTest

/// Pick to delete on the seeded Roll-QA simulator, down to the iOS prompt: Duplicates (all marked at the start), a day of
/// Similar shots, the screenshots grid with "Try with 10 first", and the Clean up checklist. They delete seeded photos,
/// so re-seed afterwards, and they never run on a real phone.
final class PickFlowTests: XCTestCase {
  @MainActor private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

  override func setUpWithError() throws {
    continueAfterFailure = false
    #if !targetEnvironment(simulator)
      throw XCTSkip("deletes photos: simulator only")
    #endif
  }

  @MainActor
  func testDuplicatesDeleteAllAtOnce() throws {
    let app = try home()
    try open("duplicates", in: app)
    let delete = app.buttons["picks.delete"]
    XCTAssertTrue(delete.waitForExistence(timeout: 15))
    let all = number(in: delete.label)
    XCTAssertGreaterThan(all, 0, "every extra copy starts marked: \(delete.label)")
    shot("duplicates")

    // Keep one more copy, then the first can go; the last one that stays can't.
    let kept = app.buttons["set.0.shot.0"], copy = app.buttons["set.0.shot.1"]
    XCTAssertEqual([kept.label, copy.label], ["Stays", "Goes"])
    copy.tap()
    waitUntil { copy.label == "Stays" }
    XCTAssertEqual(number(in: delete.label), all - 1)
    kept.tap()
    waitUntil { kept.label == "Goes" }
    copy.tap()
    sleep(1)
    XCTAssertEqual(copy.label, "Stays", "one of a set always stays")
    shot("duplicates-refused")
    kept.tap()
    copy.tap()
    waitUntil { copy.label == "Goes" && delete.isEnabled }
    XCTAssertEqual(number(in: delete.label), all)

    tapMiddle(delete)
    try confirm(all, in: app, shotName: "duplicates-check")
    app.buttons["Done"].tap()
    // Two shots kept from different sets can look alike: they're a new, smaller round, never the old one.
    let empty = app.staticTexts["No duplicates found"]
    waitUntil(timeout: 15) { empty.exists || (delete.exists && self.number(in: delete.label) < all) }
    XCTAssertTrue(empty.exists || number(in: delete.label) < all)
    shot("duplicates-after")
  }

  @MainActor
  func testSimilarShotsByDay() throws {
    let app = try home()
    try open("similarShots", in: app)
    let delete = app.buttons["picks.delete"], day = app.buttons["day.0.tick"]
    XCTAssertTrue(day.waitForExistence(timeout: 15))
    XCTAssertFalse(delete.isEnabled, "nothing is picked until a day is")
    shot("similar")
    app.buttons["day.0.look"].tap()
    let pick = app.buttons["day.pick"]
    XCTAssertTrue(pick.waitForExistence(timeout: 10))
    let count = number(in: pick.label)
    sleep(1)
    shot("similar-day")
    pick.tap()
    waitUntil { delete.isEnabled }
    XCTAssertEqual(number(in: delete.label), count)
    shot("similar-picked")
    tapMiddle(delete)
    try confirm(count, in: app, shotName: "similar-check")
  }

  /// Needs 21 screenshots or more for "Try with 10 first"; the plain seed has 12 (then it deletes them in one go).
  @MainActor
  func testScreenshotsGrid() throws {
    let app = try home()
    try open("screenshots", in: app)
    let delete = app.buttons["picks.delete"], count = app.staticTexts["picks.count"]
    XCTAssertTrue(app.buttons["pick.cell.0"].waitForExistence(timeout: 15))
    XCTAssertFalse(delete.isEnabled, "nothing is picked at the start")
    shot("grid")
    // Drag across the first row, then tap one of them back.
    app.buttons["pick.cell.0"].press(forDuration: 0.05, thenDragTo: app.buttons["pick.cell.3"])
    waitUntil { count.label.hasPrefix("4 of") }
    XCTAssertTrue(count.label.hasPrefix("4 of"), count.label)
    app.buttons["pick.cell.2"].tap()
    waitUntil { count.label.hasPrefix("3 of") }
    XCTAssertEqual(number(in: delete.label), 3)
    shot("grid-picked")
    app.buttons["pick.cell.5"].press(forDuration: 1.2)
    XCTAssertTrue(app.buttons["Open full screen"].waitForExistence(timeout: 5), "holding a photo shows it")
    shot("grid-preview")
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.6)).tap()
    waitUntil { !app.buttons["Open full screen"].exists }
    sleep(1)

    app.buttons["picks.all"].tap()
    waitUntil { self.number(in: delete.label) > 3 }
    let all = number(in: delete.label)
    shot("grid-all")
    tapMiddle(delete)
    let trial = app.buttons["commit.try"]
    guard all > 20 else {
      XCTAssertTrue(app.buttons["commit.apply"].waitForExistence(timeout: 15))
      XCTAssertFalse(trial.exists)
      return
    }
    XCTAssertTrue(trial.waitForExistence(timeout: 15))
    sleep(1)
    shot("check")
    trial.tap()
    try allowDelete()
    let rest = app.buttons["Looks good, delete the other \((all - 10).formatted())"]
    XCTAssertTrue(rest.waitForExistence(timeout: 30))
    shot("tried")
    rest.tap()
    let prompts = (all - 10 + 499) / 500
    for _ in 0..<prompts { try allowDelete() }
    XCTAssertTrue(app.staticTexts["Deleted \(all.formatted())"].waitForExistence(timeout: 60), "the report counts the first 10")
    sleep(1)
    shot("done")
  }

  @MainActor
  func testCleanUpChecklist() throws {
    let app = try home()
    let button = app.buttons["home.cleanUp"]
    XCTAssertTrue(button.waitForExistence(timeout: 30))
    shot("home")
    button.tap()
    let duplicates = app.buttons["cleanup.duplicates.tick"], delete = app.buttons["picks.delete"]
    XCTAssertTrue(duplicates.waitForExistence(timeout: 30))
    XCTAssertTrue(duplicates.isSelected)
    XCTAssertFalse(app.buttons["cleanup.similarShots.tick"].isSelected)
    shot("cleanup")
    let before = number(in: delete.label)
    app.buttons["cleanup.duplicates.look"].tap()
    let copy = app.buttons["set.0.shot.1"]
    XCTAssertTrue(copy.waitForExistence(timeout: 10))
    copy.tap()
    waitUntil { copy.label == "Stays" }
    shot("cleanup-inside")
    app.buttons["picks.done"].tap()
    waitUntil { self.number(in: delete.label) == before - 1 }
    XCTAssertEqual(max(0, number(in: delete.label)), before - 1, "keeping one more inside changes the total")
    // The seed doesn't always have similar shots.
    let similar = app.buttons["cleanup.similarShots.tick"]
    (similar.isEnabled ? similar : app.buttons["cleanup.veryBlurry.tick"]).tap()
    waitUntil { delete.isEnabled }
    sleep(1)
    shot("cleanup-ticked")
    tapMiddle(delete)
    XCTAssertTrue(app.buttons["commit.apply"].waitForExistence(timeout: 15))
    sleep(1)
    shot("cleanup-check")
  }

  /// A search's answer and a pile's grid button open the same grid, with nothing marked. Deletes nothing.
  @MainActor
  func testPickFromAnswerAndFromPile() throws {
    // The stub embedder never clears the nothing-found test; a kind of photo matches however few are left.
    let app = try home(["-UITestNoRefusal"])
    // A search only finds what was read: Home shows the library's size once it's through.
    let read = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'photos and videos · about'")).firstMatch
    XCTAssertTrue(read.waitForExistence(timeout: 120), "the library was read")
    let composer = app.textFields["ask.composer"]
    XCTAssertTrue(composer.waitForExistence(timeout: 10))
    waitUntil(timeout: 60) { composer.isEnabled }
    composer.tap()
    composer.typeText("screenshots\n")
    let pick = app.buttons["ask.pick"]
    XCTAssertTrue(pick.waitForExistence(timeout: 30), "the answer has photos to pick from")
    sleep(3)
    shot("answer")
    for _ in 0..<4 where !pick.isHittable { app.swipeUp() }
    pick.tap()
    try pickAllAndCancel(in: app, shotName: "answer-grid")

    app.terminate()
    _ = try home()  // starts from nothing again: wait until the library is read
    app.tabBars.buttons["Swipefiles"].tap()
    let pile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Screenshots'")).firstMatch
    XCTAssertTrue(pile.waitForExistence(timeout: 30))
    pile.tap()
    let grid = app.buttons["swipe.grid"]
    _ = grid.waitForExistence(timeout: 30)
    sleep(2)
    shot("pile")
    XCTAssertTrue(grid.exists)
    grid.tap()
    try pickAllAndCancel(in: app, shotName: "pile-grid")
  }

  @MainActor private func pickAllAndCancel(in app: XCUIApplication, shotName: String) throws {
    let delete = app.buttons["picks.delete"]
    XCTAssertTrue(app.buttons["pick.cell.0"].waitForExistence(timeout: 20))
    XCTAssertFalse(delete.isEnabled, "nothing is picked at the start")
    sleep(1)
    shot(shotName)
    app.buttons["picks.all"].tap()
    waitUntil { delete.isEnabled }
    let count = number(in: delete.label)
    XCTAssertGreaterThan(count, 0)
    sleep(1)
    tapMiddle(delete)
    let apply = app.buttons["commit.apply"]
    _ = apply.waitForExistence(timeout: 15)
    shot("\(shotName)-check")
    XCTAssertTrue(apply.exists)
    waitUntil { apply.isEnabled }
    // Picking every shot of a set keeps one back, and the last check says so.
    let kept = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'kept so a set'")).firstMatch
    XCTAssertEqual(number(in: apply.label) + (kept.exists ? number(in: kept.label) : 0), count)
    app.buttons["Cancel"].tap()
    waitUntil { !apply.exists && delete.isHittable }
    XCTAssertEqual(number(in: delete.label), count, "cancelling keeps the picks")
  }

  /// Blurry's note and Squish's before and after (screenshots; deletes nothing).
  @MainActor
  func testBlurryAndSquish() throws {
    let app = try home()
    for kind in ["blurry", "bigVideos"] {
      let card = app.buttons["home.card.\(kind)"]
      for _ in 0..<3 where !card.isHittable { app.swipeUp() }
      card.tap()
      sleep(5)
      shot(kind)
      let video = app.buttons.matching(identifier: "squish.item").firstMatch
      if kind == "bigVideos" {
        XCTAssertTrue(video.waitForExistence(timeout: 15))
        sleep(5)  // a video starts selected once its format is checked
        if !video.isSelected { video.tap() }
        waitUntil { video.isSelected }
        XCTAssertTrue(video.isSelected)
        sleep(1)
        shot("bigVideos-picked")
      }
      app.navigationBars.buttons.element(boundBy: 0).tap()
      sleep(1)
    }
  }

  // MARK: -

  @MainActor private func home(_ extra: [String] = []) throws -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestSkipPaywall", "-onboardingComplete", "YES", "-UITestStubEmbedder", "-UITestResetState",
                            "-UITestUnlockPro"]
    app.launchArguments += extra
    app.launch()
    let allowInApp = app.buttons["home.photosAccess.continue"]
    if allowInApp.waitForExistence(timeout: 5) { allowInApp.tap() }
    let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Full Access'")).firstMatch
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    XCTAssertTrue(app.buttons["home.card.duplicates"].waitForExistence(timeout: 60))
    let reading = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Looking at' OR label BEGINSWITH 'Reading your library'")).firstMatch
    waitUntil(timeout: 300) { !reading.exists }
    sleep(7)  // Home rescans at most every 5 s
    return app
  }

  @MainActor private func open(_ kind: String, in app: XCUIApplication) throws {
    let card = app.buttons["home.card.\(kind)"]
    if card.label.contains(" 0 ") { throw XCTSkip("the seed has none left (\(card.label)): re-seed") }
    for _ in 0..<3 where !card.isHittable { app.swipeUp() }
    card.tap()
  }

  /// The last check says `count`, iOS asks, and the report says `count` went.
  @MainActor private func confirm(_ count: Int, in app: XCUIApplication, shotName: String) throws {
    let apply = app.buttons["commit.apply"]
    XCTAssertTrue(apply.waitForExistence(timeout: 15))
    waitUntil { apply.isEnabled }
    XCTAssertEqual(number(in: apply.label), count, apply.label)
    sleep(1)
    shot(shotName)
    apply.tap()
    try allowDelete()
    XCTAssertTrue(app.staticTexts["Deleted \(count.formatted())"].waitForExistence(timeout: 30))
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

  /// "Delete 1,716 copies" → 1716; 0 without a number.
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
