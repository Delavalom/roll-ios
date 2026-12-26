import Foundation
import Store
import Synchronization
import Testing
@testable import Indexer

/// Where `docs/data-rules/deleted-photos.md` happens: at the end of a full sync.
struct ForgetOnSyncTests {
  static let gone = FakeLibrary.id(3)

  /// Ten analysed and embedded photos; `gone` left the library `days` ago, as an earlier sync recorded it.
  private func world(goneFor days: Double, stillGone: Bool = true, _ body: (Harness) async throws -> Void) async throws {
    try await Harness.with(count: 10) { h in
      let first = try h.indexer()
      try await first.sync()
      try await first.run()
      try await h.repo.markDeleted([Self.gone], at: Date(timeIntervalSinceNow: -days * 86_400))
      if stillGone { h.library.state.withLock { $0.assets.removeAll { $0.id == Self.gone } } }
      h.log.clear()
      try await body(h)
    }
  }

  @Test func theLaunchSyncForgetsAPhotoGoneForOver30Days() async throws {
    try await world(goneFor: 31) { h in
      let live = try await h.repo.liveAssets()
      let report = try await h.indexer().sync()
      let row = try #require(try await h.repo.asset(id: Self.gone))
      #expect(row.deleted && !row.signalsDone && row.featurePrint == nil && row.phash == nil && row.created == nil)
      #expect(!row.embedded, "its vector went first")
      #expect(await h.store.vector(for: Self.gone) == nil)
      #expect(try await h.repo.liveAssets() == live)
      #expect(report.deleted == 0, "it isn't reported as a change")
    }
  }

  @Test func itKeepsAPhotoGoneForLess() async throws {
    try await world(goneFor: 29) { h in
      try await h.indexer().sync()
      let row = try #require(try await h.repo.asset(id: Self.gone))
      #expect(row.deleted && row.signalsDone && row.phash != nil && row.created != nil)
    }
  }

  /// Marked deleted 40 days ago (limited access, say) and back before this launch: nothing to analyse again.
  @Test func aPhotoBackBeforeTheSyncKeepsItsAnalysis() async throws {
    try await world(goneFor: 40, stillGone: false) { h in
      let before = try #require(try await h.repo.asset(id: Self.gone))
      try await h.indexer().sync()
      let row = try #require(try await h.repo.asset(id: Self.gone))
      #expect(!row.deleted && row.signalsDone && row.phash == before.phash)
    }
  }

  @Test func onlyOnceADay() async throws {
    try await world(goneFor: 31) { h in
      let calls = Mutex(0)
      var repo = h.recordingRepo
      repo.onForget = { calls.withLock { $0 += 1 } }
      let indexer = try h.indexer(repo: repo)
      for _ in 0..<3 { try await indexer.sync() }
      #expect(calls.withLock { $0 } == 1)
    }
  }

  @Test func aFailureLeavesTheSyncAloneAndIsTriedAgain() async throws {
    try await world(goneFor: 31) { h in
      let calls = Mutex(0)
      var repo = h.recordingRepo
      repo.onForget = {
        calls.withLock { $0 += 1 }
        throw CocoaError(.fileWriteOutOfSpace)
      }
      let indexer = try h.indexer(repo: repo)
      try await indexer.sync()
      try await indexer.sync()
      #expect(calls.withLock { $0 } == 2)
    }
  }
}
