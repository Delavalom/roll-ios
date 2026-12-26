import Foundation
import GRDB
import Library
import Store
import Testing
@testable import Indexer

/// The guard for `docs/data-rules/launch-sync.md`: a full sync writes only the rows that differ, and a photo edited
/// while Roll was closed is analysed again (it alone), without mistaking a metadata change for an edit.
struct LaunchSyncTests {
  static let edited = FakeLibrary.id(3)

  /// A library of `count` analysed and embedded photos that all report an earlier edit date where `edits` says so.
  static func analysed(_ count: Int = 10, _ body: (Harness) async throws -> Void) async throws {
    let library = FakeLibrary(count: count)
    library.state.withLock { s in
      for i in s.assets.indices {
        s.assets[i].modified = 1_000
        if i.isMultiple(of: 2) { s.assets[i].edited = 900 }  // half of them were edited before the first sync
      }
    }
    try await Harness.with(library: library) { h in
      let first = try h.indexer()
      try await first.sync()
      try await first.run()
      #expect(try await h.count("signalsDone = 1 AND embedded = 1") == count)
      h.log.clear()
      try await body(h)
    }
  }

  static func change(_ h: Harness, _ id: String = edited, _ body: (inout AssetSnapshot) -> Void) {
    h.library.state.withLock { s in
      guard let i = s.assets.firstIndex(where: { $0.id == id }) else { return }
      body(&s.assets[i])
    }
  }

  static func rowsWritten(_ h: Harness, _ body: () async throws -> Void) async throws -> Int {
    let before = try await h.db.writer.write { $0.totalChangesCount }
    try await body()
    return try await h.db.writer.write { $0.totalChangesCount } - before
  }

  // MARK: Nothing changed

  @Test func aLaunchWithNothingNewWritesNothing() async throws {
    let count = 2_000
    let library = FakeLibrary(count: count, videoEvery: 10)
    library.state.withLock { s in
      for i in s.assets.indices {
        s.assets[i].modified = Double(i) + 0.123_456_7
        if i % 3 == 0 { (s.assets[i].lat, s.assets[i].lon) = (10.1 + Double(i) / 1e5, -20.2) }
        if i % 5 == 0 { s.assets[i].edited = Double(i) + 0.1 }
        // Every kind of file type a stored row can have: looked up, looked up but none reported, not looked up.
        if i % 7 == 0 { (s.assets[i].pixelW, s.assets[i].pixelH) = (100, 100) }
        if i % 2 == 0 { s.utiTable[s.assets[i].id] = "public.png" }
      }
    }
    try await Harness.with(library: library) { h in
      let first = try h.indexer(embedder: false)
      try await first.sync()
      #expect(try await first.resolveTypes(limit: count) > 0)
      for kind in ["uti = ''", "uti = 'public.png'", "uti IS NULL"] { #expect(try await h.count(kind) > 0) }

      let ranking = try await h.repo.observeRankingChanges()
      let generation = ranking.generation
      let relaunched = try h.indexer(embedder: false)
      var rows = 0
      for _ in 0..<2 { rows += try await Self.rowsWritten(h) { try await relaunched.sync() } }
      print("launch-sync: \(rows) of \(count) unchanged rows rewritten, \(ranking.generation - generation) ranking commits")
      #expect(rows == 0)
      #expect(ranking.generation == generation)
    }
  }

  @Test func onlyTheRowThatDiffersIsWritten() async throws {
    try await Self.analysed { h in
      Self.change(h) { $0.isFavorite = true }
      let relaunched = try h.indexer()
      #expect(try await Self.rowsWritten(h) { try await relaunched.sync() } == 1)
      #expect(try await h.repo.asset(id: Self.edited)?.isFavorite == true)
    }
  }

  // MARK: Edited while Roll was closed

  @Test(arguments: ["first edit", "edited again", "reverted", "cropped"])
  func anOfflineEditIsAnalysedAgainAndItsVectorPurged(_ kind: String) async throws {
    // Even ids carry an earlier edit date, odd ones none.
    let id = kind == "first edit" || kind == "cropped" ? FakeLibrary.id(3) : FakeLibrary.id(4)
    try await Self.analysed { h in
      Self.change(h, id) {
        $0.modified = 2_000
        if kind == "cropped" { $0.pixelW = 3_000 } else { $0.edited = 1_999 }
      }
      let relaunched = try h.indexer()
      try await relaunched.sync()
      let row = try #require(try await h.repo.asset(id: id))
      #expect(!row.signalsDone && !row.embedded && row.modified == 2_000)
      #expect(try await relaunched.pendingCount() == 1, "that photo and no other")
      #expect(h.log.all == ["reset:1", "remove:1", "save"], "flags first, then the vector")
      #expect(await h.store.vector(for: id) == nil)
      #expect(await h.store.count == 9)

      let extracted = h.signals.extractCalls
      #expect(try await relaunched.run().processed == 1)
      #expect(h.signals.extractCalls == extracted + 1)
      #expect(try await Self.rowsWritten(h) { try await relaunched.sync() } == 0, "handled once, not on each launch")
      #expect(try await relaunched.pendingCount() == 0)
      #expect(try await h.store.reconcileReport() == ReconcileReport(clearedFlags: 0, removedVectors: 0))
    }
  }

  /// Favourites, albums, a new date or place, an iCloud pass over the library: they move `modified`, not the edit date.
  @Test func aLibraryWideDateBumpAnalysesNothingAgain() async throws {
    try await Self.analysed { h in
      h.library.state.withLock { s in
        for i in s.assets.indices {
          s.assets[i].modified = 5_000
          s.assets[i].isFavorite = true
          s.assets[i].created = 7
          s.assets[i].lat = 10
          s.assets[i].lon = 20
        }
      }
      let relaunched = try h.indexer()
      #expect(try await Self.rowsWritten(h) { try await relaunched.sync() } == 10)
      #expect(try await h.count("signalsDone = 1 AND embedded = 1 AND modified = 5000") == 10)
      #expect(h.log.vectorEvents.isEmpty)
      #expect(try await relaunched.pendingCount() == 0)
    }
  }

  /// A change notification for something else can reach the Store before the first sync of a launch: its upsert stores
  /// the new edit date, so it has to spot the offline edit too.
  @Test func anOfflineEditIsNotMaskedByALaterMetadataNotification() async throws {
    try await Self.analysed { h in
      Self.change(h) { $0.modified = 2_000; $0.edited = 1_999; $0.isFavorite = true }
      let relaunched = try h.indexer()
      try await relaunched.apply(LibraryChange(changed: [Self.edited]))
      #expect(await h.store.vector(for: Self.edited) == nil)
      try await relaunched.sync()
      #expect(try await relaunched.pendingCount() == 1)
    }
  }

  // MARK: Killed, and upgraded

  /// Roll dies right after the metadata lands. The reset is in the same transaction, so the edit isn't lost; the vector
  /// goes when the index is next opened.
  @Test func anEditSurvivesAKillBeforeTheVectorPurge() async throws {
    try await Self.analysed { h in
      Self.change(h) { $0.modified = 2_000; $0.edited = 1_999 }
      let snapshot = try #require(h.library.snapshots(ids: [Self.edited]).first)
      _ = try await h.repo.upsertAssets([AssetRecord(snapshot, estBytes: 1)])  // and nothing after it
      #expect(try await h.store.reconcileReport() == ReconcileReport(clearedFlags: 0, removedVectors: 1))
      let relaunched = try h.indexer()
      try await relaunched.sync()
      #expect(try await relaunched.run().processed == 1)
    }
  }

  /// Rows from before v13 don't know their edit date. The first sync fills it in and takes them as analysed as of now,
  /// however many of them were edited in the past.
  @Test func theFirstSyncAfterTheUpgradeAnalysesNothingAgain() async throws {
    try await Self.analysed { h in
      try await h.db.writer.write { try $0.execute(sql: "UPDATE asset SET edited = NULL") }
      Self.change(h, FakeLibrary.id(4)) { $0.modified = 2_000 }  // and a favourite on an edited photo
      let upgraded = try h.indexer()
      try await upgraded.sync()
      #expect(try await upgraded.pendingCount() == 0)
      #expect(try await h.count("edited = 900") == 5)
      #expect(try await h.count("edited = 0") == 5)
      #expect(try await Self.rowsWritten(h) { try await upgraded.sync() } == 0)
    }
  }

  /// ... except a photo edited between the old version's last sync and this one: its edit is newer than the row.
  @Test func anEditInTheUpgradeGapIsStillSeen() async throws {
    try await Self.analysed { h in
      try await h.db.writer.write { try $0.execute(sql: "UPDATE asset SET edited = NULL") }
      Self.change(h) { $0.modified = 2_000; $0.edited = 1_999 }
      let upgraded = try h.indexer()
      try await upgraded.sync()
      #expect(try await upgraded.pendingCount() == 1)
      #expect(await h.store.vector(for: Self.edited) == nil)
    }
  }
}
