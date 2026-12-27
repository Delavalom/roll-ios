import GRDB

/// Hidden queues that live only while their screen's review sheet is open.
public enum SheetQueues {
  public static let squishId = "__squish__"
  public static let picksId = "__picks__"
  public static let ids = [squishId, picksId]
}

extension Repositories {
  /// Photos waiting for a change that spends a free cleanup: a delete or a squish, or an album add when `albumAdds`
  /// counts those. `here` is what waits in `swipefileIds`; `elsewhere` waits only in other piles. Each photo is in one of
  /// them, like `CommitPlanner` charges it, and one already gone from the library is in neither. A sheet's own queue
  /// (`SheetQueues`) never counts elsewhere: a killed app can leave one behind, and no screen shows it.
  public func waitingCleanups(in swipefileIds: [String],
                              albumAdds: Bool) async throws -> (here: Set<String>, elsewhere: Set<String>) {
    let marks = databaseQuestionMarks(count: swipefileIds.count)
    let hidden = SheetQueues.ids.filter { !swipefileIds.contains($0) }
    return try await database.writer.read { db in
      let rows = try Row.fetchCursor(db, sql: """
        SELECT decision.assetId, MAX(decision.swipefileId IN (\(marks))) AS here
        FROM decision
        JOIN swipefile ON swipefile.id = decision.swipefileId
        JOIN asset live ON live.id = decision.assetId AND live.deleted = 0
        WHERE decision.applied = 0 AND decision.verdict != 'keep'
          AND (? OR (decision.verdict = 'action' AND swipefile."action" != 'album'))
          AND decision.swipefileId NOT IN (\(databaseQuestionMarks(count: hidden.count)))
          AND (decision.swipefileId NOT IN (?, ?) OR \(Self.notEditedSinceQueued))
        GROUP BY decision.assetId
        """, arguments: StatementArguments(swipefileIds) + [albumAdds] + StatementArguments(hidden + DuplicateQueues.ids))
      var here = Set<String>(), elsewhere = Set<String>()
      while let row = try rows.next() {
        if row["here"] { here.insert(row["assetId"]) } else { elsewhere.insert(row["assetId"]) }
      }
      return (here, elsewhere)
    }
  }
}
