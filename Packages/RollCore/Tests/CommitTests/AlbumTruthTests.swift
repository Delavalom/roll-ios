import Entitlements
import Foundation
import Store
import Testing
@testable import Commit

/// Guards docs/data-rules/album-truth.md: making an album ends with the picked photos in it, whatever Roll remembers.
struct AlbumTruthTests {
  let db: AppDatabase
  let repo: Repositories
  let library = FakeLibrary()

  init() throws {
    db = try AppDatabase.inMemory()
    repo = Repositories(db)
  }

  /// "Make album" as the app runs it: queue, plan, apply, and what the created screen says.
  @discardableResult
  func make(_ album: String, _ ids: [String], in library: FakeLibrary? = nil, albumAddsCount: Bool = false) async throws
    -> (outcome: AlbumOutcome, plan: CommitPlan, report: CommitReport) {
    let id = try await AlbumQueue.replace(album: album, with: ids, repositories: repo)
    let queued = try await repo.queued(for: id)
    let plan = CommitPlanner.plan(queued: queued, records: CF.byId(try await repo.assets(ids: queued.map(\.assetId))),
                                  swipefiles: CF.byId(try await repo.swipefiles()), isPro: false,
                                  quotaRemaining: try await FreeQuota(db).remaining(), albumAddsCount: albumAddsCount)
    let committer = PhotoKitCommitter(library: library ?? self.library, database: db, pro: FixedPro(value: false),
                                      squish: nil, albumAddsCount: albumAddsCount)
    guard case let .applied(report) = try await committer.apply(plan) else { throw TestError() }
    return (AlbumOutcome(album: album, plan: plan, report: report), plan, report)
  }

  func add(_ ids: [String]) async throws { try await repo.upsertAssets(ids.map { CF.asset($0) }) }

  @Test func anAlbumDeletedInPhotosIsMadeAgainWithEveryPickedPhoto() async throws {
    try await add(["a", "b", "c"])
    try await make("Trip", ["a", "b"])
    library.setAlbum("Trip", nil)
    let again = try await make("Trip", ["a", "b"])
    print("data-win remade-album \(library.albums["Trip"]?.count ?? 0) of 2 picked photos are in the remade album")
    #expect(library.albums["Trip"] == ["a", "b"])
    #expect(again.outcome == AlbumOutcome(album: "Trip", added: ["a", "b"]))

    library.setAlbum("Trip", nil)
    try await make("Trip", ["a", "b", "c"])
    #expect(library.albums["Trip"] == ["a", "b", "c"], "not only the new one")
  }

  @Test func aPhotoTakenOutInPhotosGoesBackInAndTheScreenCountsOnlyIt() async throws {
    try await add(["a", "b", "c"])
    try await make("Trip", ["a", "b", "c"])
    library.setAlbum("Trip", ["b"])
    let again = try await make("Trip", ["a", "b"])
    #expect(library.albums["Trip"] == ["b", "a"])
    #expect(again.outcome == AlbumOutcome(album: "Trip", added: ["a"], alreadyIn: 1))
    #expect(again.outcome.title == "Added 1 photo to “Trip”")
    #expect(again.outcome.message == "The album is in Photos on this iPhone. 1 photo you picked was already in it.")
  }

  @Test func photosThePersonPutInThemselvesCountAsAlreadyThere() async throws {
    try await add(["a", "b"])
    library.setAlbum("Trip", ["a", "b"])
    let made = try await make("Trip", ["a", "b"], albumAddsCount: true)
    #expect(made.report.addedToAlbums.isEmpty && made.report.alreadyInAlbums == ["Trip": ["a", "b"]])
    #expect(made.report.quotaSpent == 0, "nothing changed, nothing charged")
    #expect(made.outcome.title == "Already in “Trip”")
    #expect(made.outcome.message == "Every photo you picked was already in this album.")
  }

  /// Roll finds an album by its title, so a renamed one isn't found: the old name makes a new album, complete.
  @Test func aRenamedAlbumIsLeftAloneAndTheOldNameMakesAWholeNewOne() async throws {
    try await add(["a", "b"])
    try await make("Trip", ["a", "b"])
    library.setAlbum("Trip", nil)
    library.setAlbum("Summer", ["a", "b"])
    try await make("Trip", ["a", "b"])
    #expect(library.albums == ["Summer": ["a", "b"], "Trip": ["a", "b"]])
  }

  @Test func withTheQuotaSwitchOnAPhotoIsNeverChargedTwiceForTheSameAlbum() async throws {
    try await add(["a", "b", "c"])
    #expect(try await make("Trip", ["a", "b"], albumAddsCount: true).report.quotaSpent == 2)
    #expect(try await make("Trip", ["a", "b"], albumAddsCount: true).report.quotaSpent == 0, "all still there")
    library.setAlbum("Trip", nil)
    #expect(try await make("Trip", ["a", "b", "c"], albumAddsCount: true).report.quotaSpent == 1, "only c is new")
    #expect(try await FreeQuota(db).remaining() == FreeQuota.limit - 3)

    try await FreeQuota(db).consumeUpTo(FreeQuota.limit)
    library.setAlbum("Trip", nil)
    let broke = try await make("Trip", ["a", "b"], albumAddsCount: true)
    #expect(broke.plan.blockedByQuota == 0, "paid for already, so the free limit doesn't block it")
    #expect(library.albums["Trip"] == ["a", "b"])
  }

  @Test func aPhotoMovedHereAndDeletedElsewhereIsOnlyDeleted() async throws {
    try await add(["a", "b"])
    try await make("Trip", ["a", "b"])
    // Queued for the album again, and swiped away in another pile, applied together: the delete wins and settles both.
    let id = try await AlbumQueue.replace(album: "Trip", with: ["a"], repositories: repo)
    try await repo.save(CF.swipefile("sf"))
    try await repo.record(CF.decision("sf", "a", at: 1))
    let queued = try await repo.queued(for: id) + repo.queued(for: "sf")
    let plan = CommitPlanner.plan(queued: queued, records: CF.byId(try await repo.assets(ids: ["a"])),
                                  swipefiles: CF.byId(try await repo.swipefiles()), isPro: true, quotaRemaining: 0)
    #expect(plan.deletes == ["a"] && plan.albumMoves.isEmpty)
    let committer = PhotoKitCommitter(library: library, database: db, pro: FixedPro(value: true), squish: nil)
    _ = try await committer.apply(plan)
    #expect(try await repo.queued(for: id).isEmpty)

    // Making the album again: the deleted photo is left out, and the screen says so.
    library.setAlbum("Trip", nil)
    let made = try await make("Trip", ["a", "b"])
    #expect(library.albums["Trip"] == ["b"])
    #expect(made.outcome == AlbumOutcome(album: "Trip", added: ["b"], missing: 1))
    #expect(made.outcome.message.hasSuffix("1 photo you picked isn't in your library any more."))
    let none = try await make("Trip", ["a"])
    #expect(none.outcome.isEmpty && none.outcome.title == "Nothing was added")
  }

  @Test func photosGoneFromPhotosButNotYetFromTheStoreArentCountedAsAdded() async throws {
    try await add(["a", "b"])
    let library = FakeLibrary(gone: ["a", "b"])
    let made = try await make("Trip", ["a", "b"], in: library)
    #expect(made.outcome == AlbumOutcome(album: "Trip", added: [], missing: 2))
    #expect(library.albums["Trip"] == nil, "no empty album")
  }

  @Test func leavingAPhotoOutAgainKeepsWhatWasDecidedAboutIt() async throws {
    try await add(["a", "b", "c", "d"])
    try await make("Trip", ["a"])
    try await AlbumQueue.pass(album: "Trip", ids: ["b"], repositories: repo)
    // Queued with a, but never applied (a failure, or Back); then made with other photos.
    try await AlbumQueue.replace(album: "Trip", with: ["a", "c"], repositories: repo)
    let id = try await AlbumQueue.replace(album: "Trip", with: ["d"], repositories: repo)
    let decisions = try await repo.decisions(for: id)
    #expect(decisions.first { $0.assetId == "a" }?.applied == true, "it was added once")
    #expect(decisions.first { $0.assetId == "b" }?.verdict == .keep, "it was passed over")
    #expect(Set(decisions.map(\.assetId)) == ["a", "b", "d"])
    #expect(try await repo.queued(for: id).map(\.assetId) == ["d"])
  }
}
