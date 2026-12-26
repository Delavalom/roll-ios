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

  /// A round as `CandidateChecks` runs it: the candidates, then the rest of the library.
  static func round(_ scanner: LocalityScanner, _ ids: [String]) async throws -> Int {
    let candidates = try await scanner.scan(ids, leavingRoom: true)
    return try await candidates.checked + scanner.scanLibrary(skipping: ids, after: candidates).checked
  }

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
      checked = try await Self.round(scanner, candidates)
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
    _ = try await Self.round(LocalityScanner(repositories: repo, checker: checker, budget: 3, calm: { true }), ["shot"])
    #expect(checker.checked == ["shot", "big", "mid"])
  }

  /// Known candidates keep being checked again (iOS offloads originals), or the headline would go stale while the rest
  /// of a big library is checked for the first time.
  @Test func theRestLeavesRoomToCheckKnownCandidatesAgain() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<10).map { Fakes.shot("s\($0)", bytes: 1_000, local: true) }
      + (0..<10).map { Self.plain("p\($0)", bytes: 500) })
    let checker = Fakes.FakeChecker(local: [])
    _ = try await Self.round(LocalityScanner(repositories: repo, checker: checker, budget: 6, calm: { true }),
                             (0..<10).map { "s\($0)" })
    #expect(checker.checked.filter { $0.hasPrefix("p") }.count == 3)
    #expect(checker.checked.filter { $0.hasPrefix("s") }.count == 3)
  }

  @Test func aHotIPhoneOnlyChecksTheCandidates() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Fakes.shot("shot", bytes: 10), Self.plain("big", bytes: 900)])
    let checker = Fakes.FakeChecker(local: ["shot", "big"])
    _ = try await Self.round(LocalityScanner(repositories: repo, checker: checker, calm: { false }), ["shot"])
    #expect(checker.checked == ["shot"])
  }

  @Test func onlyAFewOfTheRestAreCheckedAgainPerRound() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<LocalityScanner.libraryRechecks + 50).map { Self.plain("p\($0)", bytes: 500, local: true) })
    let checker = Fakes.FakeChecker(local: [])
    let result = try await LocalityScanner(repositories: repo, checker: checker, calm: { true })
      .scanLibrary(skipping: [], after: LocalityScanner.Result())
    #expect(result.checked == LocalityScanner.libraryRechecks)
    #expect(result.changed == result.checked, "an offloaded original leaves the total")
  }

  /// More known candidates than a round holds: they can't crowd the rest out for good (iOS offloads those too).
  @Test func theRestIsCheckedAgainEvenBesideManyCandidates() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<50).map { Fakes.shot("s\($0)", bytes: 1_000, local: true) }
      + (0..<50).map { Self.plain("p\($0)", bytes: 500, local: true) })
    let checker = Fakes.FakeChecker(local: [])
    let checked = try await Self.round(LocalityScanner(repositories: repo, checker: checker, budget: 20, calm: { true }),
                                       (0..<50).map { "s\($0)" })
    #expect(checked <= 20 && checker.checked.contains { $0.hasPrefix("p") })
    #expect(checker.checked.filter { $0.hasPrefix("s") }.count >= 10)
  }

  @Test func smallerKnownCandidatesGetTheirTurnToo() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<40).map { Fakes.shot("s\($0)", bytes: Int64($0 + 1) * 1_000, local: true) })
    let checker = Fakes.FakeChecker(local: Set((0..<40).map { "s\($0)" }))
    let ids = (0..<40).map { "s\($0)" }
    for _ in 0..<60 {  // a new scanner each time, as at launch
      _ = try await LocalityScanner(repositories: repo, checker: checker, budget: 10, calm: { true }).scan(ids)
    }
    #expect(Set(checker.checked).count == 40)
    #expect(checker.checked.prefix(5) == ["s39", "s38", "s37", "s36", "s35"], "the largest every time")
  }

  @Test func scatteredTimeoutsDoNotSkipTheRest() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets((0..<6).map { Fakes.shot("s\($0)", bytes: Int64(100 - $0)) } + [Self.plain("p", bytes: 5)])
    let checker = Fakes.HangingChecker(local: ["p"], hung: ["s0", "s2", "s4"])
    let scanner = LocalityScanner(repositories: repo, checker: checker, timeout: .milliseconds(100), calm: { true })
    #expect(try await Self.round(scanner, (0..<6).map { "s\($0)" }) == 7)
    #expect(try await repo.asset(id: "p")?.locality == .onDevice)
    checker.releaseAsLocal()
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
