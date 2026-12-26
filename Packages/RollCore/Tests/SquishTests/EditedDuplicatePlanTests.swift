import Commit
import Foundation
import Signals
import Testing
@testable import Overview
@testable import Store

/// The plan as the app loads it (`CommitPlanner.load`), for a duplicate that was queued and then edited: the edited photo
/// is never deleted, not even in the moments before Home has grouped again.
struct EditedDuplicatePlanTests {
  static let hash: UInt64 = 0x5A5A_F0F0_3C3C_A5A5

  static func shot(_ id: String, at created: Double) -> AssetRecord {
    AssetRecord(id: id, mediaType: 1, subtypes: 0, created: created, pixelW: 100, pixelH: 100, estBytes: 100,
                signalsDone: true, blur: 200, aesthetic: 0.5, phash: hash,
                featurePrint: FeaturePrints.encode(values: [1, 0, 0]), source: .full, previewSide: 300)
  }

  /// As `CommitModel.load`, with the groups of Home's last summary.
  static func deletes(_ repo: Repositories, _ groups: [DuplicateGroup]) async throws -> [String] {
    var queued = Set<String>()
    for kind in [DuplicateGroup.Kind.duplicates, .similarShots] {
      queued.formUnion(try await repo.queued(for: DuplicateReview.swipefileId(for: kind)).map(\.assetId))
    }
    return try await CommitPlanner.load(
      swipefileIds: [SystemSwipefile.duplicatesId], repositories: repo, isPro: true, quotaRemaining: .max,
      protecting: DuplicateReview.protectedGroups(groups, queued: queued)).plan.deletes
  }

  @Test(arguments: [2, 3]) func anEditedPhotoIsNeverPlannedForDeletion(shots: Int) async throws {
    let repo = Repositories(try AppDatabase.inMemory()), home = HomeScan(repositories: repo)
    let ids = Array(["a", "b", "c"].prefix(shots))
    try await repo.upsertAssets(ids.enumerated().map { Self.shot($1, at: 1_000 + Double($0)) })
    let before = try await home.scan().groups
    try await DuplicateReview.queue(try #require(before.first), keeper: "a", repositories: repo, now: 1)
    #expect(try await Self.deletes(repo, before) == Array(ids.dropFirst()), "nothing edited: every copy goes")

    try await repo.resetForContentChange(ids: ["b"])
    let rest = Array(ids.dropFirst(2))
    #expect(try await Self.deletes(repo, before) == rest, "edited, and Home hasn't grouped again")
    try await repo.commitSignals([SignalFields(id: "b", signalsDone: true, phash: ~Self.hash,
                                               featurePrint: FeaturePrints.encode(values: [0, 0, 1]), source: .full,
                                               previewSide: 300)])
    #expect(try await Self.deletes(repo, before) == rest, "analysed, and Home still hasn't")
    let after = try await home.scan().groups
    #expect(try await Self.deletes(repo, after) == rest)
  }

  /// The kept shot is edited: the queued one is the last copy of the old picture, so it stays, also in the moments before
  /// Home has grouped again. Once the edit is analysed only fresh groups can tell, so the app plans with those
  /// (`HomeModel.groupsForDelete`).
  @Test func theOnlyCopyLeftIsNotPlannedForDeletion() async throws {
    let repo = Repositories(try AppDatabase.inMemory()), home = HomeScan(repositories: repo)
    try await repo.upsertAssets([Self.shot("a", at: 1_000), Self.shot("b", at: 1_001)])
    let before = try await home.scan().groups
    try await DuplicateReview.queue(try #require(before.first), keeper: "a", repositories: repo, now: 1)
    #expect(try await Self.deletes(repo, before) == ["b"], "nothing edited")
    try await repo.resetForContentChange(ids: ["a"])
    #expect(try await Self.deletes(repo, before).isEmpty, "edited, and Home hasn't grouped again")
    #expect(try await Self.deletes(repo, []).isEmpty, "Home dropped the set, and b is still queued")
    try await repo.commitSignals([SignalFields(id: "a", signalsDone: true, phash: ~Self.hash,
                                               featurePrint: FeaturePrints.encode(values: [0, 0, 1]), source: .full,
                                               previewSide: 300)])
    let after = try await home.scan().groups
    #expect(try await Self.deletes(repo, after).isEmpty)
  }
}

/// The same promise for the picks the Duplicates screen holds itself (`SetPicks` → `PicksQueue`), with the groups the last
/// check makes (`HomeModel.groupsForDelete`).
struct EditedPickPlanTests {
  typealias Plan = EditedDuplicatePlanTests

  @Test(arguments: [["a"], ["b"], ["c"], ["a", "b"]]) func editedAfterTheyWereMarked(edited: [String]) async throws {
    let repo = Repositories(try AppDatabase.inMemory()), home = HomeScan(repositories: repo)
    try await repo.upsertAssets([Plan.shot("a", at: 1_000), Plan.shot("b", at: 1_001), Plan.shot("c", at: 1_002)])
    let records = Dictionary(uniqueKeysWithValues: try await repo.liveAssetsSlim().map { ($0.id, $0) })
    let picks = SetPicks(groups: try await home.scan().groups, records: records), marked = picks.marked()
    #expect(marked.count == 2)

    func deletes() async throws -> Set<String> {
      try await PicksQueue.replace(with: marked, repositories: repo)
      let groups = try await home.scan(strict: true).groups
      return Set(try await CommitPlanner.load(
        swipefileIds: [PicksQueue.swipefileId], repositories: repo, isPro: true, quotaRemaining: .max,
        protecting: DuplicateReview.protectedGroups(groups, queued: Set(marked)), copies: Set(marked)).plan.deletes)
    }

    #expect(try await deletes() == Set(marked), "nothing edited: every copy goes")
    // An edited shot is a copy of nothing, and one of the others always stays.
    let same = Set(["a", "b", "c"]).subtracting(edited)
    try await repo.resetForContentChange(ids: edited)
    for step in ["edited", "analysed"] {
      let going = try await deletes()
      #expect(going.isDisjoint(with: edited), "\(step)")
      #expect(!same.isSubset(of: going), "\(step): one stays")
      for (i, id) in edited.enumerated() {
        try await repo.commitSignals([SignalFields(
          id: id, signalsDone: true, phash: i == 0 ? ~Plan.hash : 0x0F0F_0F0F_3333_5555,
          featurePrint: FeaturePrints.encode(values: i == 0 ? [0, 0, 1] : [0, 1, 0]), source: .full, previewSide: 300)])
      }
    }
  }

  /// Picked in a grid, not as a copy: the user chose that photo, whatever set it's in.
  @Test func aPhotoPickedForItselfNeedsNoSet() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Plan.shot("a", at: 1_000)])
    try await PicksQueue.replace(with: ["a"], repositories: repo)
    func deletes(copies: Set<String>) async throws -> [String] {
      try await CommitPlanner.load(swipefileIds: [PicksQueue.swipefileId], repositories: repo, isPro: true,
                                   quotaRemaining: .max, protecting: [], copies: copies).plan.deletes
    }
    #expect(try await deletes(copies: []) == ["a"])
    #expect(try await deletes(copies: ["a"]).isEmpty)
  }
}
