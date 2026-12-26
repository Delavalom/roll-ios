import GRDB

/// The two hidden swipefiles Duplicates and Similar shots queue their deletes under.
public enum DuplicateQueues {
  public static let duplicatesId = "__duplicates__"
  public static let similarShotsId = "__similar__"
  public static let ids = [duplicatesId, similarShotsId]

  /// A group as its queue sees it.
  public struct Group: Sendable, Equatable {
    /// The queue of the group's kind.
    public var swipefileId: String
    public var members: [String]
    /// The shot that stays if every member turns out to be queued.
    public var keeper: String

    public init(swipefileId: String, members: [String], keeper: String) {
      self.swipefileId = swipefileId; self.members = members; self.keeper = keeper
    }
  }
}

/// A delete queued from Duplicates or Similar shots holds only while its photo is a copy of something (rule:
/// `docs/data-rules/home-regroup.md`). Only decisions not applied yet, in the two duplicate queues, are ever taken off.
extension Repositories {
  /// Takes off every queued delete whose photo is in no group of its queue's kind, and the keeper of a group that is
  /// queued whole (its kept shot was edited, say), so one always stays. Photos already gone from the library keep
  /// theirs: a commit is settling them. Returns how many went.
  ///
  /// `groups` must be every group in the library, made at generation `madeAt` of `changes`: when anything they're made
  /// from changed since, nothing is taken off (checked inside the transaction, so no change can slip in between).
  @discardableResult
  public func unqueueDuplicates(notIn groups: [DuplicateQueues.Group], madeAt generation: UInt64,
                                of changes: GroupingChanges) async throws -> Int {
    guard try await database.writer.read({ db in try !Self.liveDuplicateQueue(db).isEmpty }) else { return 0 }
    return try await database.writer.write { db in
      guard changes.generation == generation else { return 0 }
      let queued = try Self.liveDuplicateQueue(db)
      var off = queued
      for group in groups {
        let keys = group.members.map { DecisionKey(swipefileId: group.swipefileId, assetId: $0) }
        off.subtract(keys)
        if queued.isSuperset(of: keys) {
          off.insert(DecisionKey(swipefileId: group.swipefileId, assetId: group.keeper))
        }
      }
      for key in off { _ = try Self.deleteUnapplied(db, key.swipefileId, key.assetId) }
      return off.count
    }
  }

  private static func liveDuplicateQueue(_ db: Database) throws -> Set<DecisionKey> {
    let rows = try Row.fetchAll(db, sql: """
      SELECT d.swipefileId, d.assetId FROM decision d JOIN asset a ON a.id = d.assetId
      WHERE d.swipefileId IN (?, ?) AND d.applied = 0 AND d.verdict != 'keep' AND a.deleted = 0
      """, arguments: StatementArguments(DuplicateQueues.ids))
    return Set(rows.map { DecisionKey(swipefileId: $0["swipefileId"], assetId: $0["assetId"]) })
  }

  /// For `queued(for:)`: an edited photo isn't in a duplicate queue from the moment it's reset, before any regroup.
  static let notEditedSinceQueued = """
    NOT EXISTS (SELECT 1 FROM asset a WHERE a.id = decision.assetId AND a.deleted = 0 AND a.signalsDone = 0)
    """

  /// An edited photo's new signals are about to land: its queued duplicate deletes were about the old picture. Taken
  /// off here, or it would be back in the queue between its analysis and the next regroup. A photo analysed again
  /// without an edit (`signalsDone` still 1) keeps its decisions.
  static func unqueueEditedDuplicate(_ db: Database, id: String) throws {
    let statement = try db.cachedStatement(sql: """
      DELETE FROM decision WHERE swipefileId IN (?, ?) AND assetId = ? AND applied = 0
        AND EXISTS (SELECT 1 FROM asset WHERE id = ? AND deleted = 0 AND signalsDone = 0)
      """)
    try statement.execute(arguments: StatementArguments(DuplicateQueues.ids + [id, id]))
  }
}
