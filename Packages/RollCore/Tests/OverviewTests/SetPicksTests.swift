import Foundation
import Overview
@testable import Ranking
import Store
import Testing

private func photo(_ id: String, created: Double? = 0, fav: Bool = false, bytes: Int64 = 10, blur: Double? = nil,
                   subtypes: Int = 0, aesthetic: Double? = nil, side: Int? = 300, analysed: Bool = true) -> AssetRecord {
  AssetRecord(id: id, mediaType: 1, subtypes: subtypes, created: created, isFavorite: fav, estBytes: bytes,
              signalsDone: analysed, blur: blur, aesthetic: aesthetic, previewSide: side)
}

private func byId(_ r: [AssetRecord]) -> [String: AssetRecord] { Dictionary(uniqueKeysWithValues: r.map { ($0.id, $0) }) }

private func group(_ members: [String], keeper: String) -> DuplicateGroup {
  DuplicateGroup(id: members[0], members: members, keeper: keeper, kind: .duplicates, reclaimableBytes: 0)
}

private let utc: Calendar = {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: "UTC")!
  return c
}()

struct SetPicksTests {
  @Test func everyCopyIsMarkedAndTheKeeperStays() {
    let picks = SetPicks(groups: [group(["a", "b", "c"], keeper: "b"), group(["x", "y"], keeper: "x")],
                         records: byId(["a", "b", "c", "x", "y"].map { photo($0) }))
    #expect(picks.sets.map(\.members) == [["b", "a", "c"], ["x", "y"]])
    #expect(picks.marked() == ["a", "c", "y"])
    #expect(picks.totals(of: picks.marked()) == CategoryTotal(count: 3, bytes: 30))
  }

  @Test func favoritesAreNeverMarkedByRoll() {
    let picks = SetPicks(groups: [group(["a", "b", "c"], keeper: "a")],
                         records: byId([photo("a", fav: true), photo("b", fav: true), photo("c")]))
    #expect(picks.marked() == ["c"])
  }

  @Test func aFavoriteMadeAfterAChoiceStaysToo() {
    let records = byId([photo("a"), photo("b"), photo("c", fav: true), photo("d")])
    let picks = SetPicks(groups: [group(["a", "b", "c", "d"], keeper: "a")], records: records, kept: ["b"])
    #expect(picks.marked() == ["a", "d"])
  }

  @Test func aFavoriteMarkedByHandStaysMarkedWhenTheSetsAreReadAgain() {
    let groups = [group(["a", "b"], keeper: "a")], records = byId([photo("a"), photo("b", fav: true)])
    var picks = SetPicks(groups: groups, records: records)
    let set = picks.sets[0]
    picks.toggle("b", in: set)
    let saved = picks.keptToSave(in: set)
    #expect(SetPicks(groups: groups, records: records, kept: saved, markedByHand: ["b"]).marked() == ["b"])
    // The next visit starts careful again.
    #expect(SetPicks(groups: groups, records: records, kept: saved).marked().isEmpty)
    // Marked by hand never leaves a set with nothing that stays.
    #expect(SetPicks(groups: groups, records: records, markedByHand: ["a", "b"]).marked().isEmpty)
  }

  @Test func theLastShotThatStaysCantBeMarked() {
    var picks = SetPicks(groups: [group(["a", "b"], keeper: "a")], records: byId([photo("a"), photo("b")]))
    let set = picks.sets[0]
    let refused = picks.toggle("a", in: set)
    #expect(!refused && picks.marked() == ["b"])
    // Keep the other one instead: let it stay, then mark the first.
    picks.toggle("b", in: set)
    #expect(picks.marked().isEmpty)
    picks.toggle("a", in: set)
    #expect(picks.marked() == ["a"])
    #expect(picks.keptToSave(in: set) == ["b"])
    let stranger = picks.toggle("stranger", in: set)
    #expect(!stranger)
  }

  @Test func onlyChoicesThatDifferAreRememberedAndTheyComeBack() {
    let groups = [group(["a", "b", "c"], keeper: "a")], records = byId(["a", "b", "c"].map { photo($0) })
    var picks = SetPicks(groups: groups, records: records)
    let set = picks.sets[0]
    #expect(picks.keptToSave(in: set).isEmpty)
    picks.toggle("b", in: set)
    let saved = picks.keptToSave(in: set)
    #expect(saved == ["a", "b"])
    #expect(SetPicks(groups: groups, records: records, kept: saved).marked() == ["c"])
    picks.toggle("b", in: set)
    #expect(picks.keptToSave(in: set).isEmpty)
  }

  @Test func aSetThatLostItsShotsIsDropped() {
    let picks = SetPicks(groups: [group(["a", "b"], keeper: "a")], records: byId([photo("a")]))
    #expect(picks.sets.isEmpty && picks.marked().isEmpty)
    // The keeper left: another shot is kept.
    let other = SetPicks(groups: [group(["a", "b", "c"], keeper: "a")], records: byId([photo("b"), photo("c")]))
    #expect(other.marked().count == 1)
  }

  @Test func aShotEditedSinceItWasAnalysedIsNoCopy() {
    let picks = SetPicks(groups: [group(["a", "b", "c"], keeper: "a"), group(["x", "y"], keeper: "x")],
                         records: byId([photo("a"), photo("b", analysed: false), photo("c"), photo("x"),
                                        photo("y", analysed: false)]))
    #expect(picks.sets.map(\.members) == [["a", "c"]])
    #expect(picks.marked() == ["c"])
  }

  @Test func deletedShotsLeaveAndFinishedSetsGo() {
    var picks = SetPicks(groups: [group(["a", "b", "c"], keeper: "a"), group(["x", "y"], keeper: "x")],
                         records: byId(["a", "b", "c", "x", "y"].map { photo($0) }))
    picks.remove(["b", "y"])
    #expect(picks.sets.map(\.members) == [["a", "c"]])
    #expect(picks.marked() == ["c"])
    picks.remove(["a"])
    #expect(picks.sets.isEmpty)
  }

  @Test func daysPutTheMostToFreeFirstAndUndatedLast() {
    let day: Double = 86_400
    let picks = SetPicks(
      groups: [group(["n1", "n2"], keeper: "n1"), group(["a1", "a2"], keeper: "a1"), group(["b1", "b2"], keeper: "b1"),
               group(["b3", "b4"], keeper: "b3")],
      records: byId([photo("n1", created: nil), photo("n2", created: nil, bytes: 999),
                     photo("a1", created: day), photo("a2", created: day, bytes: 15),
                     photo("b1", created: 2 * day), photo("b2", created: 2 * day),
                     photo("b3", created: 3 * day - 1), photo("b4", created: 3 * day - 1)]))
    let days = picks.days(calendar: utc)
    #expect(days.map { $0.sets.map(\.id) } == [["b1", "b3"], ["a1"], ["n1"]])
    #expect(days.last?.date == nil)
    #expect(picks.marked(in: days[0].sets) == ["b2", "b4"])

    var after = picks
    after.remove(["b2", "a2"])
    #expect(after.refreshed(days).map { $0.sets.map(\.id) } == [["b3"], ["n1"]])
  }
}

struct PhotoSectionTests {
  @Test func monthsInBothOrdersWithUndatedLast() {
    let january: Double = 1_704_067_200, february: Double = 1_706_745_600  // 2024-01-01, 2024-02-01 UTC
    let records = [photo("j1", created: january), photo("j2", created: january + 5), photo("f", created: february),
                   photo("none", created: nil)]
    let newest = PhotoSection.months(records, calendar: utc, locale: Locale(identifier: "en_US"))
    #expect(newest.map(\.title) == ["February 2024", "January 2024", "No date"])
    #expect(newest.map(\.ids) == [["f"], ["j2", "j1"], ["none"]])
    let oldest = PhotoSection.months(records, newestFirst: false, calendar: utc, locale: Locale(identifier: "en_US"))
    #expect(oldest.flatMap(\.ids) == ["j1", "j2", "f", "none"])
  }

  @Test func anUnclearAnswerOffersItsClosestPhotos() {
    var answer = FindAnswer()
    answer.nothingFound = true
    #expect(PhotoSection.events(answer).isEmpty)
    answer.closest = ["x", "y"]
    #expect(PhotoSection.events(answer).map(\.ids) == [["x", "y"]])
  }

  @Test func anAnswersEventsCoverEveryMatchOnce() {
    var answer = FindAnswer()
    answer.strong = ["a", "b", "c"]
    #expect(PhotoSection.events(answer).map(\.ids) == [["a", "b", "c"]])
    #expect(PhotoSection.events(answer)[0].title == nil)
    answer.sections = [FindAnswer.Section(id: "e", eventId: "e", place: "Lisbon", dates: nil, ids: ["b", "stranger"], rest: ["r"],
                                          restNoun: "day")]
    let events = PhotoSection.events(answer)
    #expect(events.map(\.title) == ["Lisbon", "Other matches"])
    #expect(events.map(\.ids) == [["b"], ["a", "c"]])
  }
}

struct SharperShotsTests {
  @Test func countsSharpPhotosFromTheSameMinute() {
    let shots = SharperShots(records: [
      photo("blurry", created: 1_000, blur: 5), photo("before", created: 940, blur: 90), photo("after", created: 1_060, blur: 90),
      photo("late", created: 1_061, blur: 90), photo("alsoBlurry", created: 1_001, blur: 6),
      photo("screenshot", created: 1_000, blur: 90, subtypes: Preset.screenshotSubtype),
      photo("tiny", created: 1_000, blur: 90, side: 120),
      photo("alone", created: 9_000, blur: 5), photo("undated", created: nil, blur: 5),
    ])
    #expect(shots.count(near: "blurry") == 2)
    #expect(shots.note(for: "blurry") == "You have 2 sharper photos from the same minute.")
    #expect(shots.note(for: "alone") == "No sharper photo from the same minute.")
    #expect(shots.note(for: "undated") == nil && shots.note(for: "before") == nil)
  }
}

struct CleanUpKindTests {
  @Test func oldScreenshotsAreOverAYearOldAndNeverFavorites() {
    let now = Date(timeIntervalSince1970: 1_792_000_000), year: Double = 366 * 86_400, shot = Preset.screenshotSubtype
    let old = now.timeIntervalSince1970 - year
    let found = CleanUpKind.oldScreenshots([
      photo("old", created: old, subtypes: shot), photo("older", created: old - 5, subtypes: shot),
      photo("fav", created: old, fav: true, subtypes: shot), photo("new", created: old + 40 * 86_400, subtypes: shot),
      photo("undated", created: nil, subtypes: shot), photo("photo", created: old),
      photo("kept", created: old, subtypes: shot), photo("keptBlurry", created: old + 1, subtypes: shot),
    ], kept: KeptPhotos([.screenshots: ["kept"], .blurry: ["keptBlurry"]]), now: now, calendar: utc)
    #expect(found.map(\.id) == ["older", "old", "keptBlurry"])
  }

  @Test func veryBlurryIsTheWorstHalfWithoutFavorites() {
    let found = CleanUpKind.veryBlurry([photo("a", blur: 12), photo("b", blur: 2), photo("soft", blur: 13),
                                        photo("fav", fav: true, blur: 1), photo("tiny", blur: 1, side: 100),
                                        photo("kept", blur: 1)], kept: KeptPhotos([.blurry: ["kept"]]))
    #expect(found.map(\.id) == ["b", "a"])
  }

  @Test func onlyTheSafestKindsStartTicked() {
    #expect(CleanUpKind.allCases.filter(\.startsTicked) == [.duplicates, .oldScreenshots])
  }
}
