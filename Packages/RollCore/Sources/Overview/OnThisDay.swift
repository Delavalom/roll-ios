import Foundation
import OnThisDay
import Ranking
import Store

extension SystemSwipefile {
  /// Decisions queued from "On this day".
  public static let onThisDayId = "__onthisday__"
}

/// "On this day" (founder, 2026-12-26): the photos and videos taken on today's date in earlier years, to look back at
/// and thin out. Signals and dates only, so it needs no model. Decisions queue under a hidden system swipefile, so
/// Review & apply, the quota and undo are the ones every pile uses.
public struct OnThisDay: Sendable {
  /// A photo kept (or put in an album) comes back the next year: decisions older than this don't count.
  public static let decisionsLast: Double = 180 * 86_400

  /// One day's photos.
  public struct Day: Sendable, Equatable {
    public var day: DayKey
    /// Newest first, decided or not.
    public var rows: [ThisDayRow] = []
    /// Not swiped yet this time round, newest first.
    public var left: [ThisDayRow] = []
    /// Everything was gone through today (even if it's all deleted since).
    public var isDone = false

    public init(day: DayKey) { self.day = day }

    /// "8 photos and 1 video", decided or not.
    public var countText: String {
      let photos = rows.filter { $0.mediaType == Preset.imageMediaType }.count
      return ThisDay.countText(photos: photos, videos: rows.count - photos)
    }

    public var years: [Int] { rows.map { OnThisDay.year(of: $0) } }
  }

  private let repositories: Repositories
  private let timeZone: TimeZone

  public init(repositories: Repositories, timeZone: TimeZone = .current) {
    self.repositories = repositories
    self.timeZone = timeZone
  }

  public static func swipefile(created: Double) -> SwipefileRecord {
    SwipefileRecord(id: SystemSwipefile.onThisDayId, name: "On this day", kind: .custom, prompts: [], action: .delete,
                    created: created)
  }

  /// The stored system swipefile, created on first use.
  @discardableResult
  public func ensureSwipefile(now: Date = .now) async throws -> SwipefileRecord {
    if let stored = try await repositories.swipefile(id: SystemSwipefile.onThisDayId) { return stored }
    let record = Self.swipefile(created: now.timeIntervalSince1970)
    try await repositories.save(record)
    return record
  }

  /// The day's photos. Screenshots have their own pile, and anything iOS flagged as sensitive stays out: this card
  /// opens without the Private pile's lock.
  public func load(_ day: DayKey, now: Date = .now) async throws -> Day {
    var out = Day(day: day)
    if let oldest = try await repositories.oldestCreated() {
      let intervals = ThisDay.intervals(for: day, oldest: Date(timeIntervalSince1970: oldest), timeZone: timeZone)
        .map { $0.lowerBound.timeIntervalSince1970..<$0.upperBound.timeIntervalSince1970 }
      out.rows = try await repositories.thisDayRows(in: intervals, excluding: Preset.screenshotSubtype,
                                                    swipefileId: SystemSwipefile.onThisDayId)
        .filter { $0.sensitive != true }
    }
    out.left = out.rows.filter { !Self.isDecided($0, now: now) }
    if out.left.isEmpty {
      out.isDone = try await repositories.hasDecision(swipefileId: SystemSwipefile.onThisDayId,
                                                      since: day.start(timeZone: timeZone).timeIntervalSince1970)
    }
    return out
  }

  /// Queued changes always count; a keep or an applied album add counts for `decisionsLast`.
  static func isDecided(_ row: ThisDayRow, now: Date) -> Bool {
    guard let verdict = row.verdict, let decidedAt = row.decidedAt else { return false }
    if verdict != .keep, !row.applied { return true }
    return now.timeIntervalSince1970 - decidedAt < decisionsLast
  }

  public static func year(of row: ThisDayRow) -> Int { DayKey(Date(timeIntervalSince1970: row.created)).year }

  /// The picture for the widget, which shows it to anyone who sees the Home Screen: **a favourite photo or nothing**.
  /// iOS only says whether a photo is sensitive when the person turned that warning on, so for most people an
  /// unflagged photo proves nothing. A heart is the one sign they like it.
  public static func pick(_ rows: [ThisDayRow]) -> ThisDayRow? {
    rows.filter { $0.isFavorite && $0.sensitive != true && $0.mediaType == Preset.imageMediaType }
      .max { ($0.aesthetic ?? -1, $1.id) < ($1.aesthetic ?? -1, $0.id) }
  }
}

/// The swipe deck of one day: newest first, nothing learned from it.
public struct OnThisDayDeck: SwipeDeck {
  private let source: OnThisDay
  private let day: DayKey
  private let signals: SignalDeck
  private let now: @Sendable () -> Date

  public init(repositories: Repositories, day: DayKey, timeZone: TimeZone = .current,
              now: @escaping @Sendable () -> Date = { .now }) {
    source = OnThisDay(repositories: repositories, timeZone: timeZone)
    signals = SignalDeck(repositories: repositories, now: { now().timeIntervalSince1970 })
    self.day = day
    self.now = now
  }

  public func candidates(for swipefile: SwipefileRecord, limit: Int, excluding: Set<String>) async throws
    -> [SwipefileEngine.Candidate] {
    try await source.load(day, now: now()).left.lazy
      .filter { !excluding.contains($0.id) }
      .prefix(max(0, limit))
      .map { SwipefileEngine.Candidate(id: $0.id, score: 0, estBytes: $0.estBytes, mediaType: $0.mediaType) }
  }

  @discardableResult
  public func record(swipefileId: String, assetId: String, verdict: Verdict) async throws -> Bool {
    try await source.ensureSwipefile(now: now())
    return try await signals.record(swipefileId: swipefileId, assetId: assetId, verdict: verdict)
  }

  public func undo(swipefileId: String, assetId: String) async throws {
    try await signals.undo(swipefileId: swipefileId, assetId: assetId)
  }

  /// A day is short and ends by itself: no "looks done".
  public func isLikelyExhausted(swipefileId: String) async throws -> Bool { false }
}
