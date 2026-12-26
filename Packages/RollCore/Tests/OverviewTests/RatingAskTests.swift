import Foundation
import Overview
import Testing

/// When Roll may ask for an App Store rating: only after a cleanup that worked, and rarely.
struct RatingAskTests {
  static let now = Date(timeIntervalSince1970: 1_800_000_000)
  static let good = RatingAsk.Cleanup(freed: 10, hadProblems: false, blockedByQuota: 0)

  static func asks(_ cleanup: RatingAsk.Cleanup, _ history: RatingAsk.History = .init(), version: String = "1.4") -> Bool {
    RatingAsk.shouldAsk(after: cleanup, history: history, version: version, now: now)
  }

  static func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

  @Test func asksAfterACleanupThatWorked() {
    #expect(Self.asks(Self.good))
  }

  @Test func aTinyCleanupIsTooEarly() {
    #expect(!Self.asks(.init(freed: 9, hadProblems: false, blockedByQuota: 0)))
    // Albums only: nothing was deleted or squished.
    #expect(!Self.asks(.init(freed: 0, hadProblems: false, blockedByQuota: 0)))
  }

  @Test func neverAfterAProblem() {
    #expect(!Self.asks(.init(freed: 500, hadProblems: true, blockedByQuota: 0)))
  }

  /// The sheet just said the rest needs Roll Pro: not the moment.
  @Test func neverWhenThePaywallNoticeWasUp() {
    #expect(!Self.asks(.init(freed: 50, hadProblems: false, blockedByQuota: 1)))
  }

  @Test func oncePerVersion() {
    #expect(!Self.asks(Self.good, .init(version: "1.4", asked: Self.daysAgo(400))))
  }

  @Test func aNewVersionStillWaitsOutTheGap() {
    #expect(!Self.asks(Self.good, .init(version: "1.3", asked: Self.daysAgo(119))))
    #expect(Self.asks(Self.good, .init(version: "1.3", asked: Self.daysAgo(120))))
  }

  /// The clock was moved back since the last ask: that ask still counts.
  @Test func aDateInTheFutureHoldsTheAsk() {
    #expect(!Self.asks(Self.good, .init(version: "1.3", asked: Self.daysAgo(-30))))
  }
}
