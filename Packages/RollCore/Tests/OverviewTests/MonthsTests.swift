import Foundation
import OnThisDay
@testable import Overview
import Ranking
@testable import Store
import Testing

struct MonthsTests {
  static let dec = MonthKey(year: 2026, month: 12), nov = MonthKey(year: 2026, month: 11), jan = MonthKey(year: 2025, month: 1)
  static let pile = SystemSwipefile.monthsId

  static func photo(_ id: String, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, subtypes: Int = 0, sensitive: Bool? = nil,
                    bytes: Int64 = 100) -> AssetRecord {
    var asset = Make.asset(id, created: DayKey(year: y, month: m, day: d).start().addingTimeInterval(Double(h) * 3600)
      .timeIntervalSince1970, subtypes: subtypes, bytes: bytes)
    asset.sensitive = sensitive
    return asset
  }

  static func library(_ assets: [AssetRecord]) async throws -> Repositories {
    let repositories = Repositories(try AppDatabase.inMemory())
    try await repositories.replaceAssetsForTesting(assets)
    return repositories
  }

  static func ids(_ cards: [SwipefileEngine.Candidate]) -> [String] { cards.map(\.id) }

  @Test func monthsNewestFirstWithScreenshotsAndWithoutSensitive() async throws {
    let repositories = try await Self.library([
      Self.photo("d1", 2026, 12, 1, 0), Self.photo("d31", 2026, 12, 31, 23), Self.photo("n30", 2026, 11, 30, 23),
      Self.photo("shot", 2026, 11, 2, subtypes: Preset.screenshotSubtype), Self.photo("j", 2025, 1, 5),
      Self.photo("flagged", 2024, 3, 1, sensitive: true),
    ])
    #expect(try await Months(repositories: repositories).load() == [
      .init(key: Self.dec, count: 2, left: 2), .init(key: Self.nov, count: 2, left: 2), .init(key: Self.jan, count: 1, left: 1),
    ])
    let deck = MonthDeck(repositories: repositories, month: Self.nov)
    #expect(Self.ids(try await deck.candidates(for: Months.swipefile(created: 0), limit: 20, excluding: [])) == ["n30", "shot"])
    #expect(Self.ids(try await deck.candidates(for: Months.swipefile(created: 0), limit: 20, excluding: ["n30"])) == ["shot"])
  }

  @Test func aMonthIsDoneOnceEachPhotoWasDecidedAndUndoReopensIt() async throws {
    let repositories = try await Self.library([Self.photo("a", 2026, 12, 1), Self.photo("b", 2026, 12, 2), Self.photo("c", 2026, 11, 2)])
    let source = Months(repositories: repositories)
    let deck = MonthDeck(repositories: repositories, month: Self.dec)
    try await deck.record(swipefileId: Self.pile, assetId: "b", verdict: .action)
    var months = try await source.load()
    #expect(months[0].isStarted && !months[0].isDone && Months.progressText(months) == nil)
    try await deck.record(swipefileId: Self.pile, assetId: "a", verdict: .keep)
    months = try await source.load()
    #expect(months[0].isDone && !months[1].isDone)
    #expect(Months.progressText(months) == "1 of 2 months done")
    #expect(try await repositories.queued(for: Self.pile).map(\.assetId) == ["b"])
    try await deck.undo(swipefileId: Self.pile, assetId: "a")
    #expect(try await source.load()[0].left == 1)
  }

  /// What was kept stays decided, however long ago; a new photo in the month opens it again.
  @Test func aDoneMonthStaysDoneUntilSomethingNewIsInIt() async throws {
    let repositories = try await Self.library([Self.photo("a", 2025, 1, 1)])
    let deck = MonthDeck(repositories: repositories, month: Self.jan, now: { Date(timeIntervalSince1970: 0) })
    try await deck.record(swipefileId: Self.pile, assetId: "a", verdict: .keep)
    #expect(try await Months(repositories: repositories).load()[0].isDone)
    try await repositories.upsertAssets([Self.photo("new", 2025, 1, 2)])
    #expect(try await Months(repositories: repositories).load() == [.init(key: Self.jan, count: 2, left: 1, decided: 1)])
  }

  /// Already on its way out from another pile: no second swipe. Kept in another pile says nothing about this one.
  @Test func photosQueuedToDeleteElsewhereArentShownAgain() async throws {
    let repositories = try await Self.library([Self.photo("queued", 2026, 12, 1), Self.photo("kept", 2026, 12, 2), Self.photo("squish", 2026, 12, 3)])
    try await repositories.save(Preset.screenshots.swipefile(created: 0))
    try await repositories.save(SwipefileRecord(id: "sq", name: "", kind: .custom, prompts: [], action: .squish, created: 0))
    let shots = Preset.screenshots.swipefile(created: 0).id
    try await repositories.record(DecisionRecord(swipefileId: shots, assetId: "queued", verdict: .action, decidedAt: 1))
    try await repositories.record(DecisionRecord(swipefileId: shots, assetId: "kept", verdict: .keep, decidedAt: 1))
    try await repositories.record(DecisionRecord(swipefileId: "sq", assetId: "squish", verdict: .action, decidedAt: 1))
    let source = Months(repositories: repositories)
    #expect(try await source.left(in: Self.dec).map(\.id) == ["squish", "kept"])
    let months = try await source.load()
    #expect(months == [.init(key: Self.dec, count: 3, left: 2)] && !months[0].isStarted, "never opened, so not started")
  }

  @Test func aPhotoTakenBackFromRecentlyDeletedIsShownAgain() async throws {
    let repositories = try await Self.library([Self.photo("a", 2026, 12, 1)])
    let deck = MonthDeck(repositories: repositories, month: Self.dec)
    try await deck.record(swipefileId: Self.pile, assetId: "a", verdict: .action)
    try await repositories.recordApplied([DecisionKey(swipefileId: Self.pile, assetId: "a")], deletedAssetIds: ["a"])
    #expect(try await Months(repositories: repositories).load().isEmpty)
    try await repositories.upsertAssets([Self.photo("a", 2026, 12, 1)])
    #expect(try await Months(repositories: repositories).left(in: Self.dec).map(\.id) == ["a"])
  }

  @Test func offersAStartedMonthThenTheNextOlderOne() {
    func month(_ y: Int, _ m: Int, _ count: Int, _ left: Int, decided: Int = 0) -> Months.Month {
      .init(key: MonthKey(year: y, month: m), count: count, left: left, decided: decided)
    }
    let months = [month(2026, 12, 5, 5), month(2026, 11, 5, 0), month(2026, 10, 5, 2, decided: 3), month(2026, 9, 5, 5)]
    #expect(Months.current(months)?.key.month == 10)
    #expect(Months.current([month(2026, 12, 5, 5), month(2019, 3, 5, 4)])?.key.month == 12, "one queued in another pile")
    #expect(Months.next(after: Self.dec, in: months)?.key.month == 10)
    #expect(Months.next(after: MonthKey(year: 2026, month: 9), in: months)?.key.month == 12, "wraps to the newest")
    #expect(Months.current([month(2026, 11, 5, 0)]) == nil && Months.next(after: Self.dec, in: [month(2026, 12, 5, 5)]) == nil)
    #expect(Months.progressText([month(2026, 11, 5, 0), month(2026, 10, 2, 0)]) == "All 2 months done")
  }

  /// A photo taken at midnight on the 1st belongs to that month where the person is, clock changes included.
  @Test(arguments: ["America/Santo_Domingo", "Asia/Tokyo", "Asia/Beirut", "UTC"]) func monthsFollowTheTimeZone(zone: String) throws {
    let zone = try #require(TimeZone(identifier: zone))
    for month in 1...12 {
      let key = MonthKey(year: 2026, month: month), interval = key.interval(timeZone: zone)
      #expect(MonthKey(interval.lowerBound, timeZone: zone) == key)
      #expect(MonthKey(interval.upperBound.addingTimeInterval(-1), timeZone: zone) == key)
      #expect(MonthKey(interval.upperBound, timeZone: zone) > key)
    }
  }

  @Test func titles() {
    let us = Locale(identifier: "en_US")
    #expect(Self.jan.title(locale: us) == "January 2025" && Self.jan.name(locale: us) == "January")
    #expect(Self.jan.name(locale: Locale(identifier: "es_ES")) == "enero")
  }
}
