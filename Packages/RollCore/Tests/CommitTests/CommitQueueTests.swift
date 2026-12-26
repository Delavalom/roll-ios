import Commit
import Foundation
@testable import Store
import Testing

/// `CommitPlanner.load`: the plan as the app makes it, from the Store. The planner's own tests pass every record; these
/// make sure the loading does too (the kept shot isn't queued, and without its record it read as gone).
struct CommitQueueTests {
  let repo: Repositories

  init() throws { repo = Repositories(try AppDatabase.inMemory()) }

  private func seed(_ ids: [String], queued: [String], in pile: String = "p") async throws {
    try await repo.upsertAssets(ids.map { CF.asset($0) })
    try await repo.save(CF.swipefile(pile))
    for id in queued { try await repo.record(CF.decision(pile, id)) }
  }

  private func load(_ groups: [[String]], pile: String = "p", isPro: Bool = true, remaining: Int = .max) async throws
    -> CommitQueue {
    try await CommitPlanner.load(swipefileIds: [pile], repositories: repo, isPro: isPro, quotaRemaining: remaining,
                                 protecting: groups)
  }

  @Test(arguments: 2...5)
  func everyShotButTheKeptOneIsDeleted(shots: Int) async throws {
    let ids = (0..<shots).map { "s\($0)" }
    try await seed(ids, queued: Array(ids.dropFirst()))
    let plan = try await load([ids]).plan
    #expect(plan.deletes == Array(ids.dropFirst()))
    #expect(plan.keptLastCopies.isEmpty)
  }

  @Test func oneShotOfASetSwipedAwayInAnotherPileIsDeleted() async throws {
    try await seed(["a", "b", "c"], queued: ["b"])
    #expect(try await load([["a", "b", "c"]]).plan.deletes == ["b"])
  }

  @Test func theLastLiveCopyIsStillHeldBack() async throws {
    try await seed(["a", "b", "c"], queued: ["a", "b"])
    try await repo.markDeleted(["c"])
    let plan = try await load([["a", "b", "c"]]).plan
    #expect(plan.deletes == ["b"])
    #expect(plan.keptLastCopies == ["a"])
  }

  /// The groups can be older than the last edit: a kept shot that was edited may look like nothing else now.
  @Test(arguments: 2...4)
  func anEditedShotIsNotTheOneThatStays(shots: Int) async throws {
    let ids = (0..<shots).map { "s\($0)" }
    try await seed(ids, queued: Array(ids.dropFirst()))
    try await repo.resetForContentChange(ids: ["s0"])
    let plan = try await load([ids]).plan
    #expect(plan.keptLastCopies == ["s1"])
    #expect(plan.deletes == Array(ids.dropFirst(2)))
  }

  /// Its set is gone, so nothing says another copy stays.
  @Test func aCopyWithoutASetIsHeldBack() async throws {
    try await seed(["a", "b"], queued: ["b"], in: DuplicateQueues.duplicatesId)
    let plan = try await load([], pile: DuplicateQueues.duplicatesId).plan
    #expect(plan.deletes.isEmpty && plan.keptLastCopies == ["b"])
  }

  @Test func aCopyAlsoSwipedAwayForItselfIsDeleted() async throws {
    try await seed(["b"], queued: ["b"], in: DuplicateQueues.duplicatesId)
    try await seed(["b"], queued: ["b"], in: "blurry")
    let plan = try await CommitPlanner.load(
      swipefileIds: [DuplicateQueues.duplicatesId, "blurry"], repositories: repo, isPro: true, quotaRemaining: .max,
      protecting: []).plan
    #expect(plan.deletes == ["b"])
  }

  @Test func onlyQueuedAssetsAreReturnedAndPlanned() async throws {
    try await seed(["a", "b", "x", "y"], queued: ["b"])
    let queue = try await load([["a", "b"], ["x", "y"]])
    #expect(queue.records.map(\.id) == ["b"])
    #expect(queue.plan.itemCount == 1)
  }

  @Test func theFreeQuotaStillApplies() async throws {
    try await seed(["a", "b", "c"], queued: ["b", "c"])
    let plan = try await load([["a", "b", "c"]], isPro: false, remaining: 1).plan
    #expect(plan.deletes.count == 1 && plan.blockedByQuota == 1)
  }

  @Test func anUnknownPileIsSkipped() async throws {
    #expect(try await load([], pile: "nope").plan.isEmpty)
  }
}
