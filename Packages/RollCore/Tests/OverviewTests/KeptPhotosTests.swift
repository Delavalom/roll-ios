import Foundation
import Overview
import Ranking
import Store
import Testing

/// A photo kept in a category's own pile leaves that category on Home (its deck already left it out), and only that
/// one (docs/data-rules/on-phone-totals.md).
struct KeptPhotosTests {
  static let hash: UInt64 = 0x5A5A_F0F0_3C3C_A5A5

  static func keep(_ id: String, in preset: Preset, _ repo: Repositories, verdict: Verdict = .keep) async throws {
    let pile = preset.swipefile(created: 0)
    if try await repo.swipefile(id: pile.id) == nil { try await repo.save(pile) }
    try await repo.record(DecisionRecord(swipefileId: pile.id, assetId: id, verdict: verdict, decidedAt: 1))
  }

  @Test func aKeptScreenshotIsNotInHomesScreenshotTotal() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<3).map { Make.asset("s\($0)", subtypes: Preset.screenshotSubtype, bytes: 1_000) })
    try await Self.keep("s0", in: .screenshots, repo)
    try await Self.keep("s1", in: .screenshots, repo, verdict: .action)
    let s = try await CleanupScanner(repositories: repo).scan()
    #expect(s[.screenshots].count == 2 && s[.screenshots].bytes == 2_000, "one queued to go still counts")
    #expect(s.freeableBytes == 2_000 && s.freeableOnDevice == 2_000, "the headline moves too")
    #expect(Set(s.localityCandidates) == ["s1", "s2"])
    #expect(s.library.count == 3, "it's still in the library")

    let deck = try await SignalDeck(repositories: repo)
      .candidates(for: Preset.screenshots.swipefile(created: 0), limit: 10, excluding: [])
    #expect(deck.map(\.id) == ["s2"])
    print("on-phone-totals: \(3 - s[.screenshots].count) of 1 kept screenshot left Home's card")
  }

  @Test func undoingTheKeepBringsItBack() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Make.asset("s", subtypes: Preset.screenshotSubtype)])
    try await Self.keep("s", in: .screenshots, repo)
    #expect(try await CleanupScanner(repositories: repo).scan()[.screenshots].count == 0)
    try await repo.undo(swipefileId: Preset.screenshots.swipefile(created: 0).id, assetId: "s")
    #expect(try await CleanupScanner(repositories: repo).scan()[.screenshots].count == 1)
  }

  @Test func aKeepInAnotherPileHidesNothing() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Make.asset("s", subtypes: Preset.screenshotSubtype, bytes: 1_000, blur: 5)])
    try await Self.keep("s", in: .receipts, repo)
    var s = try await CleanupScanner(repositories: repo).scan()
    #expect(s[.screenshots].count == 1 && s[.blurry].count == 1)
    try await Self.keep("s", in: .blurry, repo)
    s = try await CleanupScanner(repositories: repo).scan()
    #expect(s[.screenshots].count == 1 && s[.blurry].count == 0, "only the pile it was kept in")
    #expect(s.freeableOnDevice == 1_000)
  }

  /// Clean up ticks old screenshots by itself: never one the user chose to keep going month by month or on On this day.
  @Test(arguments: [SystemSwipefile.monthsId, SystemSwipefile.onThisDayId])
  func cleanUpNeverMarksAPhotoKeptByDate(pile: String) async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    let day = 86_400.0, old = Date(timeIntervalSince1970: 800 * day)
    try await repo.upsertAssets(["kept", "queued", "other"].map {
      Make.asset($0, created: day, subtypes: Preset.screenshotSubtype, bytes: 1_000, blur: 5)
    })
    try await repo.save(SwipefileRecord(id: pile, name: "", kind: .custom, prompts: [], action: .delete, created: 0))
    try await repo.record(DecisionRecord(swipefileId: pile, assetId: "kept", verdict: .keep, decidedAt: 1))
    try await repo.record(DecisionRecord(swipefileId: pile, assetId: "queued", verdict: .action, decidedAt: 1))
    let all = try await repo.liveAssetsSlim(), kept = try await KeptPhotos.loadForMarking(repo)
    #expect(CleanUpKind.oldScreenshots(all, kept: kept, now: old).map(\.id) == ["other", "queued"])
    #expect(CleanUpKind.veryBlurry(all, kept: kept).map(\.id) == ["other", "queued"])
    #expect(try await CleanupScanner(repositories: repo).scan()[.screenshots].count == 3, "Home still counts it")
  }

  @Test func duplicatesIgnoreKeeps() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets(["a", "b"].map {
      Make.asset($0, subtypes: Preset.screenshotSubtype, bytes: 1_000, phash: Self.hash, print: [1, 0, 0])
    })
    for id in ["a", "b"] { try await Self.keep(id, in: .screenshots, repo) }
    let s = try await CleanupScanner(repositories: repo).scan()
    #expect(s[.screenshots].count == 0 && s[.duplicates].count == 1)
    #expect(s.freeableOnDevice == 1_000, "the extra copy can still go")
  }

  @Test func aKeptBigVideoAddsNoSavings() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Make.video("v", seconds: 120)])
    try await repo.recordVideoProbePassed(assetId: "v", facts: VideoProbeFacts())
    #expect(try await CleanupScanner(repositories: repo).scan().bigVideoSavingsOnDevice > 0)
    try await Self.keep("v", in: .bigVideos, repo)
    let s = try await CleanupScanner(repositories: repo).scan()
    #expect(s[.bigVideos].count == 0 && s.bigVideoSavingsOnDevice == 0 && s.freeableBytes == 0)
  }
}
