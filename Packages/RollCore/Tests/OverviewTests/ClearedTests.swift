import Foundation
@testable import Overview
@testable import Store
import Testing

struct ClearedTests {
  static func asset(_ id: String, bytes: Int64, local: Bool?) -> AssetRecord {
    var asset = Make.asset(id, bytes: bytes)
    asset.originalLocal = local
    return asset
  }

  @Test func addsUpDeletesByWhereTheirOriginalsWereAndOutlivesThePhotos() async throws {
    let repositories = Repositories(try AppDatabase.inMemory())
    try await repositories.replaceAssetsForTesting([
      Self.asset("phone", bytes: 3_000_000_000, local: true), Self.asset("cloud", bytes: 1_000_000_000, local: false),
      Self.asset("unchecked", bytes: 500_000_000, local: nil), Self.asset("stays", bytes: 9, local: true),
    ])
    #expect(try await repositories.cleared() == ClearedCount())
    let long = Date(timeIntervalSince1970: 1_000)
    try await repositories.recordApplied([], deletedAssetIds: ["phone", "cloud"], at: long)
    try await repositories.recordApplied([], deletedAssetIds: ["unchecked"], at: long)
    let count = ClearedCount(items: 3, onDevice: 3_000_000_000, inCloud: 1_000_000_000, unchecked: 500_000_000)
    #expect(try await repositories.cleared() == count)
    try await repositories.forgetGonePhotos(goneBefore: .now)
    #expect(try await repositories.cleared() == count)
  }

  /// iOS tells Roll the photo is gone before Roll records it: it still counts.
  @Test func countsAPhotoTheLibraryAlreadyReportedGone() async throws {
    let repositories = Repositories(try AppDatabase.inMemory())
    try await repositories.replaceAssetsForTesting([Self.asset("a", bytes: 100, local: true)])
    try await repositories.markDeleted(["a"])
    try await repositories.recordApplied([], deletedAssetIds: ["a"])
    #expect(try await repositories.cleared() == ClearedCount(items: 1, onDevice: 100))
  }

  @Test func aSquishCountsOnlyWhatItSaved() async throws {
    let repositories = Repositories(try AppDatabase.inMemory())
    try await repositories.replaceAssetsForTesting([Self.asset("v", bytes: 1_000, local: true)])
    try await repositories.recordApplied([], deletedAssetIds: ["v"], saved: ["v": 600])
    #expect(try await repositories.cleared() == ClearedCount(items: 1, onDevice: 600))
  }

  @Test func theLineNamesTheBytesItCounts() {
    func line(_ c: ClearedCount) -> (title: String, note: String?)? { SizeWording.clearedSoFar(CategoryTotal(c)) }
    #expect(line(ClearedCount()) == nil)
    let both = line(ClearedCount(items: 9, onDevice: 3_000_000_000, inCloud: 1_000_000_000))
    #expect(both?.title == "About 3 GB cleared on this iPhone so far" && both?.note == "Plus about 1 GB in iCloud.")
    let cloud = line(ClearedCount(items: 9, inCloud: 1_000_000_000))
    #expect(cloud?.title == "About 1 GB cleared in iCloud so far" && cloud?.note == nil)
    #expect(line(ClearedCount(items: 1))?.title == "1 item cleared so far")
  }
}
