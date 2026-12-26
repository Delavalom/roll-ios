# Customer counts

**A test run never gets the production RevenueCat key, and gets the Test Store key only by asking. Full stop.**

Why: RevenueCat adds a customer for every new install with a key, so each test run looked like a new person using Roll.

Guard: `Packages/RollCore/Tests/EntitlementsTests/PurchaseKeyTests.swift` (the choice is `PurchaseKey.choose`).

| Run | Key | Adds a customer |
|---|---|---|
| Any simulator, any Xcode preview | none (free tier only) | no |
| `-UITest…` or `-QA…` launch, iPhone too | none | no |
| `-RCTestStore` launch (DEBUG only) | Test Store | yes, one per fresh install |
| Plain DEBUG run on an iPhone | production | yes, one per fresh install (none when it updates the Roll already there) |
| TestFlight | production | yes, the same way |
| App Store | production | yes |

- **The Test Store isn't separate.** It's an app inside Roll's RevenueCat project, so its customers are in the same
  total. A Test Store key from a second RevenueCat project, in `RC_TEST_STORE_KEY`, would keep them out.
- **Reading the count:** in RevenueCat's New Customers chart, filter First app to the App Store app. That leaves out
  the Test Store, but not Apple's reviewers or TestFlight, which use the production key like everyone else.
- **To see a price on a simulator:** `-UITestOpen paywall -UITestLocalPlan` shows a local $14.99 with nothing to buy.
  `-RCTestStore` can buy. `Roll.storekit` no longer reaches a simulator run, because RevenueCat isn't set up there.
