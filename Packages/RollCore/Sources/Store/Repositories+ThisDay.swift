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
            d.verdict, d.applied, d.decidedAt
          FROM asset a LEFT JOIN decision d ON d.assetId = a.id AND d.swipefileId = ?
          WHERE a.created >= ? AND a.created < ? AND a.deleted = 0 AND (a.subtypes & ?) = 0
          ORDER BY a.created DESC, a.id
          """, arguments: [swipefileId, interval.lowerBound, interval.upperBound, subtypes])
        while let row = try rows.next() {
          out.append(ThisDayRow(id: row[0], created: row[1], mediaType: row[2], estBytes: row[3], isFavorite: row[4],
                                aesthetic: row[5], sensitive: row[6], verdict: row[7], applied: row[8] ?? false,
                                decidedAt: row[9]))
        }
      }
      return out
    }
  }

  /// Whether a decision was made in `swipefileId` since `time`, applied or not (the asset may be gone since).
  public func hasDecision(swipefileId: String, since time: Double) async throws -> Bool {
    try await database.writer.read { db in
      try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM decision WHERE swipefileId = ? AND decidedAt >= ?)",
                        arguments: [swipefileId, time]) ?? false
    }
  }
}
