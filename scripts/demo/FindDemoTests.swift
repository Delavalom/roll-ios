import XCTest

/// Roll 1.1's Clear + Find demo, recorded on the Roll-Demo simulator with the real EmbeddingGemma. The library is the
/// 200 CC0 fixtures plus the CC0 Lisbon demo trip (`scripts/make_demo_trip.py`). Deletes nothing: swipes are
/// undone, nothing is applied. Make album adds the trip to an album in the simulator's library (an add, never a delete).
///
/// Environment (prefix `TEST_RUNNER_` for xcodebuild): `ROLL_MODEL_PATH` (unpacked model folder), `DEMO_QUERIES`
/// (`|`-separated; the first is the trip), `DEMO_MARKERS` (one "<unix time> <segment>" line per step), `ROLL_SHOTS`
/// (a PNG per step, also the App Store screenshot sources), `DEMO_ALBUM_NAME` (optional: types this album name).
final class FindDemoTests: XCTestCase {
  private var env: [String: String] { ProcessInfo.processInfo.environment }
  private var queries: [String] {
    (env["DEMO_QUERIES"] ?? "Lisbon 2024").split(separator: "|").map(String.init)
  }

  override func setUp() {
    continueAfterFailure = false
  }

  /// Waits for the model and the index, then asks each query once and logs what came back (pick queries with this).
  @MainActor
  func testFindScout() throws {
    let app = launch()
    waitForReady(app)
    shot("s00-home")
    for (i, query) in queries.enumerated() {
      ask(app, query, typing: false)
      let labels = app.staticTexts.allElementsBoundByIndex.map(\.label)
        .filter { $0.contains("photo") || $0.contains("Compared") || $0.contains("weaker") || $0.contains("matched") || $0.contains("May") }
      print("SCOUT \(query) => \(labels)")
      shot("s\(String(format: "%02d", i + 1))-\(query.replacingOccurrences(of: " ", with: "_"))")
      newSearch(app)
    }
  }

  /// The recorded run. Find: type the trip, read the answer by day, Make album, created, keep it updated. Then Clear:
  /// a pile from Home, swiped and undone.
  @MainActor
  func testFindShowcase() throws {
    let app = launch()
    waitForReady(app)
    mark("home")
    shot("c0-home")
    sleep(2)

    // Find
    mark("find-type")
    ask(app, queries[0], typing: true)
    mark("find-answer")
    sleep(3)
    shot("f1-answer")
    // The answer lands scrolled to its end; go back to the question and read it down, a day at a time.
    for _ in 0..<4 { app.swipeDown(velocity: .fast) }
    sleep(1)
    mark("find-top")
    sleep(2)
    shot("f2-top")
    app.swipeUp(velocity: .slow)
    sleep(2)
    shot("f2-sections")
    app.swipeUp(velocity: .slow)
    sleep(2)
    shot("f2-sections-2")
    mark("find-read-end")

    let make = app.buttons["ask.makeAlbum"]
    XCTAssertTrue(make.waitForExistence(timeout: 10), "no Make album on the answer")
    reveal(make, in: app)
    mark("find-make-album")
    make.tap()
    let create = app.buttons["album.create"]
    XCTAssertTrue(create.waitForExistence(timeout: 10), "the Make album grid didn't open")
    waitUntil(timeout: 5) { create.isEnabled }
    sleep(2)
    // DEMO_ALBUM_NAME renames the album, typed on screen: a second take can't reuse a name the first one created
    // (Roll would say "Already in").
    if let name = env["DEMO_ALBUM_NAME"], !name.isEmpty {
      let field = app.textFields["album.name"]
      field.tap()
      sleep(1)
      if let current = field.value as? String, !current.isEmpty {
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
      }
      for ch in name {
        field.typeText(String(ch))
        RunLoop.current.run(until: Date().addingTimeInterval(0.08))
      }
      field.typeText("\n")
      sleep(1)
    }
    sleep(1)
    shot("f3-make-album")
    mark("find-create")
    create.tap()
    let created = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Added ' OR label BEGINSWITH 'Already in'")).firstMatch
    XCTAssertTrue(created.waitForExistence(timeout: 30), "the album wasn't created")
    mark("find-created")
    sleep(3)
    shot("f4-created")
    let keep = app.buttons["album.keepUpdated"]
    if keep.exists {
      mark("find-keep")
      keep.tap()
      sleep(3)
      shot("f5-kept-updated")
    }
    mark("find-end")
    if app.buttons["album.done"].exists { app.buttons["album.done"].tap() }
    sleep(2)
    newSearch(app)

    // Clear
    // The demo library has no screenshots (its images are added, not captured), so Clear shows the Blurry pile.
    let card = app.buttons["home.card.blurry"]
    XCTAssertTrue(card.waitForExistence(timeout: 10), "no Blurry card on Home")
    if !card.isHittable { app.swipeUp(velocity: .slow); sleep(1) }
    mark("clear-blurry")
    card.tap()
    swipeAndUndo(app, prefix: "c-blurry")
    mark("clear-blurry-end")
    app.buttons["Back"].tap()
    sleep(2)
    mark("end")
  }

  // MARK: Steps

  @MainActor
  private func launch() -> XCUIApplication {
    let app = XCUIApplication()
    // -UITestReleaseFeatures: no "Make a video" (memory videos are off in Release), so the footage matches the store build.
    app.launchArguments += ["-UITestSkipPaywall", "-UITestReleaseFeatures", "-onboardingComplete", "YES"]
    if let path = env["ROLL_MODEL_PATH"] { app.launchEnvironment["EGCM_MODEL_PATH"] = path }
    app.launch()
    let allow = app.buttons["Allow Photos access"]
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    allowPhotosAccessIfAsked()
    return app
  }

  /// Model loaded and the library read (a new install compiles the model first: allow a long wait).
  @MainActor
  private func waitForReady(_ app: XCUIApplication) {
    XCTAssertTrue(app.buttons["home.card.blurry"].waitForExistence(timeout: 120))
    let composer = app.textFields["ask.composer"]
    XCTAssertTrue(composer.waitForExistence(timeout: 30))
    let failed = app.staticTexts.containing(NSPredicate(format: "label CONTAINS \"didn't finish\"")).firstMatch
    waitUntil(timeout: 2400) { composer.isEnabled || failed.exists }
    XCTAssertFalse(failed.exists, "the on-device model failed to load")
    let reading = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Looking at' OR label BEGINSWITH 'Reading your library'")).firstMatch
    waitUntil(timeout: 20) { reading.exists }
    waitUntil(timeout: 2400) { !reading.exists }
    sleep(8)
  }

  @MainActor
  private func ask(_ app: XCUIApplication, _ query: String, typing: Bool) {
    let composer = app.textFields["ask.composer"]
    XCTAssertTrue(composer.waitForExistence(timeout: 10))
    composer.tap()
    sleep(1)
    if typing {
      for ch in query {
        composer.typeText(String(ch))
        RunLoop.current.run(until: Date().addingTimeInterval(0.09))
      }
      sleep(1)
    } else {
      composer.typeText(query)
    }
    composer.typeText("\n")
    let compared = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Compared '")).firstMatch
    XCTAssertTrue(compared.waitForExistence(timeout: 60), "the answer to \(query) never arrived")
    sleep(2)
  }

  @MainActor
  private func newSearch(_ app: XCUIApplication) {
    let button = app.buttons["New search"]
    if !button.isHittable { app.swipeDown(); app.swipeDown(); sleep(1) }
    if button.exists { button.tap() }
    sleep(2)
  }

  /// Delete, keep, delete (queued only), then undo twice. Nothing is applied.
  @MainActor
  private func swipeAndUndo(_ app: XCUIApplication, prefix: String) {
    let queued = app.staticTexts["swipe.queued"]
    XCTAssertTrue(queued.waitForExistence(timeout: 30))
    let keep = app.buttons["Keep"]
    waitUntil(timeout: 30) { keep.exists && keep.isEnabled }
    sleep(2)
    shot("\(prefix)-swipe")
    let top = app.descendants(matching: .any)["swipe.topCard"].firstMatch
    if top.exists { top.swipeLeft(velocity: .slow) }
    sleep(2)
    keep.tap()
    sleep(2)
    if top.exists { top.swipeLeft(velocity: .slow) }
    sleep(2)
    shot("\(prefix)-swiped")
    app.buttons["Undo"].tap()
    sleep(2)
    app.buttons["Undo"].tap()
    sleep(2)
  }

  // MARK: Helpers

  @MainActor
  private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
    for _ in 0..<4 where !element.isHittable { app.swipeUp() }
  }

  private func mark(_ name: String) {
    guard let file = env["DEMO_MARKERS"] else { return }
    let line = String(format: "%.3f %@\n", Date().timeIntervalSince1970, name)
    if let handle = FileHandle(forWritingAtPath: file) {
      handle.seekToEndOfFile()
      handle.write(Data(line.utf8))
      try? handle.close()
    } else {
      try? Data(line.utf8).write(to: URL(fileURLWithPath: file))
    }
  }

  @MainActor
  private func shot(_ name: String) {
    guard let folder = env["ROLL_SHOTS"] else { return }
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
  }

  /// The Photos permission prompt belongs to SpringBoard.
  @MainActor
  private func allowPhotosAccessIfAsked() {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = springboard.alerts.buttons.matching(NSPredicate(
      format: "label CONTAINS[c] 'Full Access' OR label CONTAINS[c] 'All Photos' OR label ==[c] 'Allow'")).firstMatch
    if allow.waitForExistence(timeout: 10) { allow.tap() }
  }

  @MainActor
  private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
  }
}
