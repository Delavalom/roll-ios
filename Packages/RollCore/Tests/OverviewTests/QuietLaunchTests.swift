import Foundation
import Overview
import Ranking
import Store
import Testing

/// A launch where no photo changed, replayed as the app signals it (AppModel): Home's first scan, the sync and the end
/// of the indexing loop, the locality checks, an empty text pass. Each of those four used to group the library again
/// (signals within 5 s of each other share a scan).
struct QuietLaunchTests {
  struct Same: LocalityChecking { func isLocal(_ record: AssetRecord) async -> Bool? { record.originalLocal } }

  @Test func aQuietLaunchDoesNotGroupAfterItsSync() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    let rows: [AssetRecord] = (0..<200).map { i in  // 100 pairs, each its own moment
      let pair = i / 2
      let hash: UInt64 = UInt64(pair + 1) &* 0x9E37_79B9_7F4A_7C15
      return Make.asset("p\(i)", created: Double(pair) * 1_000, subtypes: Preset.screenshotSubtype, phash: hash,
                        print: [Float(pair), 1, 0])
    }
    try await repo.upsertAssets(rows)
    let home = HomeScan(repositories: repo)

    let first = try await home.scan()
    #expect(first.groups.count == 100)
    try await repo.upsertAssets(rows)  // the library sync
    _ = try await home.scan(indexing: true)
    _ = try await home.scan()  // the loop ended
    let synced = await home.groupings
    let checked = try await LocalityScanner(repositories: repo, checker: Same()).scan(first.localityCandidates)
    #expect(checked.checked == 200 && checked.changed == 0)
    _ = try await home.scan()  // even if someone signals
    #expect(try await home.scan() == first)
    #expect(await home.groupings == synced, "nothing after the sync groups again")
    // 1 once a sync writes only the rows that differ; 2 while it rewrites every row.
    #expect(synced <= 2)
    print("home-regroup: \(await home.groupings) groupings in a quiet launch")
  }
}
