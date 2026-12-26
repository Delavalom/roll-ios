import XCTest

/// "On this day" on the seeded simulator (`just seed-sim` the same day: 3 of its photos are dated today, 1 and 3 years
/// ago): Home's card, swiping through the day, and the card saying it's done. Keeps everything: nothing is deleted.
/// `TEST_RUNNER_ROLL_SHOTS=<folder>` also writes the screenshots there.
final class OnThisDayFlowTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testSwipingThroughTheDayFinishesIt() throws {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestSkipPaywall", "-UITestStubEmbedder", "-UITestResetState", "-onboardingComplete", "YES"]
    app.launch()

    let card = app.buttons["home.card.onThisDay"]
    XCTAssertTrue(card.waitForExistence(timeout: 60), "no On this day card: was the simulator seeded today?")
    waitUntil(timeout: 30) { card.label.contains("3 photos") }
    XCTAssertTrue(card.label.contains("3 photos"), card.label)
    sleep(2)
    shot("thisday-home")
    card.tap()

    let keep = app.buttons["Keep"]
    for swiped in 0..<3 {
      waitUntil(timeout: 30) { keep.exists && keep.isEnabled }
      XCTAssertTrue(keep.exists && keep.isEnabled, "card \(swiped + 1) never became decidable")
      if swiped == 0 { shot("thisday-deck") }
      keep.tap()
      sleep(1)
    }
    XCTAssertTrue(app.staticTexts["All caught up"].waitForExistence(timeout: 10))
    app.buttons["Back"].tap()

    XCTAssertTrue(card.waitForExistence(timeout: 10), "the card left Home")
    waitUntil(timeout: 10) { card.label.contains("Done for today") }
    XCTAssertTrue(card.label.contains("Done for today"), card.label)
    shot("thisday-done")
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
