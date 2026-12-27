import Foundation
import GRDB
import Testing
@testable import Store

/// `GroupingChanges`: the generation duplicate groups kept in memory are checked against.
struct GroupingChangesTests {
  @Test func writesGroupingCannotSeeLeaveItAlone() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.save(Fixtures.swipefile("sf1"))
    try await repo.upsertAssets([Fixtures.asset("a"), Fixtures.asset("b")])
    let changes = try await repo.observeGroupingChanges()
    let start = changes.generation
    try await repo.setOriginalLocal(["a"], local: true)
    try await repo.markEmbedded(ids: ["a"])
    try await repo.recordFailedAttempts(ids: ["a"])
    try await repo.record(DecisionRecord(swipefileId: "sf1", assetId: "a", verdict: .action, decidedAt: 1))
    try await repo.recordVideoProbePassed(assetId: "a", bytes: 9)  // a size orders groups, it makes none
    try await repo.markDeleted(["missing"])  // matches no row
    struct Boom: Error {}
    _ = try? await repo.database.writer.write { db in
      try db.execute(sql: "UPDATE asset SET phash = 1 WHERE id = 'a'")
      throw Boom()  // rolled back
    }
    #expect(changes.generation == start)
    try await repo.markDeleted(["a"])
    #expect(changes.generation == start + 1)
    try await repo.database.writer.write { db in try db.execute(sql: "DELETE FROM asset WHERE id = 'b'") }
    #expect(changes.generation == start + 2, "a row removed")
  }

  @Test func theCopiesRollMadeCount() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    let changes = try await repo.observeGroupingChanges()
    var last = changes.generation
    func bumped() -> Bool { defer { last = changes.generation }; return changes.generation > last }
    try await repo.journalBegin(assetID: "a", originalBytes: 2, newBytes: 1)
    #expect(bumped())
    try await repo.journalNoteNewAsset(assetID: "a", newAssetID: "copy")
    #expect(bumped())
    try await repo.journalSetState(assetID: "a", state: .committed, payload: nil)
    #expect(bumped())
    try await repo.pruneJournal(olderThan: .distantFuture)
    #expect(bumped(), "a pruned row's copy is an ordinary photo again")
  }

  @Test func settingALocalityWritesOnlyRowsThatDiffer() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Fixtures.asset("a"), Fixtures.asset("b"), Fixtures.asset("c")])
    #expect(try await repo.setOriginalLocal(["a", "b", "missing"], local: true) == 2, "never checked: both are new")
    #expect(try await repo.setOriginalLocal(["a", "b"], local: true) == 0)
    #expect(try await repo.setOriginalLocal(["a", "b", "c"], local: false) == 3)
    #expect(try await repo.assetsSlim(ids: ["a", "c", "missing"]).allSatisfy { $0.locality == .iCloud })
  }

  @Test func slimRowsAreTheRowsWithoutTheirPrints() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    var a = Fixtures.asset("a")
    a.featurePrint = Data([1, 2, 3]); a.phash = 9
    try await repo.upsertAssets([a, Fixtures.asset("b")])
    let slim = try await repo.assetsSlim(ids: ["b", "a", "missing"]).sorted { $0.id < $1.id }
    var full = try await repo.assets(ids: ["a", "b"])
    #expect(full[0].featurePrint != nil)
    full[0].featurePrint = nil
    #expect(slim == full)
  }
}
