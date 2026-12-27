import Foundation
import GRDB
import Testing
@testable import Store

/// Guards `docs/data-rules/deleted-photos.md`: 30 days after a photo left the library, its row says nothing about it.
struct ForgetGonePhotosTests {
  static let now = Date(timeIntervalSince1970: 1_800_000_000)
  static func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

  let repo: Repositories
  let db: AppDatabase

  init() throws {
    db = try AppDatabase.inMemory()
    repo = Repositories(db)
  }

  /// A row with every column set to something `forgetGonePhotos` has to clear.
  static func full(_ id: String, embedded: Bool = false) -> AssetRecord {
    AssetRecord(id: id, mediaType: 1, subtypes: 4, created: 5, pixelW: 40, pixelH: 30, duration: 2, isFavorite: true,
                burstId: "burst", uti: "public.heic", estBytes: 1_000, cloudOnly: true, embedded: embedded,
                signalsDone: true, blur: 3, aesthetic: 0.4, isUtility: true, sensitive: true, phash: 0xFF00,
                featurePrint: Data(repeating: 7, count: 3_000), attempts: 2, modified: 6, source: .full,
                previewSide: 300, originalLocal: true, lat: 1.5, lon: 2.5, locationChecked: true, eventId: "moment",
                edited: 7, fileBytes: 1_000)
  }

  /// The stored values by column, and `rowid_`.
  private func row(_ id: String) async throws -> [String: DatabaseValue]? {
    try await db.writer.read { db in
      try Row.fetchOne(db, sql: "SELECT rowid AS rowid_, * FROM asset WHERE id = ?", arguments: [id])
        .map { Dictionary(uniqueKeysWithValues: $0.map { ($0.0, $0.1) }) }
    }
  }

  private static func isReset(_ row: [String: DatabaseValue], _ column: Repositories.ForgottenColumn) -> Bool {
    row[column.name] == (column.reset == "NULL" ? .null : 0.databaseValue)
  }

  private func forget() async throws -> Int {
    try await repo.forgetGonePhotos(goneBefore: Self.now.addingTimeInterval(-Repositories.goneRetention))
  }

  /// Fails when a migration adds a column nobody decided about: put it in `forgottenColumns` (what it is reset to), or
  /// in `keptColumns` with the reason it may outlive the photo.
  @Test func everyAssetColumnIsEitherClearedOrKeptOnPurpose() async throws {
    let columns = try await db.writer.read { db in try db.columns(in: "asset").map(\.name) }
    let forgotten = Repositories.forgottenColumns.map(\.name), kept = Repositories.keptColumns
    #expect(Set(forgotten).isDisjoint(with: kept))
    #expect((forgotten + kept).sorted() == columns.sorted())
  }

  @Test func aPhotoGone31DaysKeepsNoneOfItsColumns() async throws {
    try await repo.replaceAssetsForTesting([Self.full("a")])
    let before = try #require(try await row("a"))
    for column in Repositories.forgottenColumns {
      #expect(!Self.isReset(before, column), "the fixture sets \(column.name), or this test proves nothing")
    }
    try await repo.markDeleted(["a"], at: Self.daysAgo(31))
    #expect(try await forget() == 1)

    let after = try #require(try await row("a"), "the row stays: living albums rely on rowids never being reused")
    let left = Repositories.forgottenColumns.filter { !Self.isReset(after, $0) }.map(\.name)
    #expect(left.isEmpty)
    #expect(after["rowid_"] == before["rowid_"])
    #expect(after["deleted"] == 1.databaseValue)
    #expect(after["deletedAt"] == Self.daysAgo(31).timeIntervalSince1970.databaseValue)
    print("deleted-photos: \(left.count) of \(Repositories.forgottenColumns.count) columns left after 31 days")
  }

  @Test func aPhotoGone29DaysIsUntouched() async throws {
    try await repo.replaceAssetsForTesting([Self.full("a")])
    try await repo.markDeleted(["a"], at: Self.daysAgo(29))
    let before = try await row("a")
    #expect(try await forget() == 0)
    #expect(try await row("a") == before)
  }

  @Test func livePhotosNeverChange() async throws {
    // Even one that still carries an old deletion date.
    var odd = Self.full("odd", embedded: true)
    odd.deletedAt = 1
    try await repo.replaceAssetsForTesting([Self.full("live", embedded: true), odd, Self.full("gone")])
    try await repo.markDeleted(["gone"], at: Self.daysAgo(400))
    let live = try await row("live"), oddRow = try await row("odd")
    #expect(try await forget() == 1)
    #expect(try await row("live") == live)
    #expect(try await row("odd") == oddRow)
  }

  @Test func aSecondRunWritesNothing() async throws {
    try await repo.replaceAssetsForTesting([Self.full("a"), Self.full("b")])
    try await repo.markDeleted(["a"], at: Self.daysAgo(31))
    #expect(try await forget() == 1)
    let changes = try await db.writer.write { db in db.totalChangesCount }
    #expect(try await forget() == 0)
    #expect(try await db.writer.write { db in db.totalChangesCount } == changes)
  }

  @Test func moreThanOneBatchIsForgotten() async throws {
    let many = (0..<(Repositories.batchSize * 2 + 3)).map { Self.full("m\($0)") }
    try await repo.replaceAssetsForTesting(many)
    try await repo.markDeleted(many.map(\.id), at: Self.daysAgo(31))
    #expect(try await forget() == many.count)
    #expect(try await forget() == 0)
  }

  /// The space goes back to the file for new photos (an UPDATE in place would leave it stranded in half-empty pages), and
  /// no rowid moves, also those of the photos around them.
  @Test func theSpaceCanBeUsedAgainAndNoRowidMoves() async throws {
    let many = (0..<600).map { Self.full("m\($0)") }
    try await repo.replaceAssetsForTesting(many)
    let rowids = try await repo.assetRowids(ids: many.map(\.id))
    try await repo.markDeleted(many.enumerated().filter { $0.offset % 3 == 0 }.map(\.element.id), at: Self.daysAgo(31))
    #expect(try await forget() == 200)
    let free = try await db.writer.read { db in try Int.fetchOne(db, sql: "PRAGMA freelist_count") ?? 0 }
    #expect(free >= 150, "about one page per fingerprint, got \(free)")
    #expect(try await repo.assetRowids(ids: many.map(\.id)) == rowids)
    #expect(try await repo.maxAssetRowid() == rowids.values.max())
  }

  /// Limited access to Photos marks every photo that isn't shared as deleted, so full access can bring thousands back.
  @Test func aPhotoThatComesBackIsAnalysedAgain() async throws {
    try await repo.replaceAssetsForTesting([Self.full("a")])
    let rowid = try await repo.assetRowids(ids: ["a"])["a"]
    try await repo.markDeleted(["a"], at: Self.daysAgo(31))
    _ = try await forget()
    #expect(try await repo.pendingAssetIds(includingEmbedding: false, includingCloudOnly: false).isEmpty)

    var back = Fixtures.asset("a", created: 5)
    (back.lat, back.lon, back.locationChecked, back.edited) = (1.5, 2.5, true, 7)
    try await repo.upsertAssets([back])
    #expect(try await repo.pendingAssetIds(includingEmbedding: false, includingCloudOnly: false) == ["a"])
    let now = try #require(try await repo.asset(id: "a"))
    #expect(!now.deleted && now.deletedAt == nil && now.created == 5 && now.lat == 1.5 && now.estBytes == back.estBytes)
    #expect(try await repo.assetRowids(ids: ["a"])["a"] == rowid)
  }

  /// The vector goes by its own path, which finds it through this flag (`Indexer.purgeDeletedVectors`).
  @Test func aVectorStillWaitingToBeRemovedIsNotForgotten() async throws {
    try await repo.replaceAssetsForTesting([Self.full("a", embedded: true)])
    try await repo.markDeleted(["a"], at: Self.daysAgo(31))
    _ = try await forget()
    #expect(try await repo.deletedEmbeddedIds() == ["a"])
  }

  /// Nothing visible changed, so the search pool isn't read again (nor, with `GroupingChanges`, are groups remade).
  @Test func rankingDoesNotHearAboutIt() async throws {
    try await repo.replaceAssetsForTesting([Self.full("a"), Self.full("live")])
    try await repo.markDeleted(["a"], at: Self.daysAgo(31))
    let changes = try await repo.observeRankingChanges()
    let before = (changes.generation, changes.tagGeneration)
    #expect(try await forget() == 1)
    #expect((changes.generation, changes.tagGeneration) == before)
    try await repo.markDeleted(["live"], at: Self.now)
    #expect(changes.generation > before.0, "later writes are still counted")
  }

  @Test func decisionsStay() async throws {
    try await repo.save(Fixtures.swipefile("sf"))
    try await repo.replaceAssetsForTesting([Self.full("a")])
    let decision = DecisionRecord(swipefileId: "sf", assetId: "a", verdict: .action, decidedAt: 1, applied: true)
    try await repo.record(decision)
    try await repo.markDeleted(["a"], at: Self.daysAgo(31))
    _ = try await forget()
    #expect(try await repo.decisions(for: "sf") == [decision])
  }

  @Test func videoAndRefusalFactsGoWithTheirPhoto() async throws {
    try await repo.replaceAssetsForTesting(["old", "recent", "live"].map { Self.full($0) })
    for id in ["old", "recent", "live"] {
      try await repo.recordSquishRefusal(assetId: id, reason: "Dolby Vision")
      try await repo.recordVideoProbePassed(assetId: id, facts: VideoProbeFacts(codec: "hvc1", fps: 30), bytes: 9)
    }
    try await repo.markDeleted(["old"], at: Self.daysAgo(31))
    try await repo.markDeleted(["recent"], at: Self.daysAgo(29))
    _ = try await forget()
    for table in ["squishRefusal", "videoProbe"] {
      let ids = try await db.writer.read { db in try String.fetchAll(db, sql: "SELECT assetId FROM \(table) ORDER BY 1") }
      #expect(ids == ["live", "recent"], "\(table)")
    }
  }

  /// A verified squish keeps the place and dates of both photos in `payload`, which only an open squish needs.
  @Test func aSettledSquishLosesItsSnapshotAndAnOpenOneNever() async throws {
    let payload = Data("snapshot".utf8)
    let states: [(String, SquishJournalRecord.State, Double)] = [
      ("committed", .committed, 31), ("discarded", .discarded, 31), ("recent", .committed, 29), ("open", .verified, 31),
    ]
    for (id, state, days) in states {
      try await repo.journalBegin(assetID: id, originalBytes: 9, newBytes: 4)
      try await repo.journalNoteNewAssetAsync(assetID: id, newAssetID: id + "-copy")
      try await repo.journalSetState(assetID: id, state: state, payload: payload, at: Self.daysAgo(days))
    }
    let copies = try await repo.journaledCopyIDs()
    _ = try await forget()
    for (id, state, _) in states {
      let entry = try #require(try await repo.journalEntry(assetID: id))
      #expect(entry.state == state)
      #expect(entry.payload == (["recent", "open"].contains(id) ? payload : nil), "\(id)")
    }
    #expect(try await repo.journaledCopyIDs() == copies, "Roll's own copies are still never offered")
  }

  /// SQLite leaves deleted content in its files unless told otherwise, and FTS5 keeps deleted words until its segments
  /// merge. After forgetting, neither the print nor the words are anywhere in the files a backup would copy.
  @Test func nothingIsLeftInTheFiles() async throws {
    try await Self.onDisk { repo, traces in
      #expect(try await repo.forgetGonePhotos(goneBefore: Self.daysAgo(30)) == 20)
      let left = try traces()
      #expect(left.isEmpty)
      #expect(try await repo.keywordCoverage(terms: ["plain"]).count == 20, "live words still found")
    }
  }

  /// A read in progress keeps the old pages in the log, and by the next run there is no row left to clear.
  @Test func aReadInTheWayOnlyDelaysIt() async throws {
    try await Self.onDisk { repo, traces in
      let snapshot = try (repo.database.writer as! DatabasePool).makeSnapshot()
      #expect(try await repo.forgetGonePhotos(goneBefore: Self.daysAgo(30)) == 20)
      let during = try traces()
      #expect(!during.isEmpty, "or this test proves nothing")
      try snapshot.close()
      #expect(try await repo.forgetGonePhotos(goneBefore: Self.daysAgo(30)) == 0)
      let left = try traces()
      #expect(left.isEmpty)
    }
  }

  /// A database file with 20 photos gone for 31 days and 20 live ones; `traces` lists what of the gone ones is still in
  /// its files.
  private static func onDisk(_ body: (Repositories, () throws -> [String]) async throws -> Void) async throws {
    try await Fixtures.withTempDirectory { dir in
      let url = dir.appendingPathComponent("roll.sqlite")
      let repo = Repositories(try AppDatabase.open(at: url))
      let markers = ["PRINTMARKER", "zebraquux"]
      func traces() throws -> [String] {
        let files = try ["", "-wal"].map { url.path + $0 }.filter(FileManager.default.fileExists)
          .map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
        return markers.filter { marker in files.contains { $0.range(of: Data(marker.utf8)) != nil } }
      }
      var records = (0..<40).map { full("p\($0)") }
      for i in 0..<20 { records[i].featurePrint = Data(String(repeating: markers[0], count: 270).utf8) }
      try await repo.replaceAssetsForTesting(records)
      try await repo.commitText(records.enumerated().map { i, record in
        TextFields(id: record.id, text: i < 20 ? "zebraquux total" : "plain total", revision: "r", side: 960)
      })
      let stored = try traces()
      #expect(stored == markers)
      try await repo.markDeleted(records.prefix(20).map(\.id), at: daysAgo(31))
      try await body(repo, traces)
    }
  }
}
