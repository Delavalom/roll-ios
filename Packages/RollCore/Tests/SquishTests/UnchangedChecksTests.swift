import Foundation
import GRDB
import Overview
import Testing
import SquishBridge
@testable import Store

/// Each launch checks the candidates again. Answers that match what's stored aren't a change, so Home isn't told.
struct UnchangedChecksTests {
  typealias Fakes = CandidateChecksTests

  @Test func theSameAnswersOnTheNextLaunchAreNoChange() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Fakes.shot("here"), Fakes.shot("cloud"), Fakes.video("v")])
    func launch(local: Set<String>) async -> CandidateChecks.Outcome? {  // a new scanner and screen, as at launch
      await Fakes.checks(repo, Fakes.Checker(local: local), Fakes.Probe()).run(homeCandidates: ["here", "cloud"])
    }
    let first = await launch(local: ["here", "v"])
    #expect(first?.locality.changed == 3 && first?.formats.recorded == 1 && first?.changed == true)

    let second = await launch(local: ["here", "v"])
    #expect(second?.locality.checked == 3 && second?.locality.local == 2 && second?.locality.iCloud == 1)
    #expect(second?.locality.changed == 0 && second?.formats.recorded == 0)
    #expect(second?.changed == false)

    let offloaded = await launch(local: ["v"])
    #expect(offloaded?.locality.changed == 1 && offloaded?.changed == true, "one original moved to iCloud")
  }

  @Test func aCheckThatStopsPartwayCountsAsAChange() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Fakes.video("v1"), Fakes.video("v2")])
    try await repo.setOriginalLocal(["v1", "v2"], local: true)
    try await repo.database.writer.write { db in
      try db.execute(sql: """
        CREATE TRIGGER fail BEFORE INSERT ON videoProbe WHEN (SELECT COUNT(*) FROM videoProbe) = 1
        BEGIN SELECT RAISE(ABORT, 'full'); END
        """)
    }
    let outcome = await Fakes.checks(repo, Fakes.Checker(local: ["v1", "v2"]), Fakes.Probe()).run(homeCandidates: [])
    #expect(try await repo.passedVideoProbes().count == 1, "one result was stored before it stopped")
    #expect(outcome?.incomplete == true && outcome?.changed == true)
  }

  @Test func candidatesComputedHereReuseHomesGroups() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Fakes.shot("shot")])
    let home = HomeScan(repositories: repo), checker = Fakes.Checker(local: [])
    _ = try await home.scan()
    let checks = CandidateChecks(repositories: repo, home: home,
                                 locality: LocalityScanner(repositories: repo, checker: checker),
                                 formats: SquishFormatScreen(probe: Fakes.Probe(), repositories: repo))
    #expect(await checks.run(homeCandidates: nil)?.locality.checked == 1)
    #expect(await home.groupings == 1)
  }
}
