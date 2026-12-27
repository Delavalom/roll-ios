import Foundation
import Overview
import Store
import Testing

struct DuplicateReviewTests {
  let repo: Repositories
  let group = DuplicateGroup(id: "a", members: ["a", "b", "c"], keeper: "b", kind: .duplicates, reclaimableBytes: 0)

  init() throws { repo = Repositories(try AppDatabase.inMemory()) }

  @Test func theSystemSwipefileDeletesAndIsHidden() async throws {
    let swipefile = try await DuplicateReview.ensureSwipefile(repositories: repo, now: 7)
    #expect(swipefile.id == SystemSwipefile.duplicatesId)
    #expect(swipefile.action == .delete)
    #expect(SystemSwipefile.isHidden(swipefile))
    // Idempotent: the stored record is returned, not replaced.
    #expect(try await DuplicateReview.ensureSwipefile(repositories: repo, now: 99).created == 7)
  }

  @Test func keptShotsAreRememberedPerKind() async throws {
    try await DuplicateReview.saveKept(["a", "b"], members: group.members, kind: .duplicates, repositories: repo, now: 1)
    #expect(try await DuplicateReview.kept(.duplicates, repositories: repo) == ["a", "b"])
    #expect(try await DuplicateReview.kept(.similarShots, repositories: repo).isEmpty)
    #expect(try await repo.queued(for: SystemSwipefile.duplicatesId).isEmpty, "keeping never queues anything")
    try await DuplicateReview.saveKept(["c"], members: group.members, kind: .duplicates, repositories: repo, now: 2)
    #expect(try await DuplicateReview.kept(.duplicates, repositories: repo) == ["c"])
    try await DuplicateReview.saveKept([], members: group.members, kind: .duplicates, repositories: repo, now: 3)
    #expect(try await DuplicateReview.kept(.duplicates, repositories: repo).isEmpty)
  }

  @Test func anOldQueueIsEmptiedAndKeptShotsStay() async throws {
    try await DuplicateReview.saveKept(["a"], members: ["a"], kind: .similarShots, repositories: repo, now: 1)
    try await repo.replaceQueue(swipefileId: SystemSwipefile.similarShotsId, with: ["b", "c"], at: 2)
    try await DuplicateReview.clearQueues(repositories: repo)
    #expect(try await repo.queued(for: SystemSwipefile.similarShotsId).isEmpty)
    #expect(try await DuplicateReview.kept(.similarShots, repositories: repo) == ["a"])
  }

  @Test func protectedGroupsPutTheImpliedKeeperFirst() {
    #expect(DuplicateReview.protectedGroups([group], queued: []) == [["b", "a", "c"]])
    #expect(DuplicateReview.protectedGroups([group], queued: ["b", "c"]) == [["a", "b", "c"]])
  }

  @Test func keeperFallsBackToTheDefaultUnlessExactlyOneIsLeft() {
    #expect(DuplicateReview.keeper(of: group, queued: []) == "b")
    #expect(DuplicateReview.keeper(of: group, queued: ["a"]) == "b")
    #expect(DuplicateReview.keeper(of: group, queued: ["b", "c"]) == "a")
  }
}
