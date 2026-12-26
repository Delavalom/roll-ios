import Foundation
import Library
import Store
import Synchronization
import Testing
@testable import Indexer

/// The other half of `docs/data-rules/launch-sync.md`: once an edit has reset a photo, nothing computed from its old
/// pixels may land. The new edit date is stored by then, so no later sync would notice.
struct LaunchSyncRaceTests {
  static let id = FakeLibrary.id(3)

  static func edit(_ h: Harness) {
    LaunchSyncTests.change(h, id) { $0.modified = ($0.modified ?? 0) + 1; $0.edited = ($0.edited ?? 0) + 1 }
  }

  /// The edited photo is pending, without a vector, and one more run settles it.
  static func expectAnalysedAgain(_ h: Harness, _ indexer: Indexer) async throws {
    let row = try #require(try await h.repo.asset(id: id))
    #expect(!row.signalsDone && !row.embedded, "nothing from the old pixels landed")
    #expect(await h.store.vector(for: id) == nil)
    #expect(try await indexer.run().processed == 1)
    try await indexer.flush()
    #expect(try await h.count("signalsDone = 1 AND embedded = 1") == 10)
    #expect(try await h.store.reconcileReport() == ReconcileReport(clearedFlags: 0, removedVectors: 0))
  }

  /// Photos 0...7 load together: photo 3's old image is already in memory when the sync resets it.
  @Test(arguments: [1, 4])
  func anImageLoadedBeforeTheEditIsDiscarded(atExtract n: Int) async throws {
    try await Harness.with(count: 10) { h in
      let indexer = try h.indexer()
      try await indexer.sync()
      h.signals.onExtractAsync.withLock {
        $0 = { call in
          guard call == n else { return }
          Self.edit(h)
          _ = try? await indexer.sync()
        }
      }
      try await indexer.run()
      try await Self.expectAnalysedAgain(h, indexer)
    }
  }

  @Test func aWriteStillLandingWhenTheEditArrivesIsUndone() async throws {
    try await Harness.with(count: 10) { h in
      let sink = ControlledSink(base: h.store, log: h.log)
      let indexer = try h.indexer(vectors: sink)
      try await indexer.sync()
      sink.gateOpen.withLock { $0 = false }
      async let run = indexer.run()
      try await Harness.waitUntil { sink.saveEntered.withLock { $0 } }  // signals in, vectors not flagged yet
      Self.edit(h)
      async let sync = indexer.sync()
      try await Task.sleep(for: .milliseconds(30))
      sink.gateOpen.withLock { $0 = true }
      _ = try await (run, sync)
      try await Self.expectAnalysedAgain(h, indexer)
    }
  }

  /// A flush that takes the buffers between the reset's commit and the moment the Indexer hears about it.
  @Test func aFlushQueuedBehindTheResetDropsTheOldVector() async throws {
    try await Harness.with(count: 10) { h in
      let box = Mutex<Indexer?>(nil)
      let armed = Mutex(false)
      var repo = h.recordingRepo
      repo.afterUpsert = {
        guard armed.withLock({ $0 }), let indexer = box.withLock({ $0 }) else { return }
        Task { try await indexer.flush() }
        try await Harness.waitUntil { await indexer.vectorBuffer == nil }
      }
      var config = Harness.testConfig
      config.minimumSaveInterval = .seconds(3600)
      let indexer = try h.indexer(config: config, repo: repo)
      box.withLock { $0 = indexer }
      try await indexer.sync()
      try await indexer.flush()
      await indexer.debounceSaves()
      try await indexer.run()
      #expect(await indexer.vectorBuffer?.items.count == 10)
      Self.edit(h)
      armed.withLock { $0 = true }
      try await indexer.sync()
      armed.withLock { $0 = false }
      await indexer.waitUntilIdle()
      #expect(try await h.count("embedded = 1") == 9)
      try await Self.expectAnalysedAgain(h, indexer)
    }
  }

  /// A failed load from before the edit doesn't use up one of the new picture's attempts.
  @Test func aFailedLoadFromBeforeTheEditIsForgotten() async throws {
    try await Harness.with(count: 10) { h in
      h.library.set(.failedOnce, for: [Self.id])
      let indexer = try h.indexer()
      try await indexer.sync()
      h.signals.onExtractAsync.withLock {
        $0 = { call in
          guard call == 5 else { return }  // photo 3's failure is buffered
          Self.edit(h)
          _ = try? await indexer.sync()
        }
      }
      try await indexer.run()
      #expect(try await h.repo.asset(id: Self.id)?.attempts == 0)
    }
  }

  /// A sync that fails says so to its caller, not to the indexing run whose write comes next.
  @Test func aFailedSyncDoesNotFailTheRunBesideIt() async throws {
    try await Harness.with(count: 10) { h in
      let failing = Mutex(false)
      var repo = h.recordingRepo
      repo.afterUpsert = { if failing.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) } }
      let indexer = try h.indexer(repo: repo)
      try await indexer.sync()
      let entered = Mutex(false)
      h.signals.onExtractAsync.withLock {
        $0 = { call in
          guard call == 5 else { return }
          failing.withLock { $0 = true }
          await #expect(throws: CocoaError.self) { try await indexer.sync() }
          entered.withLock { $0 = true }
        }
      }
      #expect(try await indexer.run().processed == 10)
      #expect(entered.withLock { $0 })
      #expect(try await h.count("signalsDone = 1 AND embedded = 1") == 10)
    }
  }

  /// The other way round: a write that failed before a sync still reaches the flush after it, which would otherwise
  /// report results as saved that are back in memory.
  @Test func aFailedWriteIsNotHiddenByTheSyncQueuedBehindIt() async throws {
    try await Harness.with(count: 10) { h in
      let sink = ControlledSink(base: h.store, log: h.log)
      let indexer = try h.indexer(vectors: sink)
      try await indexer.sync()
      sink.gateOpen.withLock { $0 = false }
      sink.failSaves.withLock { $0 = 1 }
      let run = Task { try await indexer.run() }
      try await Harness.waitUntil { sink.saveEntered.withLock { $0 } }
      let write = await indexer.lastWrite
      let sync = Task { try await indexer.sync() }
      try await Harness.waitUntil { await indexer.lastWrite != write }
      let flush = Task { try await indexer.flush() }
      try await Task.sleep(for: .milliseconds(20))
      sink.gateOpen.withLock { $0 = true }
      await #expect(throws: CocoaError.self) { try await flush.value }
      _ = try await sync.value
      _ = await run.result
      await indexer.waitUntilIdle()
      try await indexer.flush()
      #expect(try await h.count("signalsDone = 1 AND embedded = 1") == 10, "and nothing was lost")
    }
  }

  /// The sync fails after a batch landed: that batch's edited photos still lose their old vectors.
  @Test func aSyncThatFailsPartwayStillPurgesWhatItReset() async throws {
    try await Harness.with(count: Indexer.upsertBatch + 10, videoEvery: nil) { h in
      let first = try h.indexer()
      try await first.sync()
      try await first.run()
      let calls = Mutex(0)
      var repo = h.recordingRepo
      repo.afterUpsert = {
        if calls.withLock({ $0 += 1; return $0 }) == 2 { throw CocoaError(.fileWriteOutOfSpace) }
      }
      let relaunched = try h.indexer(repo: repo)
      Self.edit(h)
      await #expect(throws: CocoaError.self) { try await relaunched.sync() }
      #expect(await h.store.vector(for: Self.id) == nil)
      #expect(try await relaunched.pendingCount() == 1)
      try await relaunched.sync()
      #expect(try await relaunched.run().processed == 1)
    }
  }
}

extension Indexer {
  /// As if vectors had just been saved, so the next small run keeps its own buffered.
  func debounceSaves() { lastSave = .now }
}
