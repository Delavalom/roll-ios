import Foundation
import OnThisDay
@testable import Overview
import Ranking
@testable import Store
import Testing

struct OnThisDayTests {
  static let today = DayKey(year: 2026, month: 12, day: 26)
  static let zone = TimeZone.current
  static let now = at(2026, 12, 26, 18)

  static func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
    DayKey(year: y, month: m, day: d).start().addingTimeInterval(Double(h) * 3600)
  }

  static func photo(_ id: String, _ date: Date, subtypes: Int = 0, favorite: Bool = false, sensitive: Bool? = nil,
                    media: Int = Preset.imageMediaType, aesthetic: Double? = 0.5) -> AssetRecord {
    var asset = Make.asset(id, created: date.timeIntervalSince1970, media: media, subtypes: subtypes, aesthetic: aesthetic,
                           favorite: favorite)
    asset.sensitive = sensitive
    return asset
  }

  static func library(_ assets: [AssetRecord]) async throws -> Repositories {
    let repositories = Repositories(try AppDatabase.inMemory())
    try await repositories.replaceAssetsForTesting(assets)
    return repositories
  }

  static func ids(_ rows: [ThisDayRow]) -> [String] { rows.map(\.id) }

  @Test func earlierYearsNewestFirstWithoutScreenshotsOrSensitive() async throws {
    let repositories = try await Self.library([
      Self.photo("y2019", Self.at(2019, 12, 26)), Self.photo("y2023", Self.at(2023, 12, 26)),
      Self.photo("today", Self.at(2026, 12, 26)), Self.photo("dayBefore", Self.at(2023, 12, 25, 23)),
      Self.photo("shot", Self.at(2023, 12, 26), subtypes: Preset.screenshotSubtype),
      Self.photo("flagged", Self.at(2023, 12, 26), sensitive: true),
    ])
    let day = try await OnThisDay(repositories: repositories).load(Self.today, now: Self.now)
    #expect(Self.ids(day.rows) == ["y2023", "y2019"])
    #expect(day.years == [2023, 2019])
    #expect(!day.isDone)
  }

  @Test func swipingThroughItFinishesTheDayAndUndoReopensIt() async throws {
    let repositories = try await Self.library([Self.photo("a", Self.at(2019, 12, 26)), Self.photo("b", Self.at(2020, 12, 26))])
    let source = OnThisDay(repositories: repositories)
    let deck = OnThisDayDeck(repositories: repositories, day: Self.today, now: { Self.now })
    let pile = OnThisDay.swipefile(created: 0)
    #expect(try await deck.candidates(for: pile, limit: 20, excluding: []).map(\.id) == ["b", "a"])
    #expect(try await deck.candidates(for: pile, limit: 20, excluding: ["b"]).map(\.id) == ["a"])
    try await deck.record(swipefileId: pile.id, assetId: "b", verdict: .action)
    #expect(try await !source.load(Self.today, now: Self.now).isDone)
    try await deck.record(swipefileId: pile.id, assetId: "a", verdict: .keep)
    #expect(try await source.load(Self.today, now: Self.now).isDone)
    #expect(try await repositories.queued(for: pile.id).map(\.assetId) == ["b"])
    try await deck.undo(swipefileId: pile.id, assetId: "a")
    let reopened = try await source.load(Self.today, now: Self.now)
    #expect(!reopened.isDone && Self.ids(reopened.left) == ["a"])
  }

  /// Deleting everything empties the day; it was still gone through.
  @Test func stillDoneOnceEverythingIsDeleted() async throws {
    let repositories = try await Self.library([Self.photo("a", Self.at(2019, 12, 26))])
    let deck = OnThisDayDeck(repositories: repositories, day: Self.today, now: { Self.now })
    let id = SystemSwipefile.onThisDayId
    try await deck.record(swipefileId: id, assetId: "a", verdict: .action)
    try await repositories.recordApplied([DecisionKey(swipefileId: id, assetId: "a")], deletedAssetIds: ["a"])
    let day = try await OnThisDay(repositories: repositories).load(Self.today, now: Self.now)
    #expect(day.rows.isEmpty && day.isDone)
  }

  @Test func aDayWithNothingInItIsntDone() async throws {
    let repositories = try await Self.library([Self.photo("a", Self.at(2019, 5, 1))])
    let day = try await OnThisDay(repositories: repositories).load(Self.today, now: Self.now)
    #expect(day.rows.isEmpty && !day.isDone)
  }

  @Test func keptPhotosComeBackNextYearButQueuedOnesStayQueued() async throws {
    let repositories = try await Self.library([Self.photo("kept", Self.at(2019, 12, 26)), Self.photo("queued", Self.at(2020, 12, 26))])
    let deck = OnThisDayDeck(repositories: repositories, day: Self.today, now: { Self.now })
    let id = SystemSwipefile.onThisDayId
    try await deck.record(swipefileId: id, assetId: "kept", verdict: .keep)
    try await deck.record(swipefileId: id, assetId: "queued", verdict: .action)
    let next = try await OnThisDay(repositories: repositories)
      .load(DayKey(year: 2027, month: 12, day: 26), now: Self.at(2027, 12, 26))
    #expect(Self.ids(next.left) == ["kept"])
    #expect(!next.isDone)
  }

  /// Swiped to delete last year and never applied: there's no card to swipe, so the day can't cost a streak.
  @Test func aDayWithOnlyQueuedPhotosHasNothingToMiss() async throws {
    let repositories = try await Self.library([Self.photo("queued", Self.at(2019, 12, 26))])
    let deck = OnThisDayDeck(repositories: repositories, day: DayKey(year: 2025, month: 12, day: 26),
                             now: { Self.at(2025, 12, 26) })
    try await deck.record(swipefileId: SystemSwipefile.onThisDayId, assetId: "queued", verdict: .action)
    let day = try await OnThisDay(repositories: repositories).load(Self.today, now: Self.now)
    #expect(day.rows.count == 1 && !day.canBeMissed && !day.isDone)
  }

  /// A card from yesterday's deck swiped just after midnight says nothing about today.
  @Test func aSwipeOnAnotherDaysPhotoDoesntFinishThisOne() async throws {
    let repositories = try await Self.library([Self.photo("yesterday", Self.at(2019, 12, 25))])
    let deck = OnThisDayDeck(repositories: repositories, day: DayKey(year: 2026, month: 12, day: 25), now: { Self.now })
    try await deck.record(swipefileId: SystemSwipefile.onThisDayId, assetId: "yesterday", verdict: .keep)
    #expect(try await !OnThisDay(repositories: repositories).load(Self.today, now: Self.now).isDone)
  }

  /// The deleted photo was the oldest one: the day it was taken on still counts.
  @Test func stillDoneWhenTheOldestPhotoWasTheOneDeleted() async throws {
    let repositories = try await Self.library([Self.photo("a", Self.at(2015, 12, 26)), Self.photo("newer", Self.at(2024, 3, 1))])
    let deck = OnThisDayDeck(repositories: repositories, day: Self.today, now: { Self.now })
    let id = SystemSwipefile.onThisDayId
    try await deck.record(swipefileId: id, assetId: "a", verdict: .action)
    try await repositories.recordApplied([DecisionKey(swipefileId: id, assetId: "a")], deletedAssetIds: ["a"])
    #expect(try await OnThisDay(repositories: repositories).load(Self.today, now: Self.now).isDone)
  }

  @Test func cardsThatCouldOnlyBeSkippedCountAsSeen() async throws {
    let repositories = try await Self.library([Self.photo("a", Self.at(2019, 12, 26)), Self.photo("cloud", Self.at(2020, 12, 26))])
    let deck = OnThisDayDeck(repositories: repositories, day: Self.today, now: { Self.now })
    let source = OnThisDay(repositories: repositories)
    #expect(try await !source.load(Self.today, now: Self.now).isSeen(skipped: ["cloud"]))
    try await deck.record(swipefileId: SystemSwipefile.onThisDayId, assetId: "a", verdict: .keep)
    let day = try await source.load(Self.today, now: Self.now)
    #expect(!day.isDone && !day.isSeen(skipped: []) && day.isSeen(skipped: ["cloud"]))
  }

  @Test func theDeckReportsSwipesAndSkips() async throws {
    let repositories = try await Self.library([Self.photo("a", Self.at(2019, 12, 26))])
    let (seen, report) = AsyncStream.makeStream(of: OnThisDayDeck.Event.self)
    let deck = OnThisDayDeck(repositories: repositories, day: Self.today, now: { Self.now }, onEvent: { report.yield($0) })
    deck.skipped(assetId: "cloud")
    try await deck.record(swipefileId: SystemSwipefile.onThisDayId, assetId: "a", verdict: .keep)
    report.finish()
    var events: [OnThisDayDeck.Event] = []
    for await event in seen { events.append(event) }
    #expect(events == [.skipped("cloud"), .swiped])
  }

  @Test func theWidgetPictureIsAFavouritePhotoOrNothing() async throws {
    let day = Self.at(2019, 12, 26)
    let repositories = try await Self.library([
      Self.photo("best", day, aesthetic: 0.99), Self.photo("liked", day, favorite: true, aesthetic: 0.2),
      Self.photo("likedMore", day, favorite: true, aesthetic: 0.4),
      Self.photo("likedVideo", day, favorite: true, media: Preset.videoMediaType, aesthetic: 0.9),
    ])
    let rows = try await OnThisDay(repositories: repositories).load(Self.today, now: Self.now).rows
    #expect(OnThisDay.pick(rows)?.id == "likedMore")
    #expect(OnThisDay.pick(rows.filter { !$0.isFavorite }) == nil)
  }

  @Test func theSystemPileIsHidden() {
    #expect(SystemSwipefile.isHidden(OnThisDay.swipefile(created: 0)))
  }
}
