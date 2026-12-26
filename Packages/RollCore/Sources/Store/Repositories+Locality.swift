import GRDB

/// Where originals are (`AssetRecord.locality`): what the locality check reads and writes.
extension Repositories {
  /// Every `asset` column but the feature print, which reads as nil.
  static let slimColumns = allColumns.map { $0 == "featurePrint" ? "NULL AS featurePrint" : $0 }.joined(separator: ", ")

  /// Rows for `ids` without their feature prints (each about 3 KB), in no particular order. Unknown ids are skipped.
  public func assetsSlim(ids: [String]) async throws -> [AssetRecord] {
    guard !ids.isEmpty else { return [] }
    return try await database.writer.read { db in
      var found: [AssetRecord] = []
      for start in stride(from: 0, to: ids.count, by: Self.batchSize) {
        let batch = Array(ids[start..<min(start + Self.batchSize, ids.count)])
        let marks = batch.map { _ in "?" }.joined(separator: ",")
        found += try AssetRecord.fetchAll(db, sql: "SELECT \(Self.slimColumns) FROM asset WHERE id IN (\(marks))",
                                          arguments: StatementArguments(batch))
      }
      return found
    }
  }

  /// Records the result of checking whether the originals of `ids` are on the device (`AssetRecord.locality`). Nothing
  /// else changes. Unknown ids are ignored. Writes only the rows that say otherwise, and returns how many did.
  @discardableResult
  public func setOriginalLocal(_ ids: [String], local: Bool) async throws -> Int {
    guard !ids.isEmpty else { return 0 }
    let column = Column("originalLocal")
    return try await database.writer.write { db in
      var changed = 0
      for start in stride(from: 0, to: ids.count, by: Self.batchSize) {
        let batch = Array(ids[start..<min(start + Self.batchSize, ids.count)])
        changed += try AssetRecord.filter(keys: batch).filter(column == nil || column != local)
          .updateAll(db, column.set(to: local))
      }
      return changed
    }
  }
}

/// The library beyond the cleanup candidates: which originals still need checking.
extension Repositories {
  /// Live assets whose original hasn't been placed yet, largest first.
  public func uncheckedOriginalIDs() async throws -> [String] {
    try await database.writer.read { db in
      try String.fetchAll(db, sql: """
        SELECT id FROM asset WHERE deleted = 0 AND originalLocal IS NULL ORDER BY estBytes DESC, id
        """)
    }
  }

  /// Live assets whose original was placed before, in no useful order.
  public func checkedOriginalIDs() async throws -> [String] {
    try await database.writer.read { db in
      try String.fetchAll(db, sql: "SELECT id FROM asset WHERE deleted = 0 AND originalLocal IS NOT NULL")
    }
  }
}
