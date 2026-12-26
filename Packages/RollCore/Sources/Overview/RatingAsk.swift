import Foundation

/// When Roll may ask for an App Store rating (founder, 2026-12-26): on the done screen of a cleanup that worked, never
/// in onboarding. iOS shows its own prompt at most three times a year per app and may show nothing, so asks aren't
/// spent on weak moments: a handful of items, a run with a problem in it, or a sheet that just said the rest needs
/// Roll Pro.
public enum RatingAsk {
  /// Fewer deletes and squishes than this is too early to have an opinion.
  public static let minimumFreed = 10
  /// Between two asks, whatever the version: 120 days keeps Roll within iOS's three a year.
  public static let minimumGap: TimeInterval = 120 * 86_400

  /// A finished run, as the done screen shows it.
  public struct Cleanup: Sendable, Equatable {
    /// Items deleted or squished (album adds free nothing).
    public var freed: Int
    /// Something in the run failed, was refused or was left behind.
    public var hadProblems: Bool
    /// Items the sheet said need Roll Pro.
    public var blockedByQuota: Int

    public init(freed: Int, hadProblems: Bool, blockedByQuota: Int) {
      self.freed = freed
      self.hadProblems = hadProblems
      self.blockedByQuota = blockedByQuota
    }
  }

  /// The last ask, if any.
  public struct History: Sendable, Equatable {
    public var version: String?
    public var asked: Date?

    public init(version: String? = nil, asked: Date? = nil) {
      self.version = version
      self.asked = asked
    }
  }

  public static func shouldAsk(after cleanup: Cleanup, history: History, version: String, now: Date) -> Bool {
    guard cleanup.freed >= minimumFreed, !cleanup.hadProblems, cleanup.blockedByQuota == 0 else { return false }
    guard history.version != version else { return false }
    guard let asked = history.asked else { return true }
    return now.timeIntervalSince(asked) >= minimumGap
  }
}
