import Foundation
import GRDB

/// A live photo or video with what "On this day" needs to list it and pick a picture.
public struct ThisDayRow: Sendable, Equatable, Identifiable {
  public var id: String
  public var created: Double
  public var mediaType: Int
  public var estBytes: Int64
  public var isFavorite: Bool
  public var aesthetic: Double?
  public var sensitive: Bool?
  /// The library's modification date: an edit changes it.
  public var modified: Double?
  /// Its decision in the swipefile asked about, if any.
  public var verdict: Verdict?
  public var applied: Bool
  public var decidedAt: Double?
}

/// Reads used by `Overview.OnThisDay`.
extension Repositories {
  /// When the oldest live asset was taken (nil for an empty library).
  public func oldestCreated() async throws -> Double? {
    try await database.writer.read { db in
      try Double.fetchOne(db, sql: "SELECT created FROM asset WHERE deleted = 0 AND created IS NOT NULL ORDER BY created LIMIT 1")
    }
  }

  /// The live assets taken in any of `intervals` (seconds since 1970, end excluded), without the ones whose subtypes
  /// include any of `excluding`, newest first, each with its decision in `swipefileId`. One range read of the
  /// `asset_created` index per interval.
  public func thisDayRows(in intervals: [Range<Double>], excluding subtypes: Int, swipefileId: String) async throws -> [ThisDayRow] {
    try await database.writer.read { db in
      var out: [ThisDayRow] = []
      for interval in intervals {
        let rows = try Row.fetchCursor(db, sql: """
          SELECT a.id, a.created, a.mediaType, a.estBytes, a.isFavorite, a.aesthetic, a.sensitive,
            a.modified, d.verdict, d.applied, d.decidedAt
          FROM asset a LEFT JOIN decision d ON d.assetId = a.id AND d.swipefileId = ?
          WHERE a.created >= ? AND a.created < ? AND a.deleted = 0 AND (a.subtypes & ?) = 0
          ORDER BY a.created DESC, a.id
          """, arguments: [swipefileId, interval.lowerBound, interval.upperBound, subtypes])
        while let row = try rows.next() {
          out.append(ThisDayRow(id: row[0], created: row[1], mediaType: row[2], estBytes: row[3], isFavorite: row[4],
                                aesthetic: row[5], sensitive: row[6], modified: row[7], verdict: row[8],
                                applied: row[9] ?? false, decidedAt: row[10]))
        }
      }
      return out
    }
  }

  /// When each asset decided in `swipefileId` since `time` was taken, applied or not, deleted since or not.
  public func createdOfDecided(swipefileId: String, since time: Double) async throws -> [Double] {
    try await database.writer.read { db in
      try Double.fetchAll(db, sql: """
        SELECT a.created FROM decision d JOIN asset a ON a.id = d.assetId
        WHERE d.swipefileId = ? AND d.decidedAt >= ? AND a.created IS NOT NULL
        """, arguments: [swipefileId, time])
    }
  }
}
