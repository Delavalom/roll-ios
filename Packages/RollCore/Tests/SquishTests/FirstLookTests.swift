import Foundation
import Overview
import Squish
import SquishBridge
import Store
import Synchronization
import Testing

/// The taste scan's numbers on a fresh install (docs/data-rules/on-phone-totals.md): nothing has been checked yet, so
/// the first look checks where the originals are before it adds up, within a time and a count.
struct FirstLookTests {
  typealias Fakes = CandidateChecksTests

  /// Every original is on the iPhone; each answer takes `delay`.
  final class AllLocal: LocalityChecking {
    let delay: Duration
    private let calls = Mutex<[String]>([])
    init(delay: Duration = .zero) { self.delay = delay }
    var checked: [String] { calls.withLock { $0 } }
    func isLocal(_ record: AssetRecord) async -> Bool? {
      calls.withLock { $0.append(record.id) }
      if delay > .zero { try? await Task.sleep(for: delay) }
      return true
    }
  }

  static func checks(_ repo: Repositories, _ checker: any LocalityChecking, _ probe: Fakes.Probe = Fakes.Probe()) -> CandidateChecks {
    CandidateChecks(repositories: repo, locality: LocalityScanner(repositories: repo, checker: checker),
                    formats: SquishFormatScreen(probe: probe, repositories: repo))
  }

  @Test func aFreshInstallWithLocalOriginalsGetsAPitch() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<100).map { Fakes.shot("s\($0)") } + [Fakes.video("v")])
    let before = try await CleanupScanner(repositories: repo).scan()
    #expect(before.foundOnDevice.isEmpty, "fresh: nothing is known to be on this iPhone")

    let look = try await Self.checks(repo, AllLocal()).firstLook()
    let summary = look.summary
    #expect(summary.foundOnDevice.map(\.kind) == [.screenshots, .bigVideos])
    #expect(summary[.screenshots].onDeviceBytes == 200_000_000)
    #expect(summary.bigVideoSavingsOnDevice > 0, "its format was read too: an unread one adds nothing")
    let pitch = PaywallPitch.make(summary: summary, deviceTotal: nil, deviceAvailable: nil)
    #expect(pitch?.bytes == summary.freeableOnDevice)
    print("on-phone-totals: \(before.freeableOnDevice / 1_000_000) MB before the first look, \(summary.freeableOnDevice / 1_000_000) MB after")
  }

  @Test func everythingInICloudClaimsNothing() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<100).map { Fakes.shot("s\($0)") })
    let look = try await Self.checks(repo, Fakes.Checker(local: [])).firstLook()
    let summary = look.summary
    #expect(summary.freeableOnDevice == 0 && summary.foundOnDevice.isEmpty)
    #expect(summary.freeableInCloud == 200_000_000)
    #expect(PaywallPitch.make(summary: summary, deviceTotal: nil, deviceAvailable: nil) == nil)
  }

  @Test func theCountIsBoundedLargestFirst() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<60).map { Fakes.shot("s\($0)", bytes: Int64($0 + 1) * 1_000) })
    let checker = AllLocal()
    let look = try await Self.checks(repo, checker).firstLook(items: 30)
    #expect(checker.checked == (30..<60).reversed().map { "s\($0)" })
    #expect(look.summary[.screenshots].onDeviceBytes == (31...60).reduce(0) { $0 + Int64($1) * 1_000 },
            "only what was confirmed")
  }

  @Test func theTimeIsBoundedAndWhatWasFoundIsShown() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<400).map { Fakes.shot("s\($0)") })
    let checker = AllLocal(delay: .milliseconds(10))
    let start = ContinuousClock.now
    let look = try await Self.checks(repo, checker).firstLook(within: .milliseconds(500))
    #expect(ContinuousClock.now - start < .seconds(3))
    let found = look.summary[.screenshots].onDeviceBytes
    #expect(found > 0 && found < 800_000_000)
  }

  /// A library full of big videos Squish can't take (Dolby Vision) must not use the whole look up.
  @Test func photosAndVideosTakeTurns() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<60).map { Fakes.video("v\($0)") } + (0..<60).map { Fakes.shot("s\($0)") })
    let checker = AllLocal()
    let look = try await Self.checks(repo, checker).firstLook(items: 50)
    #expect(checker.checked.contains { $0.hasPrefix("s") } && checker.checked.contains { $0.hasPrefix("v") })
    #expect(look.summary.foundOnDevice.map(\.kind) == [.screenshots, .bigVideos])
  }

  @Test func theChecksAfterIndexingGoOnWhereTheLookStopped() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<40).map { Fakes.shot("s\($0)") } + [
      AssetRecord(id: "plain", mediaType: 1, subtypes: 0, pixelW: 100, pixelH: 100, estBytes: 500, signalsDone: true),
    ])
    let checker = AllLocal()
    let checks = Self.checks(repo, checker)
    _ = try await checks.firstLook(items: 20)
    let outcome = await checks.run(homeCandidates: nil)
    #expect(outcome?.locality.checked == 21, "the other 20 screenshots, then the rest of the library")
    #expect(Set(checker.checked).count == 41 && checker.checked.count == 41, "nothing twice")
  }
}
