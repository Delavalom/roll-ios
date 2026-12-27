import Foundation
import GRDB

/// Library sync's write (rule: `docs/data-rules/launch-sync.md`): only rows that differ, and the metadata and the
/// "analyse again" reset of an edited photo in one transaction, so a kill in between can't lose the edit.
extension Repositories {
  /// What the previous sync stored about a photo's content, read before the upsert overwrites it.
  struct ContentState {
    var pixelW: Int?
    var pixelH: Int?
    var modified: Double?
    var edited: Double?
    /// The older of the stored reads of the photo's words and labels, for rows without an edit date only (`edited` nil).
    /// Each table keeps its latest read, so one repeated after an edit hides that edit.
    var olderRead: Double?

    /// Whether the pixels changed between this state and `new`: another edit date (an edit, a new edit of an edited
    /// photo, a revert) or another pixel size. `modified` alone says nothing: a favourite or an iCloud pass over the
    /// library moves it too.
    ///
    /// A row from before v13 doesn't know its edit date. Edited after its stored words or labels were read, those (and the
    /// analysis, which came before them) are the old picture's: that repairs edits an earlier version missed. Otherwise
    /// it counts as analysed as of its `modified`, so only an edit later than that is one. Either way the date is
    /// stored now, so this is decided once.
    func isEdited(in new: AssetRecord) -> Bool {
      if let pixelW, let pixelH, let newW = new.pixelW, let newH = new.pixelH, min(pixelW, pixelH, newW, newH) > 0,
         pixelW != newW || pixelH != newH { return true }
      guard let now = new.edited else { return false }
      if let edited { return now != edited }
      if let olderRead, now > olderRead { return true }
      guard let modified else { return false }
      return new.modified != modified && now > modified
    }
  }

  /// `uti` and `edited` can arrive unknown: `PhotoLibrary.fetchAll()` returns `uti: nil` (resource lookups are slow).
  /// A nil must not erase what was stored earlier. Everything else takes the library's current value.
  /// A size read from the file outlives every sync (`Repositories+FileSize`).
  private static func incoming(_ column: String) -> String {
    if column == "estBytes" { return incomingSize }
    return ["uti", "edited"].contains(column) ? "COALESCE(excluded.\(column), asset.\(column))" : "excluded.\(column)"
  }

  private static let upsertSQL = """
    INSERT INTO asset (\(allColumns.joined(separator: ", ")))
    VALUES (\(allColumns.map { ":" + $0 }.joined(separator: ", ")))
    ON CONFLICT(id) DO UPDATE SET \(libraryColumns.map { "\($0) = \(incoming($0))" }.joined(separator: ", ")),
      deleted = 0, deletedAt = NULL
    WHERE asset.deleted != 0 OR \(libraryColumns.map { "asset.\($0) IS NOT \(incoming($0))" }.joined(separator: " OR "))
    """

  /// Idempotent: inserts new assets as given; for assets already stored, overwrites only the library-owned metadata (a
  /// nil `uti` or `edited` keeps the stored one) and clears `deleted`, so computed signals and the `embedded` flag
  /// survive a re-sync. A row that already matches isn't written at all.
  ///
  /// Stored assets whose content changed (`ContentState.isEdited`, or listed in `contentChanged` because PhotoKit said
  /// so) are reset to be analysed again. Returns their ids: the caller removes their vectors afterwards. Runs in
  /// batches of 500, one transaction each.
  @discardableResult
  public func upsertAssets(_ records: [AssetRecord], contentChanged: Set<String> = []) async throws -> [String] {
    var edited: [String] = []
    for start in stride(from: 0, to: records.count, by: Self.batchSize) {
      let batch = Array(records[start..<min(start + Self.batchSize, records.count)])
      edited += try await database.writer.write { db in
        let stored = try Self.contentStates(db, ids: batch.map(\.id))
        let statement = try db.cachedStatement(sql: Self.upsertSQL)
        for record in batch { try statement.execute(arguments: StatementArguments(record.databaseDictionary)) }
        try db.execute(sql: Self.sizeCopiesSQL)
        let changed = batch.filter { record in
          stored[record.id].map { contentChanged.contains(record.id) || $0.isEdited(in: record) } ?? false
        }.map(\.id)
        try Self.resetForContentChange(db, ids: changed)
        return changed
      }
    }
    return edited
  }

  private static func contentStates(_ db: Database, ids: [String]) throws -> [String: ContentState] {
    let marks = ids.map { _ in "?" }.joined(separator: ",")
    let rows = try Row.fetchCursor(db, sql: """
      SELECT id, pixelW, pixelH, modified, edited, CASE WHEN edited IS NULL THEN (
        SELECT MIN(readAt) FROM (SELECT readAt FROM assetTagRead WHERE assetId = asset.id
                                 UNION ALL SELECT readAt FROM assetText WHERE assetId = asset.id)) END AS olderRead
      FROM asset WHERE id IN (\(marks))
      """, arguments: StatementArguments(ids))
    var states: [String: ContentState] = [:]
    while let row = try rows.next() {
      states[row["id"]] = ContentState(pixelW: row["pixelW"], pixelH: row["pixelH"], modified: row["modified"],
                                       edited: row["edited"], olderRead: row["olderRead"])
    }
    return states
  }

  /// The pixels changed (an edit, or a revert): clears `signalsDone`, `embedded`, `cloudOnly` and `attempts` so the
  /// asset is indexed again. The old signal values stay until new ones are committed. Returns how many rows changed.
  @discardableResult
  static func resetForContentChange(_ db: Database, ids: [String]) throws -> Int {
    guard !ids.isEmpty else { return 0 }
    return try AssetRecord.filter(keys: ids).updateAll(
      db, Column("signalsDone").set(to: false), Column("embedded").set(to: false),
      Column("cloudOnly").set(to: false), Column("attempts").set(to: 0))
  }

  /// The reset alone, for tests: the app resets through `upsertAssets`, with the metadata.
  @discardableResult
  func resetForContentChange(ids: [String]) async throws -> Int {
    try await database.writer.write { db in try Self.resetForContentChange(db, ids: ids) }
  }
}
