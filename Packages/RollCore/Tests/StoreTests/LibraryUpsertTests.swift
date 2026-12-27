import Foundation
import GRDB
import Testing
@testable import Store

/// `Repositories.upsertAssets`: writes only what differs, and resets edited photos in the same transaction (v13).
struct LibraryUpsertTests {
  private func written(_ repo: Repositories, _ body: () async throws -> Void) async throws -> Int {
    let before = try await repo.database.writer.write { $0.totalChangesCount }
    try await body()
    return try await repo.database.writer.write { $0.totalChangesCount } - before
  }

  private static var full: AssetRecord {
    var a = Fixtures.asset("a", created: 10)
    a.duration = 1.5; a.burstId = "b"; a.modified = 20; a.lat = 1; a.lon = 2; a.locationChecked = true; a.edited = 5
    return a
  }

  @Test func everyLibraryColumnIsComparedIncludingToAndFromNull() async throws {
    let changes: [(String, @Sendable (inout AssetRecord) -> Void)] = [
      ("mediaType", { $0.mediaType = 2 }), ("subtypes", { $0.subtypes = 4 }), ("created", { $0.created = nil }),
      ("pixelW", { $0.pixelW = 1 }), ("pixelH", { $0.pixelH = 1 }), ("duration", { $0.duration = nil }),
      ("isFavorite", { $0.isFavorite = true }), ("burstId", { $0.burstId = nil }), ("uti", { $0.uti = "public.png" }),
      ("estBytes", { $0.estBytes = 1 }), ("modified", { $0.modified = 21 }), ("lat", { $0.lat = nil }),
      ("lon", { $0.lon = nil }), ("locationChecked", { $0.locationChecked = false }), ("edited", { $0.edited = 6 }),
    ]
    #expect(changes.map(\.0) == Repositories.libraryColumns, "a new library column needs a line here")
    for (column, change) in changes {
      let repo = Repositories(try AppDatabase.inMemory())
      var record = Self.full
      try await repo.upsertAssets([record])
      #expect(try await written(repo) { try await repo.upsertAssets([record]) } == 0, "unchanged")
      change(&record)
      #expect(try await written(repo) { try await repo.upsertAssets([record]) } > 0, "\(column) changed")
      #expect(try await repo.asset(id: "a") == record, "\(column)")
      #expect(try await written(repo) { try await repo.upsertAssets([Self.full]) } > 0, "\(column) back")
      #expect(try await repo.asset(id: "a") == Self.full, "\(column) back")
    }
  }

  @Test func anUnknownTypeOrEditDateNeitherErasesNorRewrites() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Self.full])
    var unknown = Self.full
    unknown.uti = nil
    unknown.edited = nil
    #expect(try await written(repo) { try await repo.upsertAssets([unknown]) } == 0)
    #expect(try await repo.asset(id: "a") == Self.full)
  }

  @Test func anUnchangedRowComesBackFromDeleted() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Self.full])
    try await repo.markDeleted(["a"])
    #expect(try await repo.upsertAssets([Self.full]).isEmpty)
    #expect(try await repo.asset(id: "a") == Self.full)
  }

  @Test func onlyEditedOrReportedRowsAreReset() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    let rows = ["favourite", "edited", "reported"].map { id in
      var r = Fixtures.asset(id, embedded: true, signalsDone: true)
      r.modified = 1; r.edited = 0
      return r
    }
    try await repo.replaceAssetsForTesting(rows)
    var next = rows
    for i in next.indices { next[i].modified = 2 }
    next[1].edited = 2
    next.append(Fixtures.asset("new"))
    #expect(try await repo.upsertAssets(next, contentChanged: ["reported", "missing"]) == ["edited", "reported"])
    #expect(try await repo.embeddedIds() == ["favourite"])
  }

  /// The text and tag passes hold up to 50 results before they write. An edit in between makes those stale.
  @Test func wordsAndLabelsReadBeforeAnEditAreRefused() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    var photo = Fixtures.asset("a", signalsDone: true)
    photo.edited = 1
    try await repo.replaceAssetsForTesting([photo])
    photo.edited = 2
    #expect(try await repo.upsertAssets([photo]) == ["a"])
    try await repo.commitText([TextFields(id: "a", text: "old words", revision: "r", side: 960)])
    try await repo.commitTags([TagFields(id: "a", labels: [TagLabel(label: "dog", confidence: 0.9)], revision: "r", side: 360)])
    #expect(try await repo.text(assetId: "a") == nil)
    #expect(try await repo.tagLabels(minConfidence: 0.1).isEmpty)
    try await repo.commitSignals([SignalFields(id: "a", signalsDone: true)])
    #expect(try await repo.tagCandidateIds(revision: "r", retryUnread: false, limit: 10) == ["a"], "read again")
  }

  /// v13 only adds the column: nothing is rewritten, so nothing is analysed or embedded again.
  @Test func v13KeepsEarlierRowsAnalysed() async throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v12")
    try await queue.write { db in
      try db.execute(sql: """
        INSERT INTO asset (id, mediaType, subtypes, estBytes, embedded, signalsDone, modified) VALUES ('a', 1, 0, 7, 1, 1, 3)
        """)
    }
    let before = try await queue.read { $0.totalChangesCount }
    let repo = Repositories(try AppDatabase(queue))
    let a = try #require(try await repo.asset(id: "a"))
    #expect(a.embedded && a.signalsDone && a.modified == 3 && a.edited == nil)
    #expect(try await queue.read { $0.totalChangesCount } - before == 2, "the migrations' own bookkeeping rows, v13's and v14's")
  }
}
