import Commit
import Foundation
import Store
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

  /// The kept shot was swiped away in Screenshots too: deleting the others first must not leave it as the last one, ready
  /// to go with the next pile.
  @Test func aShotLeavingInAnotherPileIsntTheOneThatStays() async throws {
    let set = ["a", "b", "c"]
    try await seed(set, queued: ["b", "c"])
    try await repo.save(CF.swipefile("screenshots"))
    try await repo.record(CF.decision("screenshots", "a"))
    let plan = try await load([set]).plan
    #expect(plan.deletes == ["c"] && plan.keptLastCopies == ["b"])
    // Going to an album elsewhere, or kept there, it does stay.
    try await repo.record(CF.decision("screenshots", "a", .album))
    #expect(try await load([set]).plan.deletes == ["b", "c"])
    try await repo.record(CF.decision("screenshots", "a", .keep))
    #expect(try await load([set]).plan.deletes == ["b", "c"])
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
