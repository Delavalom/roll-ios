import Foundation
import GRDB

/// One size per photo and video (rule: `docs/data-rules/one-size.md`): every screen, plan and total reads
/// `asset.estBytes`. It is a guess from the picture's dimensions and type (`SizeEstimator`) until Roll has read the
/// file, and from then on the size read, which `asset.fileBytes` (v14) also holds so the next sync can't put the guess
/// back. An asset keeps its original file for life, also when it's edited, so a size once read stays right.
extension Repositories {
  /// What sync stores as an asset's size: the library only ever brings a guess.
  static let incomingSize = "COALESCE(asset.fileBytes, excluded.estBytes)"

  /// Stores the size read from an asset's original file. Returns whether that was news. Unknown, deleted and empty ones
  /// are ignored.
  @discardableResult
  public func recordFileBytes(assetId: String, bytes: Int64) async throws -> Bool {
    try await database.writer.write { db in
      try Self.setFileBytes(db, id: assetId, bytes: bytes)
      return db.changesCount > 0
    }
  }

  static func setFileBytes(_ db: Database, id: String, bytes: Int64) throws {
    try db.execute(sql: """
      UPDATE asset SET fileBytes = ?1, estBytes = ?1
      WHERE id = ?2 AND deleted = 0 AND ?1 > 0 AND (fileBytes IS NOT ?1 OR estBytes != ?1)
      """, arguments: [bytes, id])
  }

  /// A squished copy is a file Roll wrote: its size is in the journal before the copy is in the library.
  static let sizeCopiesSQL = """
    UPDATE asset SET fileBytes = j.newBytes, estBytes = j.newBytes FROM squishJournal j
    WHERE asset.id = j.newAssetID AND j.state != 'discarded' AND j.newBytes > 0 AND asset.deleted = 0
      AND asset.fileBytes IS NOT j.newBytes
    """

  /// Videos on this iPhone sized above `bytes` by a guess, largest first.
  public func guessedVideoIDs(over bytes: Int64) async throws -> [String] {
    try await database.writer.read { db in
      try String.fetchAll(db, sql: """
        SELECT id FROM asset WHERE deleted = 0 AND mediaType = 2 AND originalLocal = 1 AND fileBytes IS NULL
          AND estBytes > ? ORDER BY estBytes DESC, id
        """, arguments: [bytes])
    }
  }
}
