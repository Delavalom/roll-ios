import Foundation
import GRDB
import Overview
import Ranking
import Synchronization
import Testing
@testable import Store

/// `HomeScan` groups the library again only when something groups are made from changed. A missed change would offer a
/// deleted photo as a duplicate or hide a new one, so every input has its case here, and a random run of writes is
/// checked against grouping from scratch.
struct HomeScanTests {
  /// Counts the SELECTs that read feature prints (`SELECT *` from `asset`, or the column by name).
  final class PrintReads: Sendable {
    private let count = Mutex(0)
    var total: Int { count.withLock { $0 } }

    init(_ repo: Repositories) async throws {
      try await repo.database.writer.writeWithoutTransaction { db in
        db.trace { [weak self] event in
          guard case .statement(let statement) = event else { return }
          let sql = statement.sql.replacingOccurrences(of: "\"", with: "")
          guard sql.hasPrefix("SELECT") else { return }
          let named = sql.replacingOccurrences(of: "NULL AS featurePrint", with: "").contains("featurePrint")
          if named || sql.contains("SELECT * FROM asset") { self?.count.withLock { $0 += 1 } }
        }
      }
    }
  }

  /// a and b are the same shot (c is nothing like them); d and e are close by print only.
  static let library: [AssetRecord] = [
    Make.asset("a", created: 1_000, bytes: 10, phash: Make.hashA, print: [1, 0, 0]),
    Make.asset("b", created: 1_001, bytes: 20, phash: Make.hashA, print: [1, 0, 0]),
    Make.asset("c", created: 1_002, bytes: 30, phash: Make.hashB, print: [0, 0, 1]),
    Make.asset("d", created: 9_000, bytes: 40, phash: Make.hashB ^ 0xFF00_0000, print: [0, 1, 0]),
    Make.asset("e", created: 9_001, bytes: 50, phash: Make.hashA ^ 0xFF00_0000, print: [0, 1, 0.1]),
  ]

  static func world() async throws -> (Repositories, HomeScan) {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets(library)
    let swipefile = Preset.screenshots.swipefile(created: 1)
    try await repo.save(swipefile)
    return (repo, HomeScan(repositories: repo))
  }

  // MARK: - Nothing a group is made from changed: no regroup

  @Test func decisionsLocalityAndEmptyPassesReadNoPrints() async throws {
    let (repo, home) = try await Self.world()
    let first = try await home.scan()
    #expect(first.groups.map(\.members) == [["d", "e"], ["a", "b"]])
    let reads = try await PrintReads(repo)

    let pile = Preset.screenshots.swipefile(created: 1).id
    try await repo.record(DecisionRecord(swipefileId: pile, assetId: "c", verdict: .action, decidedAt: 1))
    #expect(try await home.scan().queued.count == 1, "the totals follow the decision")
    try await DuplicateReview.queue(first.groups[0], keeper: "e", repositories: repo)
    _ = try await home.scan()
    try await repo.setOriginalLocal(["a", "b", "c"], local: false)
    #expect(try await home.scan().library.inCloudBytes == 60, "and the locality")
    try await repo.commitText([TextFields(id: "a", text: "words", revision: "r", side: 960)])
    _ = try await home.scan()
    _ = try await home.scan()  // an empty text pass wrote nothing
    try await repo.markEmbedded(ids: ["a", "b"])
    try await repo.recordFailedAttempts(ids: ["c"])
    try await repo.markDeleted(["unknown"])
    let last = try await home.scan()
    #expect(reads.total == 0, "no feature print is read again")
    #expect(await home.groupings == 1)
    #expect(last.groups.map(\.members) == first.groups.map(\.members))
  }

  @Test func theLocalityCheckReadsNoPrints() async throws {
    struct AlwaysLocal: LocalityChecking { func isLocal(_ record: AssetRecord) async -> Bool? { true } }
    let (repo, _) = try await Self.world()
    let reads = try await PrintReads(repo)
    #expect(try await LocalityScanner(repositories: repo, checker: AlwaysLocal()).scan(["a", "b"]).checked == 2)
    #expect(reads.total == 0)
    _ = try await repo.assets(ids: ["a"])
    #expect(reads.total == 1, "the counter sees a full row read")
  }

  // MARK: - Every input regroups

  /// Everything `DuplicateGrouper`, `groupable`, `KeeperPolicy` and `CleanupSummary.kind` read, one column at a time.
  @Test(arguments: [
    "deleted = 1", "signalsDone = 0", "mediaType = 2", "created = 5000", "burstId = 'x'", "phash = 77", "featurePrint = NULL",
    "previewSide = 120", "isFavorite = 1", "aesthetic = 0.9", "pixelW = 4000", "pixelH = 4000",
  ])
  func eachColumnRegroups(_ assignment: String) async throws {
    let (repo, home) = try await Self.world()
    _ = try await home.scan()
    try await repo.database.writer.write { db in try db.execute(sql: "UPDATE asset SET \(assignment) WHERE id = 'a'") }
    let after = try await home.scan()
    #expect(await home.groupings == 2)
    #expect(after == (try await CleanupScanner(repositories: repo).scan()))
  }

  @Test func everyGroupingColumnHasACaseAbove() {
    #expect(Set(Repositories.groupingColumns) == [
      "id", "deleted", "signalsDone", "mediaType", "created", "burstId", "phash", "featurePrint", "previewSide",
      "isFavorite", "aesthetic", "pixelW", "pixelH",
    ])
  }

  /// Reading a file's size is no reason to group again, and Home still lists the biggest set first.
  @Test func aFilesSizeReordersTheGroupsWithoutRegrouping() async throws {
    let (repo, home) = try await Self.world()
    let before = try await home.scan().groups.map(\.id)
    let last = try #require(before.last)
    #expect(before.count == 2)
    try await repo.recordFileBytes(assetId: last, bytes: 1_000_000)
    let after = try await home.scan()
    #expect(await home.groupings == 1)
    #expect(after.groups.first?.id == last)
    #expect(after == (try await CleanupScanner(repositories: repo).scan()))
  }

  @Test func theAppsOwnWritesRegroup() async throws {
    let (repo, home) = try await Self.world()
    _ = try await home.scan()
    var expected = 1
    func regrouped(_ what: Comment) async throws -> [[String]] {
      expected += 1
      let groups = try await home.scan().groups.map(\.members)
      #expect(await home.groupings == expected, what)
      #expect(groups == (try await CleanupScanner(repositories: repo).scan().groups.map(\.members)), what)
      return groups
    }

    try await repo.upsertAssets([Make.asset("new", created: 1_003, bytes: 5, phash: Make.hashA, print: [1, 0, 0])])
    #expect(try await regrouped("a new photo").contains(["a", "b", "new"]))
    try await repo.markDeleted(["b"])
    #expect(try await regrouped("a photo gone from the library").contains(["a", "new"]))
    try await repo.recordApplied([], deletedAssetIds: ["new"])
    #expect(try await regrouped("a photo Roll deleted") == [["d", "e"]])
    try await repo.upsertAssets([Self.library[1]])
    #expect(try await regrouped("a photo that came back").contains(["a", "b"]))
    try await repo.commitSignals([SignalFields(id: "e", signalsDone: true, source: .full, previewSide: 300)])
    #expect(try await regrouped("new signals after an edit") == [["a", "b"]])
    var favorite = Self.library[0]
    favorite.isFavorite = true
    try await repo.upsertAssets([favorite])
    _ = try await regrouped("a favorite")
    #expect(try await home.scan().groups.first { $0.members.contains("a") }?.keeper == "a")
    try await repo.updateTypes([(id: "a", uti: "public.png", estBytes: 5_000)])
    _ = try await home.scan()
    #expect(await home.groupings == expected, "a size makes no group")
    try await repo.journalBegin(assetID: "a", originalBytes: 10, newBytes: 5)
    try await repo.journalNoteNewAsset(assetID: "a", newAssetID: "b")
    #expect(try await regrouped("a copy Roll made is never grouped").isEmpty)
    try await repo.journalSetState(assetID: "a", state: .discarded, payload: nil)
    #expect(try await regrouped("a copy Roll no longer stands behind") == [["a", "b"]])
  }

  /// Random writes, grouping inputs or not: Home's scan is always what grouping from scratch gives.
  @Test func aRandomRunOfWritesNeverLeavesStaleGroups() async throws {
    var rng = SplitMix(state: 20_261_226)
    let repo = Repositories(try AppDatabase.inMemory())
    let home = HomeScan(repositories: repo), scratch = CleanupScanner(repositories: repo)
    let pile = Preset.screenshots.swipefile(created: 1)
    try await repo.save(pile)
    func shot(_ rng: inout SplitMix) -> AssetRecord {
      Make.asset("p\(Int.random(in: 0..<24, using: &rng))", created: Double(Int.random(in: 0..<200, using: &rng)),
                 bytes: Int64.random(in: 1...99, using: &rng),
                 phash: [Make.hashA, Make.hashA2, Make.hashB].randomElement(using: &rng)!,
                 print: [[1, 0, 0], [0, 1, 0], [0, 0, 1]].randomElement(using: &rng)!, favorite: Bool.random(using: &rng))
    }
    for step in 0..<150 {
      let r = shot(&rng)
      switch Int.random(in: 0..<10, using: &rng) {
      case 0, 1: try await repo.upsertAssets([r])
      case 2: try await repo.markDeleted([r.id])
      case 3: try await repo.commitSignals([SignalFields(id: r.id, signalsDone: true, aesthetic: 0.1, phash: r.phash,
                                                         featurePrint: r.featurePrint, source: .full,
                                                         previewSide: Bool.random(using: &rng) ? 300 : 120)])
      case 4: try await repo.setOriginalLocal([r.id], local: Bool.random(using: &rng))
      case 5: try await repo.updateTypes([(id: r.id, uti: "public.heic", estBytes: r.estBytes)])
      case 6: try? await repo.journalBegin(assetID: r.id, originalBytes: 2, newBytes: 1)
      case 7: try await repo.journalNoteNewAssetAsync(assetID: r.id, newAssetID: shot(&rng).id)
      case 8: try await repo.resetForContentChange(ids: [r.id])
      default: try await repo.record(DecisionRecord(swipefileId: pile.id, assetId: r.id, verdict: .action, decidedAt: 1))
      }
      let truth = try await scratch.scan()
      #expect(try await home.scan() == truth, "step \(step)")
    }
    #expect(await home.groupings < 150, "and some of those writes needed no grouping")
  }

  // MARK: - While indexing, and callers at the same time

  @Test func whileIndexingChangedGroupsWaitForTheInterval() async throws {
    let (repo, home) = try await Self.world()
    _ = try await home.scan(indexing: true)
    try await repo.upsertAssets([Make.asset("new", created: 1_003, bytes: 5, phash: Make.hashA, print: [1, 0, 0])])
    #expect(try await home.scan(indexing: true).groups.contains { $0.members == ["a", "b"] }, "within the interval")
    #expect(await home.groupings == 1)
    #expect(try await home.scan().groups.contains { $0.members == ["a", "b", "new"] }, "the scan after it doesn't")
    _ = try await home.scan(indexing: true)
    #expect(await home.groupings == 2)
  }

  @Test func theScanAfterARunCatchesUp() async throws {
    let (repo, home) = try await Self.world()
    _ = try await home.scan(indexing: true)
    try await repo.markDeleted(["b"])
    #expect(try await home.scan(indexing: true).groups.map(\.members) == [["d", "e"]], "a photo that left never shows")
    try await repo.upsertAssets([Make.asset("new", created: 1_003, bytes: 5, phash: Make.hashA, print: [1, 0, 0])])
    #expect(try await home.scan().groups.contains { $0.members == ["a", "new"] })
    let often = HomeScan(repositories: repo, regroupInterval: .zero)
    _ = try await often.scan(indexing: true)
    try await repo.markDeleted(["new"])
    _ = try await often.scan(indexing: true)
    #expect(await often.groupings == 2, "past the interval, a run regroups too")
  }

  @Test func callersAtTheSameTimeShareOneGrouping() async throws {
    let (_, home) = try await Self.world()
    let all = try await withThrowingTaskGroup(of: [[String]].self) { group in
      for i in 0..<8 {
        group.addTask { try await home.scan(indexing: i.isMultiple(of: 2)).groups.map(\.members) }
      }
      return try await group.reduce(into: []) { $0.append($1) }
    }
    #expect(Set(all) == [[["d", "e"], ["a", "b"]]])
    #expect(await home.groupings == 1)
  }
}

/// A small seeded generator, so a failing run repeats.
struct SplitMix: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
