import Foundation
import Overview
import Ranking
import Store
import Testing

/// Every size says which bytes it counts, and "in iCloud" appears only for originals that were checked. Measured on a
/// real library (2026-12-26): 2,530 screenshots nobody had checked read "in iCloud", and 6,628 similar shots of about
/// 27 GB read "about 141 MB".
struct SizeWordingTests {
  static let mb: Int64 = 1_000_000

  static func total(_ onDevice: Int64, _ inCloud: Int64, _ unchecked: Int64) -> CategoryTotal {
    CategoryTotal(sizes: [(AssetLocality.onDevice, onDevice * mb), (.iCloud, inCloud * mb), (.unknown, unchecked * mb)]
      .filter { $0.1 > 0 })
  }

  /// Every way a total can be split, with "about 141 MB" on the phone where there is any.
  static let splits: [CategoryTotal] = [0, 141].flatMap { d in
    [0, 21_400].flatMap { c in [0, 5_300].map { u in total(d, c, u) } }
  }

  // MARK: The split

  @Test func uncheckedIsItsOwnFigure() {
    let records = [
      Make.asset("local", subtypes: Preset.screenshotSubtype, bytes: 1_000),
      HonestFreeableTests.cloud(Make.asset("cloud", subtypes: Preset.screenshotSubtype, bytes: 2_000)),
      HonestFreeableTests.unseen(Make.asset("new", subtypes: Preset.screenshotSubtype, bytes: 4_000)),
    ]
    let shots = CleanupSummary.make(records: records, groups: [])[.screenshots]
    #expect(shots.onDeviceBytes == 1_000 && shots.inCloudBytes == 2_000 && shots.uncheckedBytes == 4_000)
    #expect(shots.notOnDeviceBytes == 6_000)
    #expect(shots == CategoryTotal(records))
  }

  @Test func bytesNobodyPlacedAreUnchecked() {
    let total = CategoryTotal(count: 1, bytes: 500)
    #expect(total.uncheckedBytes == 500 && total.inCloudBytes == 0)
    #expect(SizeWording.card(total) == "not checked yet")
  }

  // MARK: Home's cards

  @Test func aCardSaysWhichBytesItCounts() {
    #expect(SizeWording.card(Self.total(141, 0, 0)) == "about 141\u{00A0}MB on this iPhone")
    #expect(SizeWording.card(Self.total(141, 21_400, 5_300)) == "about 141\u{00A0}MB on this iPhone")
    #expect(SizeWording.card(Self.total(0, 21_400, 0)) == "in iCloud")
    #expect(SizeWording.card(Self.total(0, 0, 5_300)) == "not checked yet")
    #expect(SizeWording.card(Self.total(0, 21_400, 5_300)) == "in iCloud or not checked yet")
    #expect(SizeWording.card(.zero) == nil)
  }

  /// The guard: a card of only unchecked photos, through the same path Home uses.
  @Test func uncheckedPhotosAreNeverCalledInICloud() {
    let records = (0..<3).map {
      HonestFreeableTests.unseen(Make.asset("s\($0)", subtypes: Preset.screenshotSubtype, bytes: Self.mb))
    }
    let shots = CleanupSummary.make(records: records, groups: [])[.screenshots]
    for text in Self.everyText(shots) { #expect(!text.contains("iCloud"), "\(text)") }
  }

  @Test func theSectionTitlesFigureSaysWhere() {
    #expect(SizeWording.toFree(753 * Self.mb).replacingOccurrences(of: "\u{00A0}", with: " ")
      == "about 753 MB to free on this iPhone")
  }

  // MARK: Every surface

  @Test func inICloudAppearsOnlyWhenItWasChecked() {
    for total in Self.splits where total.inCloudBytes == 0 {
      for text in Self.everyText(total) { #expect(!text.contains("iCloud"), "\(text)") }
    }
  }

  /// The guard: no text ends at the number, whatever the split.
  @Test func aSizeIsNeverBare() {
    for total in Self.splits {
      for text in Self.everyText(total) {
        guard text.lowercased().contains("about ") else { continue }
        #expect(["on this iPhone", "in iCloud", "not checked yet"].contains { text.contains($0) }, "\(text)")
      }
    }
  }

  @Test func clearedSaysWhere() {
    #expect(SizeWording.cleared(Self.total(141, 0, 0)) == "About 141 MB cleared on this iPhone")
    #expect(SizeWording.cleared(Self.total(141, 21_400, 0)) == "About 141 MB cleared on this iPhone")
    #expect(SizeWording.rest(Self.total(141, 21_400, 0)) == "Plus about 21.4 GB in iCloud.")
    #expect(SizeWording.cleared(Self.total(0, 21_400, 0)) == "About 21.4 GB cleared in iCloud")
    #expect(SizeWording.cleared(Self.total(0, 0, 5_300)) == "About 5.3 GB cleared, not checked yet")
    #expect(SizeWording.cleared(Self.total(0, 21_400, 5_300)) == "About 26.7 GB cleared, in iCloud or not checked yet")
    #expect(SizeWording.rest(Self.total(0, 21_400, 5_300)) == nil, "the title already counts all of it")
    #expect(SizeWording.cleared(CategoryTotal(count: 2, bytes: 0)) == "2 items cleared")
    #expect(SizeWording.cleared(CategoryTotal(count: 1, bytes: 0)) == "1 item cleared")
  }

  static func everyText(_ total: CategoryTotal) -> [String] {
    [SizeWording.card(total), SizeWording.cleared(total), SizeWording.rest(total)]
      .compactMap { $0 }
  }
}
