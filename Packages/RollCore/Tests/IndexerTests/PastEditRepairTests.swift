import Foundation
import GRDB
import Library
import Store
import Testing
@testable import Indexer

/// Edits made before v13, while Roll was closed (`docs/data-rules/launch-sync.md`): the first sync that learns a
/// photo's edit date compares it with when Roll last read the photo's words and labels, the older of the two. Edited after that, they are certainly
/// the old picture's, so the photo is reset, once.
struct PastEditRepairTests {
  static let id = FakeLibrary.id(3)

  /// Ten analysed photos as an older version left them: the edit (at 1,999) already in `modified`, no edit date stored.
  /// `reads`: when photo 3's labels and words were read, nil for never.
  static func upgraded(tagsRead: Double?, wordsRead: Double?, _ body: (Harness, Indexer) async throws -> Void)
    async throws {
    try await LaunchSyncTests.analysed { h in
      LaunchSyncTests.change(h, id) { $0.modified = 2_000; $0.edited = 1_999 }
      if tagsRead != nil {
        try await h.repo.commitTags([TagFields(id: id, labels: [TagLabel(label: "dog", confidence: 0.9)], revision: "r",
                                               side: 360)])
      }
      if wordsRead != nil { try await h.repo.commitText([TextFields(id: id, text: "old words", revision: "r", side: 960)]) }
      try await h.db.writer.write { db in
        try db.execute(sql: "UPDATE asset SET edited = NULL")
        try db.execute(sql: "UPDATE asset SET modified = 2000 WHERE id = ?", arguments: [id])
        try db.execute(sql: "UPDATE assetTagRead SET readAt = ?", arguments: [tagsRead ?? 0])
        try db.execute(sql: "UPDATE assetText SET readAt = ?", arguments: [wordsRead ?? 0])
      }
      try await body(h, try h.indexer())
    }
  }

  /// Read before the edit: labels, words, both, or only the older of the two.
  @Test(arguments: [(1_500, nil), (nil, 1_500), (1_500, 1_600), (1_500, 2_500), (2_500, 1_500)] as [(Double?, Double?)])
  func editedAfterItWasReadIsResetOnce(tagsRead: Double?, wordsRead: Double?) async throws {
    try await Self.upgraded(tagsRead: tagsRead, wordsRead: wordsRead) { h, indexer in
      try await indexer.sync()
      #expect(try await indexer.pendingCount() == 1, "that photo and no other")
      let row = try #require(try await h.repo.asset(id: Self.id))
      #expect(!row.signalsDone && !row.embedded && row.edited == 1_999)
      #expect(await h.store.vector(for: Self.id) == nil)
      #expect(try await h.repo.tagLabels(minConfidence: 0).isEmpty)
      #expect(try await h.repo.text(assetId: Self.id) == nil)

      // Once: not on the next sync, even with a read row that is older than the edit again.
      try await indexer.run()
      try await h.repo.commitTags([TagFields(id: Self.id, labels: [], revision: "r", side: 360)])
      try await h.db.writer.write { try $0.execute(sql: "UPDATE assetTagRead SET readAt = 1500") }
      #expect(try await LaunchSyncTests.rowsWritten(h) { try await indexer.sync() } == 0)
      #expect(try await indexer.pendingCount() == 0)
    }
  }

  /// Read after the edit, or never read: as analysed as of `modified`, like any other row from before v13.
  @Test(arguments: [(2_500, nil), (nil, 2_500), (2_500, 2_600), (1_999, nil), (nil, nil)] as [(Double?, Double?)])
  func editedBeforeItWasReadOrNeverReadIsLeftAlone(tagsRead: Double?, wordsRead: Double?) async throws {
    try await Self.upgraded(tagsRead: tagsRead, wordsRead: wordsRead) { h, indexer in
      try await indexer.sync()
      #expect(try await indexer.pendingCount() == 0)
      #expect(try await h.repo.asset(id: Self.id)?.edited == 1_999, "and its edit date is known from now on")
      #expect(h.log.vectorEvents.isEmpty)
    }
  }
}
