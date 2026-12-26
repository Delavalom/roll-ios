import Commit
import Foundation
import Overview

/// Applies `RatingAsk` to a commit report and remembers the last ask in the app's defaults.
@MainActor
struct RatingAsker {
  private static let versionKey = "ratingAskedVersion"
  private static let dateKey = "ratingAskedAt"

  let defaults: UserDefaults

  /// Whether to ask now. A yes is recorded: iOS doesn't say whether it showed its prompt, so asking is what counts.
  func shouldAsk(after report: CommitReport, blockedByQuota: Int, now: Date = .now) -> Bool {
    #if DEBUG
    // A development build always shows the prompt, over whatever a UI test or a QA run is tapping.
    if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-UITest") || $0.hasPrefix("-QA") }) { return false }
    #endif
    guard let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else { return false }
    let history = RatingAsk.History(version: defaults.string(forKey: Self.versionKey),
                                    asked: defaults.object(forKey: Self.dateKey) as? Date)
    guard RatingAsk.shouldAsk(after: Self.cleanup(report, blockedByQuota: blockedByQuota), history: history,
                              version: version, now: now) else { return false }
    defaults.set(version, forKey: Self.versionKey)
    defaults.set(now, forKey: Self.dateKey)
    return true
  }

  static func cleanup(_ report: CommitReport, blockedByQuota: Int) -> RatingAsk.Cleanup {
    let clean = report.squishFailures.isEmpty && report.squishSkipped.isEmpty && report.squishUnregistered.isEmpty
      && report.leftoverCopyIDs.isEmpty && report.pendingSquishCopies.isEmpty && report.squishUnavailable.isEmpty
    return RatingAsk.Cleanup(freed: report.deleted.count + report.squished.count, hadProblems: !clean,
                             blockedByQuota: blockedByQuota + report.squishBlockedByQuota.count)
  }
}
