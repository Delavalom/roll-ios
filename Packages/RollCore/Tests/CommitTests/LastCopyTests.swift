import Entitlements
import Foundation
import Store
import Testing
@testable import Commit

/// Piles applied one after another, as the app does, over a set whose shots are swiped away in more than one of them: one
/// shot always stays, and it's never left queued with nothing protecting it (docs/data-rules/last-copy.md).
struct LastCopyTests {
  let database: AppDatabase
  let repo: Repositories

  init() throws {
    database = try AppDatabase.inMemory()
    repo = Repositories(database)
  }

  private func queue(_ ids: [String], in pile: String, _ verdict: Verdict = .action) async throws {
    if try await repo.swipefile(id: pile) == nil { try await repo.save(CF.swipefile(pile)) }
    for id in ids { try await repo.record(CF.decision(pile, id, verdict)) }
  }

  /// Applies one pile. As on Home, a set with fewer than two live shots is no group any more.
  private func apply(_ pile: String, set: [String], script: [Int: Scripted] = [:]) async throws {
    let live = Set(try await repo.assets(ids: set).filter { !$0.deleted }.map(\.id))
    let plan = try await CommitPlanner.load(swipefileIds: [pile], repositories: repo, isPro: true, quotaRemaining: .max,
                                            protecting: live.count > 1 ? [set] : []).plan
    let committer = PhotoKitCommitter(library: FakeLibrary(script: script), database: database, pro: FixedPro(value: true),
                                      squish: nil)
    _ = try await committer.apply(plan)
  }

  private func live(_ set: [String]) async throws -> Set<String> {
    Set(try await repo.assets(ids: set).filter { !$0.deleted }.map(\.id))
  }

  @Test(arguments: [["duplicates", "screenshots"], ["screenshots", "duplicates"]], [2, 3])
  func everyShotIsQueuedAcrossTwoPiles(order: [String], shots: Int) async throws {
    let set = Array(["a", "b", "c"].prefix(shots))
    try await repo.upsertAssets(set.map { CF.asset($0) })
    try await queue(["a"], in: "screenshots")
    try await queue(Array(set.dropFirst()), in: "duplicates")
    for pile in order + order { try await apply(pile, set: set) }
    #expect(try await live(set).count == 1, "neither pile blocks the other, and one shot stays")
    for pile in order { #expect(try await repo.queued(for: pile).isEmpty) }
  }

  @Test func theWholeSetIsInOnePileAndItIsAppliedTwice() async throws {
    let set = ["a", "b"]
    try await repo.upsertAssets(set.map { CF.asset($0) })
    try await queue(set, in: "p")
    try await apply("p", set: set)
    #expect(try await live(set) == ["a"])
    try await apply("p", set: set)
    #expect(try await live(set) == ["a"], "held back once, and not queued any more")
  }

  @Test func theShotThatStaysGoesToAnAlbumHereAndIsQueuedElsewhere() async throws {
    let set = ["a", "b", "c"]
    try await repo.upsertAssets(set.map { CF.asset($0) })
    try await queue(["a"], in: "screenshots", .album)
    try await queue(["b", "c"], in: "screenshots")
    try await queue(["a"], in: "blurry")
    try await apply("screenshots", set: set)
    try await apply("blurry", set: set)
    #expect(try await live(set) == ["a"])
    #expect(try await repo.decisions(for: "screenshots").first { $0.assetId == "a" }?.applied == true, "it's in the album")
  }

  @Test func aSetWithTwoShotsLeftKeepsItsQueue() async throws {
    let set = ["a", "b", "c"]
    try await repo.upsertAssets(set.map { CF.asset($0) })
    try await queue(["c"], in: "duplicates")
    try await queue(["a"], in: "screenshots")
    try await apply("duplicates", set: set)
    #expect(try await repo.queued(for: "screenshots").map(\.assetId) == ["a"], "still protected by its set")
    try await apply("screenshots", set: set)
    #expect(try await live(set) == ["b"])
  }

  @Test func tryingAFewFirstTakesTheLastShotOffToo() async throws {
    let set = ["a", "b"]
    try await repo.upsertAssets(set.map { CF.asset($0) })
    try await queue(["a"], in: "screenshots")
    try await PicksQueue.replace(with: ["b"], repositories: repo)
    let plan = try await CommitPlanner.load(swipefileIds: [PicksQueue.swipefileId], repositories: repo, isPro: true,
                                            quotaRemaining: .max, protecting: [set]).plan
    _ = try await PhotoKitCommitter(library: FakeLibrary(), database: database, pro: FixedPro(value: true), squish: nil)
      .apply(plan.trial(10))
    #expect(try await live(set) == ["a"])
    #expect(try await repo.queued(for: "screenshots").isEmpty)
  }

  @Test func decliningTheIOSPromptTakesNothingOff() async throws {
    let set = ["a", "b"]
    try await repo.upsertAssets(set.map { CF.asset($0) })
    try await queue(["b"], in: "duplicates")
    try await queue(["a"], in: "screenshots")
    try await apply("duplicates", set: set, script: [0: .userCancel])
    #expect(try await live(set).count == 2)
    #expect(try await repo.queued(for: "screenshots").map(\.assetId) == ["a"])
  }
}
