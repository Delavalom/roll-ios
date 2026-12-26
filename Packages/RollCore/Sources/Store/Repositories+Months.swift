import Foundation
import GRDB

/// A live photo or video as "Month by month" counts it.
public struct MonthRow: Sendable, Equatable {
  public var created: Double
  /// Still to go through.
  public var left: Bool
  /// Decided in the months pile itself.
  public var decided: Bool
}

/// One of a month's photos or videos, with what its swipe card needs.
public struct MonthAsset: Sendable, Equatable, Identifiable {
  public var id: String
  public var created: Double
  public var mediaType: Int
  public var estBytes: Int64
}

/// Reads used by `Overview.Months`.
extension Repositories {
  private static let isDecided = """
    EXISTS (SELECT 1 FROM decision d WHERE d.swipefileId = ?1 AND d.assetId = a.id
            AND NOT (d.verdict = 'action' AND d.applied = 1))
    """

  /// An asset is still to go through unless it was decided in the months pile (`?1`) or is queued to be deleted from any
  /// other. A delete that was applied doesn't count: the photo is back from Recently Deleted.
  private static let isLeft = """
    NOT \(isDecided)
    AND a.id NOT IN (SELECT q.assetId FROM decision q JOIN swipefile s ON s.id = q.swipefileId
                     WHERE q.verdict = 'action' AND q.applied = 0 AND s.action = 'delete')
    """

  /// Anything iOS flagged as sensitive stays out: these piles open without the Private pile's lock.
  private static let isShown = "a.deleted = 0 AND a.created IS NOT NULL AND (a.sensitive IS NULL OR a.sensitive = 0)"

  /// Every live asset with a date, newest first.
  public func monthRows(swipefileId: String) async throws -> [MonthRow] {
    try await database.writer.read { db in
      var out: [MonthRow] = []
      let rows = try Row.fetchCursor(db, sql: """
        SELECT a.created, (\(Self.isLeft)), \(Self.isDecided) FROM asset a WHERE \(Self.isShown) ORDER BY a.created DESC
        """, arguments: [swipefileId])
      while let row = try rows.next() { out.append(MonthRow(created: row[0], left: row[1], decided: row[2])) }
      return out
    }
  }

  /// The assets still to go through that were taken in `interval` (seconds since 1970, end excluded), newest first.
  public func monthAssets(in interval: Range<Double>, swipefileId: String) async throws -> [MonthAsset] {
    try await database.writer.read { db in
      try Row.fetchAll(db, sql: """
        SELECT a.id, a.created, a.mediaType, a.estBytes FROM asset a
        WHERE a.created >= ?2 AND a.created < ?3 AND \(Self.isShown) AND \(Self.isLeft)
        ORDER BY a.created DESC, a.id
        """, arguments: [swipefileId, interval.lowerBound, interval.upperBound])
        .map { MonthAsset(id: $0[0], created: $0[1], mediaType: $0[2], estBytes: $0[3]) }
    }
  }
}
