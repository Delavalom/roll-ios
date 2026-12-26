import Commit
import Foundation
import Store
import Testing

struct PicksQueueTests {
  let repo: Repositories

  init() throws { repo = Repositories(try AppDatabase.inMemory()) }

  @Test func theQueueIsExactlyThePicksInOrder() async throws {
    try await repo.upsertAssets(["a", "b", "c"].map { CF.asset($0) })
    try await PicksQueue.replace(with: ["c", "a", "c"], repositories: repo, now: 1_792_000_000)
    #expect(try await repo.queued(for: PicksQueue.swipefileId).map(\.assetId) == ["c", "a"])
    try await PicksQueue.replace(with: ["b"], repositories: repo)
    #expect(try await repo.queued(for: PicksQueue.swipefileId).map(\.assetId) == ["b"])
    try await PicksQueue.clear(repositories: repo)
    #expect(try await repo.queued(for: PicksQueue.swipefileId).isEmpty)
  }

  @Test func aThousandPicksKeepTheirOrderThroughThePlan() async throws {
    let ids = (0..<1_716).map { "p\($0)" }.shuffled()
    try await repo.upsertAssets(ids.map { CF.asset($0) })
    try await PicksQueue.replace(with: ids, repositories: repo, now: 1_792_000_000)
    let plan = try await CommitPlanner.load(swipefileIds: [PicksQueue.swipefileId], repositories: repo, isPro: true,
                                            quotaRemaining: .max, protecting: []).plan
    #expect(plan.deletes == ids)
  }

  /// A photo deleted once, recovered from Recently Deleted, can be picked again.
  @Test func aRecoveredPhotoCanBePickedAgain() async throws {
    try await repo.upsertAssets([CF.asset("a")])
    try await PicksQueue.replace(with: ["a"], repositories: repo)
    try await repo.recordApplied([CF.key(PicksQueue.swipefileId, "a")], deletedAssetIds: ["a"])
    try await repo.upsertAssets([CF.asset("a")])
    try await PicksQueue.replace(with: ["a"], repositories: repo)
    #expect(try await repo.queued(for: PicksQueue.swipefileId).map(\.assetId) == ["a"])
  }
}
