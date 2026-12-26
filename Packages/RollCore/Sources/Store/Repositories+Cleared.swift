import Foundation
import GRDB

/// What Roll has cleared since it started counting. Kept as four running numbers next to the free quota's, because the
/// photos themselves are forgotten 30 days after they go (`Repositories+Forget`).
public struct ClearedCount: Sendable, Equatable {
  public var items = 0
  /// Estimated bytes whose originals were on this iPhone, only in iCloud, or nobody had checked.
  public var onDevice: Int64 = 0
  public var inCloud: Int64 = 0
  public var unchecked: Int64 = 0

  public init(items: Int = 0, onDevice: Int64 = 0, inCloud: Int64 = 0, unchecked: Int64 = 0) {
    self.items = items; self.onDevice = onDevice; self.inCloud = inCloud; self.unchecked = unchecked
  }
}

extension Repositories {
  private static let clearedItems = "cleared.items"
  private static let clearedOnDevice = "cleared.onDevice"
  private static let clearedInCloud = "cleared.inCloud"
  private static let clearedUnchecked = "cleared.unchecked"

  public func cleared() async throws -> ClearedCount {
    try await database.writer.read { db in
      func value(_ key: String) throws -> Int { try QuotaRecord.fetchOne(db, key: key)?.value ?? 0 }
      return ClearedCount(items: try value(Self.clearedItems), onDevice: Int64(try value(Self.clearedOnDevice)),
                          inCloud: Int64(try value(Self.clearedInCloud)), unchecked: Int64(try value(Self.clearedUnchecked)))
    }
  }

  /// Adds assets that were just deleted, inside the transaction that records it. `saved` replaces an asset's own size
  /// where less than that is gained: a squish leaves its smaller copy.
  static func addCleared(_ db: Database, ids: [String], saved: [String: Int64]) throws {
    var add = ClearedCount()
    for start in stride(from: 0, to: ids.count, by: batchSize) {
      let batch = Array(ids[start..<min(start + batchSize, ids.count)])
      for asset in try AssetRecord.filter(keys: batch).fetchAll(db) {
        let bytes = max(0, saved[asset.id] ?? asset.estBytes)
        add.items += 1
        switch asset.locality {
        case .onDevice: add.onDevice += bytes
        case .iCloud: add.inCloud += bytes
        case .unknown: add.unchecked += bytes
        }
      }
    }
    let changes = [(clearedItems, add.items), (clearedOnDevice, Int(add.onDevice)), (clearedInCloud, Int(add.inCloud)),
                   (clearedUnchecked, Int(add.unchecked))]
    for (key, amount) in changes where amount > 0 {
      let stored = try QuotaRecord.fetchOne(db, key: key)?.value ?? 0
      try QuotaRecord(key: key, value: stored + amount).save(db)
    }
  }
}
