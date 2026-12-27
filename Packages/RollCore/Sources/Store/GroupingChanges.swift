import GRDB
import Synchronization

/// A counter of committed transactions that changed anything duplicate groups are made from: an `asset` row inserted or
/// removed, an update of one of `Repositories.groupingColumns`, or a change to the copies Roll made
/// (`Repositories.journaledCopyIDs`, which are never grouped). Groups stamped with the generation read **before** their
/// SQL read are current while the generation is unchanged. Decisions, locality, words, tags, events, the `embedded` flag
/// and rolled-back transactions leave it alone.
///
/// Like SQLite, it counts an update that writes the value already stored. A twin of `RankingChanges`, kept apart
/// because ranking reads other columns. Get one from `Repositories.observeGroupingChanges()`; it observes for as long as
/// it is alive.
public final class GroupingChanges: TransactionObserver, Sendable {
  private struct State {
    var generation: UInt64 = 0
    var pending = false
  }

  private let state = Mutex(State())
  /// Table → the columns whose updates count (inserts and deletes always do). Lowercased.
  private static let inputs: [String: Set<String>] = [
    "asset": Set(Repositories.groupingColumns.map { $0.lowercased() }),
    "squishjournal": ["newassetid", "state"],
  ]

  init() {}

  /// Goes up by at least 1 after every commit that changed what grouping reads.
  public var generation: UInt64 { state.withLock { $0.generation } }

  public func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool {
    switch eventKind {
    case .insert(let table), .delete(let table):
      Self.inputs[table.lowercased()] != nil
    case .update(let table, let columns):
      Self.inputs[table.lowercased()].map { inputs in columns.contains { inputs.contains($0.lowercased()) } } ?? false
    }
  }

  public func databaseDidChange(with event: DatabaseEvent) { state.withLock { $0.pending = true } }

  public func databaseDidCommit(_ db: Database) {
    state.withLock {
      if $0.pending { $0.generation &+= 1 }
      $0.pending = false
    }
  }

  public func databaseDidRollback(_ db: Database) { state.withLock { $0.pending = false } }
}

extension Repositories {
  /// Every `asset` column a duplicate group is made from; `GroupingChanges` counts updates of exactly these, so a column
  /// `DuplicateGrouper`, `KeeperPolicy`, `AssetRecord.groupable` or `CleanupSummary.kind` starts to read must be added.
  public static let groupingColumns = [
    // Who is grouped with whom (DuplicateGrouper, `groupable`). Not `estBytes`: `CleanupSummary.make` orders the groups
    // by the sizes as they are now, so reading a file's size regroups nothing.
    "id", "deleted", "signalsDone", "mediaType", "created", "burstId", "phash", "featurePrint", "previewSide",
    // Which shot is kept (KeeperPolicy; `created` and `id` too).
    "isFavorite", "aesthetic", "pixelW", "pixelH",
  ]

  /// Starts counting the commits that change what grouping reads (see `GroupingChanges`). Observes while the returned
  /// object is alive; read its `generation` before reading rows to stamp them.
  public func observeGroupingChanges() async throws -> GroupingChanges {
    let changes = GroupingChanges()
    try await database.writer.writeWithoutTransaction { db in db.add(transactionObserver: changes) }
    return changes
  }
}
