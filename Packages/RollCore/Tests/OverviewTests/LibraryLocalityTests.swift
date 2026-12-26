import Foundation
import Overview
import Ranking
import Store
import Testing

/// "N photos and videos · about X on this iPhone" counts the whole library, so the whole library gets checked: after
/// the cleanup candidates, in the same budget (docs/data-rules/on-phone-totals.md).
struct LibraryLocalityTests {
  typealias Fakes = LocalityScannerTests

  struct AllLocal: LocalityChecking { func isLocal(_ record: AssetRecord) async -> Bool? { true } }

  static func plain(_ id: String, bytes: Int64, local: Bool? = nil) -> AssetRecord {
    var r = Make.asset(id, bytes: bytes)
    r.originalLocal = local
    return r
  }

  @Test func runUntilIdleGivesTheLibraryLineItsFullSize() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<30).map { Fakes.shot("s\($0)", bytes: 1_000) }
      + (0..<70).map { Self.plain("p\($0)", bytes: 500) })
    let scanner = LocalityScanner(repositories: repo, checker: AllLocal(), budget: 20, calm: { true })
    var rounds = 0, checked = 1
    while checked > 0, rounds < 20 {
      let candidates = try await CleanupScanner(repositories: repo).scan().localityCandidates
      checked = try await scanner.scan(candidates, thenLibrary: true).checked
      #expect(checked <= 20, "never more than the budget")
      rounds += 1
    }
    let library = try await CleanupScanner(repositories: repo).scan().library
    #expect(library.onDeviceBytes == library.bytes && library.uncheckedBytes == 0)
    print("on-phone-totals: \(library.onDeviceBytes * 100 / library.bytes)% of an all-local library counted")
    #expect(rounds == 6, "100 items at 20 a round, then an idle one")
  }

  @Test func candidatesGoFirstThenTheRestLargestFirst() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Fakes.shot("shot", bytes: 10), Self.plain("big", bytes: 900), Self.plain("small", bytes: 50),
                                 Self.plain("mid", bytes: 100)])
    let checker = Fakes.FakeChecker(local: [])
    _ = try await LocalityScanner(repositories: repo, checker: checker, budget: 3, calm: { true })
      .scan(["shot"], thenLibrary: true)
    #expect(checker.checked == ["shot", "big", "mid"])
  }

  /// Known candidates keep being checked again (iOS offloads originals), or the headline would go stale while the rest
  /// of a big library is checked for the first time.
  @Test func theRestLeavesRoomToCheckKnownCandidatesAgain() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<10).map { Fakes.shot("s\($0)", bytes: 1_000, local: true) }
      + (0..<10).map { Self.plain("p\($0)", bytes: 500) })
    let checker = Fakes.FakeChecker(local: [])
    _ = try await LocalityScanner(repositories: repo, checker: checker, budget: 6, calm: { true })
      .scan((0..<10).map { "s\($0)" }, thenLibrary: true)
    #expect(checker.checked.filter { $0.hasPrefix("p") }.count == 3)
    #expect(checker.checked.filter { $0.hasPrefix("s") }.count == 3)
  }

  @Test func aHotIPhoneOnlyChecksTheCandidates() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Fakes.shot("shot", bytes: 10), Self.plain("big", bytes: 900)])
    let checker = Fakes.FakeChecker(local: ["shot", "big"])
    _ = try await LocalityScanner(repositories: repo, checker: checker, calm: { false }).scan(["shot"], thenLibrary: true)
    #expect(checker.checked == ["shot"])
  }

  @Test func onlyAFewOfTheRestAreCheckedAgainPerRound() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<LocalityScanner.libraryRechecks + 50).map { Self.plain("p\($0)", bytes: 500, local: true) })
    let checker = Fakes.FakeChecker(local: [])
    let result = try await LocalityScanner(repositories: repo, checker: checker, calm: { true }).scan([], thenLibrary: true)
    #expect(result.checked == LocalityScanner.libraryRechecks)
    #expect(result.changed == result.checked, "an offloaded original leaves the total")
  }

  @Test func aDeadlineStopsTheScanAndKeepsWhatItFound() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Fakes.shot("ok", bytes: 900), Fakes.shot("hung", bytes: 500), Fakes.shot("late", bytes: 100)])
    let checker = Fakes.HangingChecker(local: ["ok", "late"], hung: ["hung"])
    let scanner = LocalityScanner(repositories: repo, checker: checker)
    let start = ContinuousClock.now
    let result = try await scanner.scan(["ok", "hung", "late"], until: start + .milliseconds(200))
    #expect(ContinuousClock.now - start < .seconds(3), "a check that doesn't answer can't outlast the deadline")
    #expect(result.local == 1 && result.timedOut == 0)
    #expect(try await repo.asset(id: "ok")?.locality == .onDevice)
    _ = try await scanner.scan(["late"])
    #expect(try await repo.asset(id: "late")?.locality == .onDevice, "what the deadline cut off isn't counted as tried")
    checker.releaseAsLocal()
  }
}
