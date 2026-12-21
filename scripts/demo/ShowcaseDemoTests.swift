import XCTest

/// The showcase demo video, recorded on the Roll-Demo simulator with the real EmbeddingGemma (run it
/// with scripts/demo/record.sh). Deletes nothing: every swipe is undone or stays queued, nothing is applied.
///
/// Environment (prefix `TEST_RUNNER_` for xcodebuild): `ROLL_MODEL_PATH` (unpacked model folder), `DEMO_QUERIES`
/// (queries separated by `|`), `DEMO_MARKERS` (a file that gets one "<unix time> <segment>" line per step, to cut the
/// screen recording), `ROLL_SHOTS` (PNG per step).
final class ShowcaseDemoTests: XCTestCase {
  private var env: [String: String] { ProcessInfo.processInfo.environment }

  override func setUp() {
    continueAfterFailure = false
  }

  /// First launch: loads the model, reads the library, then asks each query in `DEMO_QUERIES` and logs what came back.
  @MainActor
  func testScoutQueries() throws {
    let app = launch()
    waitForReady(app)
    shot("s00-home")
    let queries = (env["DEMO_QUERIES"] ?? "receipts").split(separator: "|").map(String.init)
    for (i, query) in queries.enumerated() {
      ask(app, query, typing: false)
      sleep(2)
      let labels = app.staticTexts.allElementsBoundByIndex.map(\.label)
        .filter { $0.contains("photo") || $0.contains("more") || $0.contains("Compared") || $0.contains("folded") }
      print("SCOUT \(query) => \(labels)")
      shot("s\(String(format: "%02d", i + 1))-\(query.replacingOccurrences(of: " ", with: "_"))")
      newSearch(app)
    }
  }

  /// The recorded run: Ask Roll with typed queries, then Home's piles and a swipe with undo.
  @MainActor
  func testShowcase() throws {
    let app = launch()
    waitForReady(app)
    let queries = (env["DEMO_QUERIES"] ?? "receipts").split(separator: "|").map(String.init)

    mark("home")
    sleep(3)
    app.swipeUp(velocity: .slow)
    sleep(2)
    app.swipeDown(velocity: .slow)
    sleep(2)

    for (i, query) in queries.enumerated() {
      mark("ask\(i + 1)")
      ask(app, query, typing: true)
      mark("ask\(i + 1)-answer")
      sleep(3)
      app.swipeUp(velocity: .slow)
      sleep(2)
      shot("r\(i + 1)-answer")
      if i == 0 {
        // The first answer also shows a swipe through its matches, with undo.
        let swipe = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Swipe through'")).firstMatch
        if swipe.exists {
          if !swipe.isHittable { app.swipeUp(); sleep(1) }
          mark("ask1-swipe")
          swipe.tap()
          swipeAndUndo(app, prefix: "ask1")
          app.buttons["Back"].tap()
          sleep(2)
        }
      }
      mark("ask\(i + 1)-end")
      newSearch(app)
      sleep(1)
    }

    // Seeded with `simctl addmedia`, nothing is a screenshot or a burst: the Duplicates and Blurry cards have items.
    for (kind, name) in [("duplicates", "duplicates"), ("blurry", "blurry")] {
      let card = app.buttons["home.card.\(kind)"]
      guard card.waitForExistence(timeout: 10) else { continue }
      if !card.isHittable { app.swipeUp(velocity: .slow); sleep(1) }
      mark("pile-\(name)")
      card.tap()
      if kind == "duplicates" {
        sleep(4)
        let group = app.descendants(matching: .any)["duplicates.group"].firstMatch
        if group.exists {
          group.tap()
          sleep(4)
          shot("p-duplicates-group")
          app.navigationBars.buttons.element(boundBy: 0).tap()
          sleep(2)
        }
        mark("pile-\(name)-end")
        app.navigationBars.buttons.element(boundBy: 0).tap()
      } else {
        swipeAndUndo(app, prefix: name)
        mark("pile-\(name)-end")
        app.buttons["Back"].tap()
      }
      sleep(2)
    }
    mark("end")
  }

  // MARK: Steps

  @MainActor
  private func launch() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestSkipPaywall", "-onboardingComplete", "YES"]
    if let path = env["ROLL_MODEL_PATH"] { app.launchEnvironment["EGCM_MODEL_PATH"] = path }
    app.launch()
    let allow = app.buttons["Allow Photos access"]
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    allowPhotosAccessIfAsked()
    return app
  }

  /// Model loaded and the library read (the first launch compiles the model: allow a long wait).
  @MainActor
  private func waitForReady(_ app: XCUIApplication) {
    XCTAssertTrue(app.buttons["home.card.screenshots"].waitForExistence(timeout: 120))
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
        RunLoop.current.run(until: Date().addingTimeInterval(0.06))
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

  /// Delete, keep, delete (queued only), then undo the last one. Nothing is applied.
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
    shot("\(prefix)-undone")
  }

  // MARK: Helpers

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
