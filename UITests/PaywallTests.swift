import XCTest

/// `-UITestOpen paywall` (DEBUG only) opens the paywall on launch; `-UITestSkipPaywall` keeps onboarding from
/// showing a second one underneath, and `-UITestResetState` keeps Home from loading a number behind it, so the header
/// is the generic one. Checks the header, the one-time Roll Pro price, the button, the terms and the legal links.
///
/// A UI test never gets the production RevenueCat key: each fresh install would count as a customer
/// (docs/data-rules/customer-counts.md). So the everyday test shows a local $14.99 plan (`-UITestLocalPlan`: no key, no
/// network), and the one that loads the real offering uses the Test Store and only runs when asked.
final class PaywallTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testPaywallShowsOneTimePurchase() throws {
    let app = launchPaywall("-UITestLocalPlan")
    XCTAssertTrue(price(in: app).waitForExistence(timeout: 15), "the Roll Pro price never appeared")
    checkOneTimePurchase(in: app)
  }

  /// RevenueCat's own path: the current offering, its lifetime package and the store's price.
  /// `TEST_RUNNER_ROLL_TEST_STORE=1 xcodebuild test … -only-testing:RollUITests/PaywallTests`.
  @MainActor
  func testPaywallShowsTheTestStoreOffering() throws {
    guard ProcessInfo.processInfo.environment["ROLL_TEST_STORE"] == "1" else {
      throw XCTSkip("Off by default: the Test Store is in Roll's own RevenueCat project, so a fresh install here counts "
        + "as one new customer. Run it with TEST_RUNNER_ROLL_TEST_STORE=1.")
    }
    let app = launchPaywall("-RCTestStore")
    if !price(in: app).waitForExistence(timeout: 45) {
      if app.buttons["Try Again"].exists {
        throw XCTSkip("Roll Pro couldn't load: set RC_TEST_STORE_KEY in Team.xcconfig (RevenueCat, API keys, Test "
          + "Store; it starts with test_) and check the network.")
      }
      XCTFail("the Roll Pro price never appeared")
    }
    checkOneTimePurchase(in: app)
  }

  @MainActor
  private func launchPaywall(_ source: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += ["-UITestOpen", "paywall", "-UITestSkipPaywall", "-UITestResetState", source]
    app.launch()

    let headline = app.staticTexts["paywall.headline"]
    XCTAssertTrue(headline.waitForExistence(timeout: 15))
    XCTAssertEqual(headline.label, "Get your space back without uploading your photos", "no number to lead with yet")
    XCTAssertFalse(app.staticTexts["paywall.subline"].exists)
    XCTAssertTrue(app.staticTexts["paywall.subhead"].exists, "the outcome headline's how and anchor")
    return app
  }

  @MainActor
  private func price(in app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any)["paywall.price"].firstMatch
  }

  @MainActor
  private func checkOneTimePurchase(in app: XCUIApplication) {
    XCTAssertEqual(price(in: app).label, "Lifetime, $14.99, pay once, no subscription")
    XCTAssertTrue(app.buttons["Unlock for $14.99"].exists)
    XCTAssertTrue(app.staticTexts[
      "One-time purchase of $14.99. No subscription, nothing renews. Restore it anytime with the same Apple Account."
    ].exists)
    XCTAssertTrue(app.buttons["Restore Purchases"].exists)
    XCTAssertTrue(app.links["Terms"].exists || app.buttons["Terms"].exists)
    XCTAssertTrue(app.links["Privacy"].exists || app.buttons["Privacy"].exists)
  }
}
