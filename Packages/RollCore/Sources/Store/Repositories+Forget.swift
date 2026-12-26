import Foundation
import GRDB
import SQLite3

/// Forgets photos that left the library a while ago (rule: `docs/data-rules/deleted-photos.md`).
extension Repositories {
  /// How long a photo that left the library stays known in full. Photos keeps deleted ones for 30 days in Recently
  /// Deleted, and switching to limited access marks every photo that isn't shared as deleted: a photo that comes back
  /// within this time needs no new analysis.
  public static let goneRetention: TimeInterval = 30 * 86_400

  struct ForgottenColumn: Sendable {
    let name: String
    /// SQL literal: NULL, or 0 for the columns that can't be NULL.
    let reset: String
  }

  /// Everything the row says about the photo: what the library reported and what Roll worked out. A photo that comes
  /// back gets the first part from the upsert and the second from a new analysis (`signalsDone` 0). A new `asset` column
  /// goes here or in `keptColumns` (a test fails until it does).
  static let forgottenColumns = [
    "created", "pixelW", "pixelH", "duration", "burstId", "uti", "modified", "edited", "lat", "lon", "eventId",
    "blur", "aesthetic", "isUtility", "sensitive", "phash", "featurePrint", "source", "previewSide", "originalLocal",
  ].map { ForgottenColumn(name: $0, reset: "NULL") } + [
    "subtypes", "isFavorite", "estBytes", "cloudOnly", "signalsDone", "attempts", "locationChecked",
  ].map { ForgottenColumn(name: $0, reset: "0") }

  /// What outlives the photo: the row itself, because living albums compare rowids and those must never be reused
  /// (`maxAssetRowid`); `id`, which decisions refer to; `mediaType`, photo or video; when it went; and `embedded`, which
  /// is how a vector that couldn't be removed yet is found (`deletedEmbeddedIds`).
  static let keptColumns = ["id", "mediaType", "deleted", "deletedAt", "embedded"]

  /// Clears everything Roll knows about photos that left the library before `date`: their columns above, what squish
  /// learned about their files, and the snapshot (dates, place, albums) of squishes settled before `date`. Their words,
  /// labels and vectors went when they were marked deleted. Decisions stay, and so does an open squish.
  ///
  /// Only rows with something left to clear are written, so it costs one read of the table when there is nothing to do.
  /// The file doesn't shrink, but new photos use the space. A VACUUM would shrink it, and SQLite may then renumber the
  /// rowids of a table without an INTEGER PRIMARY KEY. Returns how many photos were forgotten.
  @discardableResult
  public func forgetGonePhotos(goneBefore date: Date) async throws -> Int {
    let cutoff = date.timeIntervalSince1970
    let gone = "deleted = 1 AND deletedAt < \(cutoff)"
    let anythingLeft = Self.forgottenColumns.map { "\($0.name) IS NOT \($0.reset)" }.joined(separator: " OR ")
    let rowids = try await database.writer.read { db in
      try Int64.fetchAll(db, sql: "SELECT rowid FROM asset WHERE \(gone) AND (\(anythingLeft))")
    }
    let anyRows = !rowids.isEmpty
    let others = try await database.writer.write { db in
      let before = db.totalChangesCount
      for table in ["squishRefusal", "videoProbe"] {
        try db.execute(sql: "DELETE FROM \(table) WHERE assetId IN (SELECT id FROM asset WHERE \(gone))")
      }
      try db.execute(sql: """
        UPDATE squishJournal SET payload = NULL
        WHERE payload IS NOT NULL AND state IN ('committed', 'discarded') AND updatedAt < ?
        """, arguments: [cutoff])
      // The words' rows went long ago, but the keyword index keeps deleted words until its parts are merged. Before the
      // rows below, so a kill in between repeats it.
      if anyRows { try db.execute(sql: "INSERT INTO assetTextFts(assetTextFts) VALUES ('optimize')") }
      return db.totalChangesCount - before
    }
    var forgotten = 0
    for start in stride(from: 0, to: rowids.count, by: Self.batchSize) {
      let batch = rowids[start..<min(start + Self.batchSize, rowids.count)].map(String.init).joined(separator: ",")
      forgotten += try await database.writer.write { db in
        // Checked again: a photo may have come back since the read.
        let rows = "rowid IN (\(batch)) AND \(gone)"
        let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM asset WHERE \(rows)") ?? 0
        if count > 0 { try Self.executeUnobserved(db, Self.forgetSQL(rows)) }
        return count
      }
    }
    if anyRows || others > 0 { try await checkpoint() }
    return forgotten
  }

  /// Takes the rows out and puts them back under the same rowid with only `keptColumns` filled in. An UPDATE would do the
  /// same to the data, but SQLite doesn't merge pages after one: each fingerprint fills most of a page, and that space
  /// would never be used again.
  private static func forgetSQL(_ rows: String) -> String {
    let kept = keptColumns.joined(separator: ", ")
    return """
      CREATE TEMP TABLE forgetting AS SELECT rowid AS row, \(kept) FROM main.asset WHERE \(rows);
      DELETE FROM main.asset WHERE rowid IN (SELECT row FROM forgetting);
      INSERT INTO main.asset (rowid, \(kept), \(forgottenColumns.map(\.name).joined(separator: ", ")))
        SELECT row, \(kept), \(forgottenColumns.map(\.reset).joined(separator: ", ")) FROM forgetting;
      DROP TABLE forgetting;
      """
  }

  /// Runs `sql` past GRDB, so transaction observers don't hear of it. `RankingChanges` (and any counter like it) would
  /// take forgetting for a library change and have search and Home read everything again, when no live row changed.
  private static func executeUnobserved(_ db: Database, _ sql: String) throws {
    let code = sqlite3_exec(db.sqliteConnection, sql, nil, nil, nil)
    guard code == SQLITE_OK else { throw DatabaseError(resultCode: ResultCode(rawValue: code), message: db.lastErrorMessage, sql: sql) }
  }

  /// Moves the cleared pages from the write-ahead log into the database file, which still has the old ones. If a read is
  /// in the way, SQLite does it later by itself.
  private func checkpoint() async throws {
    try await database.writer.writeWithoutTransaction { db in
      if (try? db.checkpoint(.truncate)) == nil { _ = try? db.checkpoint(.passive) }
    }
  }
}
