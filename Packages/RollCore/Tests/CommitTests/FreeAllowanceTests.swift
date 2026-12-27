import Entitlements
import Store
import Testing
@testable import Commit

/// What the card stack says about the free limit is what Review & apply then does (docs/data-rules/free-limit.md).
struct FreeAllowanceTests {
  let database: AppDatabase
  let repo: Repositories
  let quota: FreeQuota

  init() throws {
    database = try AppDatabase.inMemory()
    repo = Repositories(database)
    quota = FreeQuota(database)
  }

  private func queue(_ ids: [String], in pile: SwipefileRecord, _ verdict: Verdict = .action) async throws {
    if try await repo.swipefile(id: pile.id) == nil { try await repo.save(pile) }
    for id in ids where try await repo.asset(id: id) == nil { try await repo.upsertAssets([CF.asset(id)]) }
    for id in ids { try await repo.record(CF.decision(pile.id, id, verdict)) }
  }

  private func ids(_ prefix: String, _ count: Int) -> [String] { (0..<count).map { "\(prefix)\($0)" } }

  @Test(arguments: [(0, 0), (0, 49), (0, 50), (0, 51), (0, 200), (38, 12), (38, 13), (50, 0), (50, 3)])
  func thePileSaysWhatTheReviewWillHoldBack(spent: Int, swiped: Int) async throws {
    let pile = CF.swipefile("p")
    try await repo.save(pile)
    try await quota.consume(spent)
    try await queue(ids("a", swiped), in: pile)
    let allowance = try await quota.allowance(for: ["p"])
    let plan = try await CommitPlanner.load(swipefileIds: ["p"], repositories: repo, isPro: false,
                                            quotaRemaining: try await quota.remaining(), protecting: []).plan
    #expect(allowance.past == plan.blockedByQuota)
    #expect(allowance.left == max(0, 50 - spent - swiped))
    #expect((allowance.detail == nil) == (allowance.left > 0), "the notice shows exactly when none are left")
  }

  @Test func onlyWhatSpendsAFreeCleanupCounts() async throws {
    let pile = CF.swipefile("p")
    try await queue(["gone", "delete"], in: pile)
    try await queue(["keep"], in: pile, .keep)
    try await queue(["up"], in: pile, .album)
    try await queue(["trip"], in: CF.swipefile("trip", .album))
    try await queue(["video"], in: CF.swipefile("big", .squish))
    try await repo.markDeleted(["gone"])
    #expect(try await quota.allowance(for: ["p"]) == FreeAllowance(remaining: 50, here: 1, elsewhere: 1))
    #expect(try await quota.allowance(for: ["trip"]) == FreeAllowance(remaining: 50, here: 0, elsewhere: 2))
    try await repo.markApplied(swipefileId: "p", assetIds: ["delete"])
    #expect(try await quota.allowance(for: ["p"]).here == 0, "applied ones are done waiting")
  }

  @Test func pilesShareTheFreeCleanupsAndAPhotoInTwoPilesCountsOnce() async throws {
    try await queue(ids("a", 30), in: CF.swipefile("p"))
    try await queue(ids("a", 5) + ids("b", 20), in: CF.swipefile("q"))
    #expect(try await quota.allowance(for: ["p"]) == FreeAllowance(remaining: 50, here: 30, elsewhere: 20))
    #expect(try await quota.allowance(for: ["q"]) == FreeAllowance(remaining: 50, here: 25, elsewhere: 25))
    #expect(try await quota.allowance(for: ["p", "q"]) == FreeAllowance(remaining: 50, here: 50))
  }

  /// Squish's queue belongs to its open sheet: what a killed app left in it isn't waiting anywhere someone can see.
  @Test func aLeftoverSquishQueueClaimsNothingFromOtherPiles() async throws {
    try await queue(["a"], in: CF.swipefile("p"))
    try await queue(ids("v", 60), in: CF.swipefile(SheetQueues.squishId, .squish))
    #expect(try await quota.allowance(for: ["p"]) == FreeAllowance(remaining: 50, here: 1))
    #expect(try await quota.allowance(for: [SheetQueues.squishId]) == FreeAllowance(remaining: 50, here: 60, elsewhere: 1))
  }

  /// The same for picks: they're only waiting while their last check is open.
  @Test func leftoverPicksClaimNothingFromOtherPiles() async throws {
    try await queue(["a"], in: CF.swipefile("p"))
    try await repo.upsertAssets(ids("v", 60).map { CF.asset($0) })
    try await PicksQueue.replace(with: ids("v", 60), repositories: repo)
    #expect(try await quota.allowance(for: ["p"]) == FreeAllowance(remaining: 50, here: 1))
    #expect(try await quota.allowance(for: [PicksQueue.swipefileId]) == FreeAllowance(remaining: 50, here: 60, elsewhere: 1))
  }

  @Test func aPhotoPickedHereAndQueuedInAnotherPileCountsOnce() async throws {
    try await queue(ids("v", 30), in: CF.swipefile("p"))
    let picked = Set(ids("v", 30))
    #expect(try await quota.allowance(for: [SheetQueues.squishId], picked: picked) == FreeAllowance(remaining: 50, here: 30))
    #expect(try await quota.allowance(for: ["q"], picked: ["new"]) == FreeAllowance(remaining: 50, here: 1, elsewhere: 30))
  }

  @Test func theWords() {
    func says(_ remaining: Int, _ here: Int, _ elsewhere: Int = 0) -> [String?] {
      let a = FreeAllowance(remaining: remaining, here: here, elsewhere: elsewhere)
      return [a.title, a.detail]
    }
    #expect(says(50, 12) == ["38 free cleanups left", nil])
    #expect(says(50, 49) == ["1 free cleanup left", nil])
    #expect(says(50, 12, 8) == ["30 free cleanups left with 8 queued in other piles", nil])
    #expect(says(50, 50) == ["No free cleanups left", "These can go now. More than that needs Roll Pro."])
    #expect(says(50, 10, 40) == ["No free cleanups left", "Your piles share them, and 40 are queued in other piles."])
    #expect(says(50, 51) == ["1 of these needs Roll Pro", "The first 50 can go now, the rest once you unlock it."])
    #expect(says(0, 0) == ["No free cleanups left", "You can keep going. Applying more needs Roll Pro."])
    #expect(says(0, 3) == ["All 3 of these need Roll Pro", "Your 50 free cleanups are used."])
    #expect(says(0, 1) == ["This one needs Roll Pro", "Your 50 free cleanups are used."])
  }
}
