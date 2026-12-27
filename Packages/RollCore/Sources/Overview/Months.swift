import Foundation
import OnThisDay
import Ranking
import Store

extension SystemSwipefile {
  /// Decisions made going through the library month by month.
  public static let monthsId = "__months__"
}

/// A calendar month where the person is ("December 2026"). Gregorian, like `DayKey`.
public struct MonthKey: Hashable, Sendable, Comparable, Identifiable, CustomStringConvertible {
  public var year: Int
  public var month: Int

  public init(year: Int, month: Int) { self.year = year; self.month = month }

  public init(_ date: Date, timeZone: TimeZone = .current) {
    let day = DayKey(date, timeZone: timeZone)
    self.init(year: day.year, month: day.month)
  }

  public var id: MonthKey { self }

  /// The month's first moment and the next month's.
  public func interval(timeZone: TimeZone = .current) -> Range<Date> {
    let next = month == 12 ? DayKey(year: year + 1, month: 1, day: 1) : DayKey(year: year, month: month + 1, day: 1)
    return DayKey(year: year, month: month, day: 1).start(timeZone: timeZone)..<next.start(timeZone: timeZone)
  }

  /// "December 2026", in the person's language.
  public func title(locale: Locale = .current) -> String { formatted("yMMMM", locale: locale) }

  /// "December", for a list that already says the year.
  public func name(locale: Locale = .current) -> String { formatted("LLLL", locale: locale) }

  private func formatted(_ template: String, locale: Locale) -> String {
    let utc = TimeZone(identifier: "UTC") ?? .current
    let formatter = DateFormatter()
    formatter.calendar = DayKey.calendar(utc)
    formatter.timeZone = utc
    formatter.locale = locale
    formatter.setLocalizedDateFormatFromTemplate(template)
    return formatter.string(from: DayKey(year: year, month: month, day: 15).start(timeZone: utc))
  }

  public static func < (a: MonthKey, b: MonthKey) -> Bool { (a.year, a.month) < (b.year, b.month) }

  public var description: String { "\(year)-\(month < 10 ? "0" : "")\(month)" }
}

/// "Month by month" (founder, 2026-12-26): the whole library as small jobs that end. A month's photos and videos,
/// newest first, screenshots too; a month is done once each one was decided, and stays done. Dates only, so it needs no
/// model. Decisions queue under a hidden system swipefile, so Review & apply, the quota and undo are the ones every pile
/// uses, and what's queued survives closing Roll.
public struct Months: Sendable {
  public struct Month: Sendable, Hashable, Identifiable {
    public var key: MonthKey
    /// Photos and videos in the library now, decided or not.
    public var count: Int
    public var left: Int
    /// Decided going month by month. `left` also drops for photos queued to delete in another pile.
    public var decided: Int

    public init(key: MonthKey, count: Int, left: Int, decided: Int = 0) {
      self.key = key
      self.count = count
      self.left = left
      self.decided = decided
    }

    public var id: MonthKey { key }
    public var isDone: Bool { left == 0 }
    /// Begun here and not finished.
    public var isStarted: Bool { decided > 0 && left > 0 }
  }

  private let repositories: Repositories
  private let timeZone: TimeZone

  public init(repositories: Repositories, timeZone: TimeZone = .current) {
    self.repositories = repositories
    self.timeZone = timeZone
  }

  public static func swipefile(created: Double, name: String = "Month by month") -> SwipefileRecord {
    SwipefileRecord(id: SystemSwipefile.monthsId, name: name, kind: .custom, prompts: [], action: .delete, created: created)
  }

  /// The stored system swipefile, created on first use.
  @discardableResult
  public func ensureSwipefile(now: Date = .now) async throws -> SwipefileRecord {
    if let stored = try await repositories.swipefile(id: SystemSwipefile.monthsId) { return stored }
    let record = Self.swipefile(created: now.timeIntervalSince1970)
    try await repositories.save(record)
    return record
  }

  /// Every month that has something in it, newest first.
  public func load() async throws -> [Month] {
    var out: [Month] = []
    var from = Double.infinity
    for row in try await repositories.monthRows(swipefileId: SystemSwipefile.monthsId) {
      if row.created < from {
        let key = MonthKey(Date(timeIntervalSince1970: row.created), timeZone: timeZone)
        from = key.interval(timeZone: timeZone).lowerBound.timeIntervalSince1970
        out.append(Month(key: key, count: 0, left: 0))
      }
      out[out.count - 1].count += 1
      if row.left { out[out.count - 1].left += 1 }
      if row.decided { out[out.count - 1].decided += 1 }
    }
    return out
  }

  /// What's still to go through in `month`, newest first.
  public func left(in month: MonthKey) async throws -> [MonthAsset] {
    let interval = month.interval(timeZone: timeZone)
    return try await repositories.monthAssets(
      in: interval.lowerBound.timeIntervalSince1970..<interval.upperBound.timeIntervalSince1970,
      swipefileId: SystemSwipefile.monthsId)
  }

  /// The one to offer: a month already started, else the newest with something left.
  public static func current(_ months: [Month]) -> Month? { months.first(where: \.isStarted) ?? months.first { !$0.isDone } }

  /// The one to offer after `month`: the next older one with something left, else the newest.
  public static func next(after month: MonthKey, in months: [Month]) -> Month? {
    let open = months.filter { !$0.isDone && $0.key != month }
    return open.first { $0.key < month } ?? open.first
  }

  /// "3 of 84 months done"; nil before the first.
  public static func progressText(_ months: [Month]) -> String? {
    let done = months.count(where: \.isDone)
    guard done > 0 else { return nil }
    if done == months.count { return months.count == 1 ? "Done" : "All \(done.formatted()) months done" }
    return "\(done.formatted()) of \(months.count.formatted()) months done"
  }
}

/// The swipe deck of one month: newest first, nothing learned from it.
public struct MonthDeck: SwipeDeck {
  private let source: Months
  private let month: MonthKey
  private let signals: SignalDeck
  private let now: @Sendable () -> Date

  public init(repositories: Repositories, month: MonthKey, timeZone: TimeZone = .current,
              now: @escaping @Sendable () -> Date = { .now }) {
    source = Months(repositories: repositories, timeZone: timeZone)
    signals = SignalDeck(repositories: repositories, now: { now().timeIntervalSince1970 })
    self.month = month
    self.now = now
  }

  public func candidates(for swipefile: SwipefileRecord, limit: Int, excluding: Set<String>) async throws
    -> [SwipefileEngine.Candidate] {
    try await source.left(in: month).lazy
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

  /// A month ends by itself: no "looks done".
  public func isLikelyExhausted(swipefileId: String) async throws -> Bool { false }
}
