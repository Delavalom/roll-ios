import Entitlements
import Foundation
import Store
import Testing
@testable import Commit

/// A cleanup of thousands, cut off partway: nothing swiped is lost, nothing is deleted twice, and opening the app again
/// carries on where it stopped.
struct BigCleanupTests {
  @Test func aRunCutOffPartwayCarriesOnAfterARelaunch() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("roll-big-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("roll.sqlite")
    let ids = (0..<3_200).map { String(format: "a%04d", $0) }

    do {
      let repo = Repositories(try AppDatabase.open(at: file))
      try await repo.save(CF.swipefile("p"))
      try await repo.upsertAssets(ids.map { CF.asset($0) })
      for (i, id) in ids.enumerated() { try await repo.record(CF.decision("p", id, at: Double(i))) }
    }

    func run(_ script: [Int: Scripted]) async throws -> [String] {
      let database = try AppDatabase.open(at: file)
      let plan = try await CommitPlanner.load(swipefileIds: ["p"], repositories: Repositories(database), isPro: true,
                                              quotaRemaining: .max, protecting: []).plan
      let library = FakeLibrary(script: script)
      _ = try? await PhotoKitCommitter(library: library, database: database, pro: FixedPro(value: true), squish: nil).apply(plan)
      return library.deleteCalls.flatMap { $0 }
    }

    let first = try await run([3: .fail])
    #expect(first == Array(ids.prefix(1_500)), "three prompts of 500 went through")
    #expect(try await Repositories(try AppDatabase.open(at: file)).queued(for: "p").map(\.assetId) == Array(ids.dropFirst(1_500)))
    let second = try await run([:])
    #expect(first + second == ids, "the rest, once each")
    #expect(try await Repositories(try AppDatabase.open(at: file)).queued(for: "p").isEmpty)
  }

  @Test func aSecondRunsReportAddsToTheFirst() {
    var free = CommitReport(), pro = CommitReport()
    free.deleted = ["a"]; free.addedToAlbums = ["Trip": ["x"]]; free.quotaSpent = 1
    pro.deleted = ["b", "c"]; pro.addedToAlbums = ["Trip": ["y"], "Dogs": ["z"]]
    let both = free.followed(by: pro)
    #expect(both.deleted == ["a", "b", "c"])
    #expect(both.addedToAlbums == ["Trip": ["x", "y"], "Dogs": ["z"]])
    #expect(both.quotaSpent == 1)
    #expect(CommitReport().followed(by: pro) == pro)

    let copy = SquishedCopy(assetID: "v", newAssetID: "copy", originalBytes: 2, newBytes: 1)
    var waiting = CommitReport(), skipped = CommitReport(), unchecked = CommitReport(), settled = CommitReport()
    waiting.pendingSquishCopies = [copy]; skipped.squishSkipped = [copy]; unchecked.squishUnregistered = [copy]
    settled.squished = [copy]
    #expect([waiting, skipped, unchecked, settled].map(\.hasUnsettledCopies) == [true, true, true, false])

    free.squishFailures = [SquishFailure(assetID: "v", error: TestError()), SquishFailure(assetID: "w", error: TestError())]
    pro.squishFailures = [SquishFailure(assetID: "v", error: TestError())]
    #expect(free.followed(by: pro).squishFailures.map(\.assetID) == ["w", "v"], "tried again: one answer, not two")
  }
}
