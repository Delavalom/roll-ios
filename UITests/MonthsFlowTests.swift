import XCTest

/// "Month by month" on the seeded simulator: Home's card, the list, swiping a whole month and going on to the next one.
/// Keeps everything but one photo, which is only queued: nothing is deleted.
/// `TEST_RUNNER_ROLL_SHOTS=<folder>` also writes the screenshots there.
final class MonthsFlowTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testAMonthEndsAndOffersTheNextOne() throws {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestSkipPaywall", "-UITestStubEmbedder", "-UITestResetState", "-onboardingComplete", "YES"]
    app.launch()

    let card = app.buttons["home.card.months"]
    XCTAssertTrue(card.waitForExistence(timeout: 60), "no Month by month card")
    sleep(6)  // the library read settles
    shot("months-home")
    card.tap()

    // The smallest month that's open.
    let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'months.'"))
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
    shot("months-list")
    XCTAssertGreaterThan(rows.count, 1, "the seeded library has more than one month")
    func items(_ row: XCUIElement) -> Int {
      row.label.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.first ?? .max
    }
    let row = try XCTUnwrap(rows.allElementsBoundByIndex.min { items($0) < items($1) })
    let id = row.identifier, count = items(row)
    XCTAssertLessThan(count, 20)
    row.tap()

    let keep = app.buttons["Keep"], delete = app.buttons["Delete"]
    for swiped in 0..<count {
      waitUntil(timeout: 30) { keep.exists && keep.isEnabled }
      XCTAssertTrue(keep.exists && keep.isEnabled, "card \(swiped + 1) never became decidable")
      XCTAssertEqual(app.staticTexts["swipe.status"].label, "\(count - swiped) to go")
      if swiped == 0 { shot("months-deck") }
      (swiped == 0 ? delete : keep).tap()
      sleep(1)
    }
    let next = app.buttons["swipe.next"]
    XCTAssertTrue(next.waitForExistence(timeout: 10), "no next month after the last card")
    XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'is done'")).firstMatch.exists)
    XCTAssertTrue(app.staticTexts["swipe.queued"].label.hasPrefix("1 queued"))
    shot("months-done")
    next.tap()
    XCTAssertTrue(app.staticTexts["swipe.status"].waitForExistence(timeout: 20), "the next month didn't open")

    app.buttons["Back"].tap()
    let done = app.descendants(matching: .any)[id]
    XCTAssertTrue(done.waitForExistence(timeout: 10))
    waitUntil(timeout: 10) { done.label.contains("Done") }
    XCTAssertTrue(done.label.contains("Done"), done.label)
    XCTAssertTrue(app.staticTexts["months.progress"].label.hasPrefix("1 of "))
    shot("months-list-after")

    // What's queued from a done month can still be applied.
    let review = app.buttons["months.review"]
    XCTAssertTrue(review.waitForExistence(timeout: 10), "no way to apply what's queued")
    XCTAssertTrue(review.label.contains("1 item"), review.label)
    review.tap()
    let apply = app.buttons["commit.apply"]
    XCTAssertTrue(apply.waitForExistence(timeout: 15), "the review sheet didn't open")
    XCTAssertTrue(apply.label.hasPrefix("Delete 1 photo"), apply.label)
    app.buttons["Cancel"].tap()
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
