import Foundation
import Synchronization
import Testing
@testable import Overview
@testable import Store

/// An edited photo keeps its old hash and print until it's analysed again. Grouped by them, the edited version would be
/// offered for deletion as a copy of the unedited one, so it's in no group until its new signals say it matches.
struct EditedPhotoGroupingTests {
  static func world() async throws -> Repositories {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([
      Make.asset("a", created: 1_000, bytes: 10, phash: Make.hashA, print: [1, 0, 0]),
      Make.asset("b", created: 1_001, bytes: 20, phash: Make.hashA, print: [1, 0, 0]),
    ])
    return repo
  }

  static func signals(_ id: String, like shot: AssetRecord) -> SignalFields {
    SignalFields(id: id, signalsDone: true, phash: shot.phash, featurePrint: shot.featurePrint, source: .full,
                 previewSide: 300)
  }

  @Test func anEditedPhotoLeavesItsGroupUntilItsNewSignalsMatch() async throws {
    let repo = try await Self.world(), home = HomeScan(repositories: repo)
    #expect(try await home.scan().groups.map(\.members) == [["a", "b"]])

    try await repo.resetForContentChange(ids: ["b"])
    let edited = try await home.scan()
    #expect(edited.groups.isEmpty && edited[.duplicates] == .zero && edited.freeableBytes == 0)
    #expect(try await repo.asset(id: "b")?.phash == Make.hashA, "the old signals are still stored")

    let other = Make.asset("x", phash: Make.hashB, print: [0, 0, 1])
    try await repo.commitSignals([Self.signals("b", like: other)])
    #expect(try await home.scan().groups.isEmpty, "the edit looks different now")

    try await repo.resetForContentChange(ids: ["b"])
    _ = try await home.scan()
    try await repo.commitSignals([Self.signals("b", like: Make.asset("x", phash: Make.hashA, print: [1, 0, 0]))])
    #expect(try await home.scan().groups.map(\.members) == [["a", "b"]], "reverted: a copy again")
  }

  @Test func groupsKeptWhileIndexingDropAnEditedPhotoToo() async throws {
    let repo = try await Self.world(), home = HomeScan(repositories: repo)
    _ = try await home.scan(indexing: true)
    try await repo.resetForContentChange(ids: ["b"])
    #expect(try await home.scan(indexing: true).groups.isEmpty)
    #expect(await home.groupings == 1, "within the interval: dropped without grouping again")
  }

  /// The edit is hidden, then analysed again, all before the groups are made again.
  @Test(arguments: [Make.hashA, nil]) func groupsKeptWhileIndexingDoNotTakeBackAnEditThatLooksDifferent(_ hash: UInt64?)
    async throws {
    let repo = Repositories(try AppDatabase.inMemory()), home = HomeScan(repositories: repo)
    func row(_ id: String, modified: Double = 1) -> AssetRecord {
      var r = Make.asset(id, created: 1_000, phash: hash, print: [1, 0, 0])
      r.modified = modified
      return r
    }
    try await repo.upsertAssets([row("a"), row("b")])
    #expect(try await home.scan(indexing: true).groups.count == 1)

    try await repo.upsertAssets([row("b", modified: 2)])
    try await repo.resetForContentChange(ids: ["b"])
    let edit = Make.asset("x", phash: hash.map { _ in Make.hashB }, print: [0, 0, 1])
    try await repo.commitSignals([Self.signals("b", like: edit)])
    #expect(try await home.scan(indexing: true).groups.isEmpty)
    #expect(await home.groupings == 1)
    #expect(try await home.scan().groups.isEmpty)
  }

  @Test func memoryVideosDoNotTakeAnEditForACopy() async throws {
    let repo = try await Self.world()
    try await repo.resetForContentChange(ids: ["b"])
    let candidates = MemoryReelInput.candidates(records: try await repo.liveAssets())
    #expect(candidates.count == 2 && candidates.allSatisfy { $0.similarGroup == nil })
  }

  @Test func whenGroupingFailsTheTotalsStillFollowAndTheNextScanTriesAgain() async throws {
    struct Boom: Error {}
    let repo = try await Self.world(), state = Shared(failing: false)
    try await repo.upsertAssets([Make.asset("c", created: 1_002, bytes: 5, phash: Make.hashA, print: [1, 0, 0])])
    let home = HomeScan(repositories: repo) {
      if state.failing.withLock({ $0 }) { throw Boom() }
      return try await CleanupScanner(repositories: repo).grouped()
    }
    _ = try await home.scan()
    state.failing.withLock { $0 = true }
    try await repo.markDeleted(["c"])
    let behind = try await home.scan()
    #expect(behind.library.count == 2 && behind.groups.map(\.members) == [["a", "b"]])
    #expect(await home.groupings == 1)
    await #expect(throws: Boom.self, "a delete is never planned with the last groups") { try await home.scan(strict: true) }
    state.failing.withLock { $0 = false }
    _ = try await home.scan()
    #expect(await home.groupings == 2)

    let first = HomeScan(repositories: repo) { throw Boom() }
    await #expect(throws: Boom.self) { try await first.scan() }
  }

  final class Shared: Sendable {
    let failing: Mutex<Bool>
    init(failing: Bool) { self.failing = Mutex(failing) }
  }
}
