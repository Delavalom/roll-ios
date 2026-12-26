import Foundation
import Ranking
import Testing
@testable import Overview
@testable import Store

/// A delete queued from Duplicates or Similar shots stays queued only while its photo is in a group of that kind. An
/// edited photo is a copy of nothing, and neither is the shot left alone by its edit.
struct UnqueueDuplicatesTests {
  typealias Edited = EditedPhotoGroupingTests
  let repo: Repositories
  let home: HomeScan

  init() throws {
    repo = Repositories(try AppDatabase.inMemory())
    home = HomeScan(repositories: repo)
  }

  /// `ids`, the same shot a second apart: one group of exact copies.
  private func seed(_ ids: [String], from start: Double = 1_000) async throws {
    try await repo.upsertAssets(ids.enumerated().map { i, id in
      Make.asset(id, created: start + Double(i), phash: Make.hashA, print: [1, 0, 0])
    })
  }

  private func queueOthers(keeping keeper: String) async throws -> DuplicateGroup {
    let group = try #require(try await home.scan().groups.first { $0.members.contains(keeper) })
    try await DuplicateReview.queue(group, keeper: keeper, repositories: repo, now: 1)
    return group
  }

  private func queued(_ kind: DuplicateGroup.Kind = .duplicates) async throws -> Set<String> {
    Set(try await repo.queued(for: DuplicateReview.swipefileId(for: kind)).map(\.assetId))
  }

  /// Every stored decision, whatever `queued(for:)` shows.
  private func stored(_ id: String = SystemSwipefile.duplicatesId) async throws -> Set<String> {
    Set(try await repo.decisions(for: id).map(\.assetId))
  }

  // MARK: - Edits

  @Test func theQueuedPhotoIsEdited() async throws {
    try await seed(["a", "b"])
    _ = try await queueOthers(keeping: "a")
    try await repo.resetForContentChange(ids: ["b"])
    #expect(try await queued().isEmpty, "off the queue with the reset, before any regroup")
    let summary = try await home.scan()
    #expect(summary.groups.isEmpty)
    #expect(try await stored().isEmpty)
  }

  @Test func anEditAnalysedBeforeTheNextRegroupStaysOffTheQueue() async throws {
    try await seed(["a", "b"])
    _ = try await queueOthers(keeping: "a")
    try await repo.resetForContentChange(ids: ["b"])
    let edit = Make.asset("x", phash: Make.hashB, print: [0, 0, 1])
    try await repo.commitSignals([Edited.signals("b", like: edit)])
    #expect(try await queued().isEmpty, "no scan ran in between")
  }

  @Test func aPhotoAnalysedAgainWithoutAnEditStaysQueued() async throws {
    try await seed(["a", "b"])
    _ = try await queueOthers(keeping: "a")
    let same = Make.asset("x", phash: Make.hashA, print: [1, 0, 0])
    try await repo.commitSignals([Edited.signals("b", like: same)])
    #expect(try await queued() == ["b"])
    _ = try await home.scan()
    #expect(try await queued() == ["b"])
  }

  @Test func theKeptPhotoIsEditedSoTheQueuedOneIsTheOnlyCopy() async throws {
    try await seed(["a", "b"])
    _ = try await queueOthers(keeping: "a")
    try await repo.resetForContentChange(ids: ["a"])
    _ = try await home.scan()
    #expect(try await stored().isEmpty)
  }

  @Test(arguments: ["a", "b"]) func threeInASetAndOneIsEdited(_ edited: String) async throws {
    try await seed(["a", "b", "c"])
    _ = try await queueOthers(keeping: "a")
    try await repo.resetForContentChange(ids: [edited])
    let group = try #require(try await home.scan().groups.first)
    #expect(group.members.count == 2 && !group.members.contains(edited))
    let queue = try await queued()
    #expect(queue.count == 1 && queue.isSubset(of: group.members), "one of the two left stays")
    #expect(DuplicateReview.isQueued(group, queued: queue))
    #expect(!queue.contains(DuplicateReview.keeper(of: group, queued: queue)))
  }

  @Test func aGroupThatChangesKindIsQueuedNoMore() async throws {
    try await seed(["a", "b"])
    _ = try await queueOthers(keeping: "a")
    let near = Make.asset("x", phash: Make.hashB, print: [1, 0.1, 0])
    try await repo.commitSignals([Edited.signals("b", like: near)])
    #expect(try await home.scan().groups.map(\.kind) == [.similarShots])
    #expect(try await stored().isEmpty)
    _ = try await queueOthers(keeping: "a")
    _ = try await home.scan()
    #expect(try await queued(.similarShots) == ["b"], "queued as the kind it is now")
  }

  // MARK: - What must stay

  @Test(arguments: [false, true]) func aNormalApplyDropsNothingEarlyAndLeavesNothing(photosSaysSoFirst: Bool) async throws {
    try await seed(["a", "b", "c"])
    let group = try await queueOthers(keeping: "b")
    _ = try await home.scan()
    #expect(try await queued() == ["a", "c"])
    if photosSaysSoFirst {  // the change observer can get there before the commit settles its decisions
      try await repo.markDeleted(["a", "c"])
      _ = try await home.scan()
      #expect(try await stored() == ["a", "c"])
    }
    let id = SystemSwipefile.duplicatesId
    try await repo.recordApplied(["a", "c"].map { DecisionKey(swipefileId: id, assetId: $0) }, deletedAssetIds: ["a", "c"])
    #expect(try await home.scan().groups.isEmpty)
    #expect(try await queued().isEmpty)
    let history = try await repo.decisions(for: id)
    #expect(Set(history.map(\.assetId)) == Set(group.members).subtracting(["b"]) && history.allSatisfy(\.applied))
  }

  @Test func otherQueuesAndAppliedDecisionsAreNeverTouched() async throws {
    try await seed(["a", "b"])
    try await repo.upsertAssets([Make.asset("lone", created: 9_000, phash: Make.hashB, print: [0, 0, 1])])
    _ = try await queueOthers(keeping: "a")
    let pile = Preset.screenshots.swipefile(created: 1)
    try await repo.save(pile)
    try await repo.save(SwipefileRecord(id: "__squish__", name: "Squish", kind: .custom, prompts: [], action: .squish,
                                        created: 1))
    for id in [pile.id, "__squish__"] {
      for asset in ["b", "lone"] {
        try await repo.record(DecisionRecord(swipefileId: id, assetId: asset, verdict: .action, decidedAt: 1))
      }
    }
    try await repo.record(DecisionRecord(swipefileId: SystemSwipefile.duplicatesId, assetId: "lone", verdict: .action,
                                         decidedAt: 1, applied: true))
    try await repo.resetForContentChange(ids: ["b"])
    _ = try await home.scan()
    try await repo.commitSignals([Edited.signals("b", like: Make.asset("x", phash: Make.hashB, print: [0, 0, 1]))])
    _ = try await home.scan()
    #expect(try await stored() == ["lone"])
    #expect(Set(try await repo.queued(for: pile.id).map(\.assetId)) == ["b", "lone"])
    #expect(Set(try await repo.queued(for: "__squish__").map(\.assetId)) == ["b", "lone"])
  }

  // MARK: - Only from groups that match the Store

  @Test func groupsKeptWhileIndexingTakeNothingOff() async throws {
    try await seed(["a", "b"])
    _ = try await home.scan(indexing: true)
    try await seed(["c", "d"], from: 90_000)
    try await repo.save(DuplicateReview.swipefile(created: 1))
    try await repo.record(DecisionRecord(swipefileId: SystemSwipefile.duplicatesId, assetId: "d", verdict: .action,
                                         decidedAt: 1))
    _ = try await home.scan(indexing: true)
    #expect(await home.groupings == 1)
    #expect(try await stored() == ["d"], "the kept groups don't know d yet")
    _ = try await home.scan()
    #expect(try await stored() == ["d"], "and it is in one")
  }

  @Test func aFailedGroupingTakesNothingOff() async throws {
    struct Boom: Error {}
    try await seed(["a", "b"])
    _ = try await queueOthers(keeping: "a")
    let repo = repo, failing = Edited.Shared(failing: false)
    let flaky = HomeScan(repositories: repo) {
      if failing.failing.withLock({ $0 }) { throw Boom() }
      return try await CleanupScanner(repositories: repo).grouped()
    }
    _ = try await flaky.scan()
    failing.failing.withLock { $0 = true }
    try await repo.resetForContentChange(ids: ["a"])
    #expect(try await flaky.scan().groups.isEmpty)
    #expect(try await stored() == ["b"])
    failing.failing.withLock { $0 = false }
    _ = try await flaky.scan()
    #expect(try await stored().isEmpty, "the next one that works does")
  }

  @Test func aChangeSinceTheGroupingStopsIt() async throws {
    try await seed(["a", "b"])
    _ = try await queueOthers(keeping: "a")
    let changes = try await repo.observeGroupingChanges(), before = changes.generation
    try await seed(["c"], from: 5_000)
    #expect(try await repo.unqueueDuplicates(notIn: [], madeAt: before, of: changes) == 0)
    #expect(try await stored() == ["b"])
    #expect(try await repo.unqueueDuplicates(notIn: [], madeAt: changes.generation, of: changes) == 1)
  }

  @Test func takingDeletesOffNeverRegroups() async throws {
    try await seed(["a", "b"])
    _ = try await queueOthers(keeping: "a")
    try await repo.resetForContentChange(ids: ["a"])
    let changes = try await repo.observeGroupingChanges(), before = changes.generation
    let first = try await home.scan()
    #expect(try await stored().isEmpty)
    #expect(try await home.scan() == first)
    #expect(await home.groupings == 2, "the first and the one the edit asked for")
    #expect(changes.generation == before)
  }
}
