import GRDB

extension Repositories {
  /// Photos waiting for a change that spends a free cleanup: a delete or a squish, or an album add when `albumAdds`
  /// counts those. `here` is what waits in `swipefileIds`; `elsewhere` waits only in other piles. Each photo counts
  /// once, like `CommitPlanner` charges it, and one already gone from the library doesn't count.
  public func waitingCleanups(in swipefileIds: [String], albumAdds: Bool) async throws -> (here: Int, elsewhere: Int) {
    let marks = databaseQuestionMarks(count: swipefileIds.count)
    return try await database.writer.read { db in
      let row = try Row.fetchOne(db, sql: """
        SELECT COUNT(*) AS everywhere, COALESCE(SUM(here), 0) AS here FROM (
          SELECT MAX(decision.swipefileId IN (\(marks))) AS here
          FROM decision
          JOIN swipefile ON swipefile.id = decision.swipefileId
          JOIN asset live ON live.id = decision.assetId AND live.deleted = 0
          WHERE decision.applied = 0 AND decision.verdict != 'keep'
            AND (? OR (decision.verdict = 'action' AND swipefile."action" != 'album'))
            AND (decision.swipefileId NOT IN (?, ?) OR \(Self.notEditedSinceQueued))
          GROUP BY decision.assetId
        )
        """, arguments: StatementArguments(swipefileIds) + [albumAdds] + StatementArguments(DuplicateQueues.ids))
      let here: Int = row?["here"] ?? 0
      let everywhere: Int = row?["everywhere"] ?? 0
      return (here, everywhere - here)
    }
  }
}
