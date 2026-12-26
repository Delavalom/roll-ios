import Foundation
import Library
import Store

/// Which photos were edited, and when in this process, so a result computed from the old pixels never lands after the
/// reset. The new edit date is already stored by then: no later sync would notice.
struct EditClock {
  private(set) var now = 0
  private var edited: [String: Int] = [:]

  mutating func mark(_ ids: [String]) {
    now += 1
    for id in ids { edited[id] = now }
  }

  /// Whether `id` was edited after `time`: anything read or computed for it at `time` shows the old pixels.
  func isStale(_ id: String, since time: Int) -> Bool { edited[id].map { $0 > time } ?? false }
}

extension Indexer {
  /// The library upsert, in line with the other writes: earlier ones land first, so the reset undoes what they stored
  /// for an edited photo, and later ones drop their stale results (`current(_:)`). Flags first (the upsert resets them),
  /// then the vectors, also for the batches that landed when a later one fails. Without any store, the next open's
  /// reconcile removes the vectors (no live row flags them any more).
  func upsertLibrary(_ records: [AssetRecord], contentChanged: Set<String>) async throws {
    let previous = lastWrite
    let repo = repo
    let task = Task<Void, Error> {
      _ = await previous?.result
      var edited: [String] = []
      let upsert: Result<Void, Error>
      do {
        for start in stride(from: 0, to: records.count, by: Self.upsertBatch) {
          let batch = Array(records[start..<min(start + Self.upsertBatch, records.count)])
          let reset = try await repo.upsertAssets(batch, contentChanged: contentChanged)
          guard !reset.isEmpty else { continue }
          self.markEdited(reset)
          edited += reset
        }
        upsert = .success(())
      } catch {
        upsert = .failure(error)
      }
      if !edited.isEmpty, let sink = self.purgeSink {
        try await sink.remove(ids: edited)
        try await sink.save()
      }
      try upsert.get()
    }
    // Later writes wait for this one but don't fail with it (their data has nothing to do with a failed sync). An
    // earlier write's failure still reaches them, as it would without a sync in between.
    let tail = Task<Void, Error> {
      _ = await task.result
      try await previous?.value
    }
    lastWrite = tail
    let result = await task.result
    if case .failure = await tail.result, lastWrite == tail { lastWrite = nil }
    try result.get()
  }

  /// Rows per `upsertAssets` call: one transaction each, so what a failed sync did store is known.
  static let upsertBatch = 500

  func markEdited(_ ids: [String]) {
    edits.mark(ids)
    dropBuffered(ids: Set(ids))
    for id in ids { failedUpgrades[id] = nil }  // those attempts were for the old picture
  }

  /// `batch` without results for photos edited since it was put together.
  func current(_ batch: WriteBatch) -> WriteBatch {
    let time = batch.time
    var batch = batch
    batch.signals.removeAll { edits.isStale($0.id, since: time) }
    batch.failures.removeAll { edits.isStale($0, since: time) }
    batch.vectors?.items.removeAll { edits.isStale($0.id, since: time) }
    return batch
  }
}
