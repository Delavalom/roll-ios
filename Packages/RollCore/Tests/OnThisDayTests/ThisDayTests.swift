import Foundation
import OnThisDay
import Testing

struct ThisDayTests {
  static let ny = TimeZone(identifier: "America/New_York")!

  static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, zone: TimeZone = ny) -> Date {
    DayKey.calendar(zone).date(from: DateComponents(year: y, month: m, day: d, hour: h))!
  }

  @Test func earlierYearsOnlyNewestFirst() {
    let days = ThisDay.intervals(for: DayKey(year: 2026, month: 12, day: 26), oldest: Self.date(2023, 3, 1), timeZone: Self.ny)
    #expect(days.map { DayKey($0.lowerBound, timeZone: Self.ny).year } == [2025, 2024, 2023])
    #expect(days[0].contains(Self.date(2025, 12, 26, 0)) && days[0].contains(Self.date(2025, 12, 26, 23)))
    #expect(!days[0].contains(Self.date(2025, 12, 25, 23)) && !days[0].contains(Self.date(2025, 12, 27, 0)))
  }

  @Test func nothingFromThisYear() {
    #expect(ThisDay.intervals(for: DayKey(year: 2026, month: 12, day: 26), oldest: Self.date(2026, 1, 1), timeZone: Self.ny).isEmpty)
  }

  @Test func leapDayPhotosComeBackOnThe28th() {
    let common = ThisDay.intervals(for: DayKey(year: 2026, month: 2, day: 28), oldest: Self.date(2024, 1, 1), timeZone: Self.ny)
    #expect(common.contains { $0.contains(Self.date(2024, 2, 29)) })
    // In a leap year they wait for the 29th, which brings back only leap years.
    let the28th = ThisDay.intervals(for: DayKey(year: 2028, month: 2, day: 28), oldest: Self.date(2024, 1, 1), timeZone: Self.ny)
    #expect(!the28th.contains { $0.contains(Self.date(2024, 2, 29)) })
    let the29th = ThisDay.intervals(for: DayKey(year: 2028, month: 2, day: 29), oldest: Self.date(2024, 1, 1), timeZone: Self.ny)
    #expect(the29th.count == 1 && the29th[0].contains(Self.date(2024, 2, 29)))
  }

  @Test func aDayWithAClockChangeIsWhole() {
    // March 9, 2025 has 23 hours in New York.
    let days = ThisDay.intervals(for: DayKey(year: 2026, month: 3, day: 9), oldest: Self.date(2025, 1, 1), timeZone: Self.ny)
    #expect(days[0].upperBound.timeIntervalSince(days[0].lowerBound) == 23 * 3600)
  }

  @Test func daysAddAcrossMonthsAndYears() {
    #expect(DayKey(year: 2026, month: 12, day: 31).adding(days: 1) == DayKey(year: 2027, month: 1, day: 1))
    #expect(DayKey(year: 2028, month: 2, day: 28).adding(days: 1) == DayKey(year: 2028, month: 2, day: 29))
    #expect(DayKey(year: 2026, month: 1, day: 5).description == "2026-01-05")
  }

  @Test func countsReadNaturally() {
    #expect(ThisDay.countText(photos: 1, videos: 0) == "1 photo")
    #expect(ThisDay.countText(photos: 8, videos: 1) == "8 photos and 1 video")
    #expect(ThisDay.countText(photos: 0, videos: 2) == "2 videos")
    #expect(ThisDay.streakText(1) == nil)
    #expect(ThisDay.streakText(3) == "3 days in a row")
  }

  @Test func yearsReadNaturally() {
    #expect(ThisDay.yearsText([]) == "")
    #expect(ThisDay.yearsText([2019, 2019]) == "2019")
    #expect(ThisDay.yearsText([2022, 2019]) == "2019 and 2022")
    #expect(ThisDay.yearsText([2022, 2019, 2016]) == "2016, 2019 and 2022")
    #expect(ThisDay.yearsText([2014, 2015, 2019, 2022]) == "4 years, 2014 to 2022")
  }
}

struct StreakTests {
  static func day(_ d: Int) -> DayKey { DayKey(year: 2026, month: 12, day: d) }

  @Test func countsDaysInARow() {
    var streak = Streak()
    for d in 1...3 { streak.complete(today: Self.day(d)) { _ in true } }
    #expect(streak.count == 3)
    #expect(streak.current(today: Self.day(3)) { _ in true } == 3)
    // The next day isn't over: nothing is lost yet.
    #expect(streak.current(today: Self.day(4)) { _ in true } == 3)
  }

  @Test func twiceInADayCountsOnce() {
    var streak = Streak()
    streak.complete(today: Self.day(1)) { _ in true }
    streak.complete(today: Self.day(1)) { _ in true }
    #expect(streak.count == 1)
  }

  @Test func aMissedDayWithPhotosStartsOver() {
    var streak = Streak(count: 5, last: Self.day(1))
    #expect(streak.current(today: Self.day(3)) { _ in true } == 0)
    streak.complete(today: Self.day(3)) { _ in true }
    #expect(streak.count == 1)
  }

  @Test func aDayWithoutPhotosNeverBreaksIt() {
    var streak = Streak(count: 5, last: Self.day(1))
    #expect(streak.current(today: Self.day(4)) { _ in false } == 5)
    streak.complete(today: Self.day(4)) { _ in false }
    #expect(streak.count == 6)
  }

  @Test func theClockGoingBackKeepsIt() {
    var streak = Streak(count: 5, last: Self.day(10))
    #expect(streak.current(today: Self.day(9)) { _ in true } == 5)
    streak.complete(today: Self.day(9)) { _ in true }
    #expect(streak == Streak(count: 5, last: Self.day(10)))
  }

  @Test func aVeryLongGapEndsItWithoutLookingForever() {
    var asked = 0
    let old = Streak(count: 5, last: DayKey(year: 2016, month: 1, day: 1))
    #expect(old.current(today: Self.day(1)) { _ in asked += 1; return false } == 0)
    #expect(asked == Streak.longestGap)
  }
}

struct WidgetStoreTests {
  /// An edited photo or a sharper copy is a new file; the same photo isn't.
  @Test func thePictureNameFollowsTheEditAndTheQuality() {
    let day = DayKey(year: 2026, month: 12, day: 26)
    func name(_ modified: Double?, preview: Bool = false) -> String {
      WidgetSnapshot.pictureName(day: day, id: "ABC/L0/001", modified: modified, isPreview: preview)
    }
    #expect(name(100.25) == name(100.25))
    #expect(name(100.25) != name(100.75))
    #expect(name(100) != name(100, preview: true))
    #expect(name(nil) != name(100))
    #expect(!name(100.25).contains("/"))
  }

  @Test func writesReadsAndDropsOldPictures() throws {
    let store = WidgetStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { store.clear() }
    #expect(store.read() == nil)
    let day = DayKey(year: 2026, month: 12, day: 26)
    let first = WidgetSnapshot(entries: [.init(day: day, count: 2, years: [2019], image: "a.jpg", imageYear: 2019)])
    try store.write(first, images: ["a.jpg": Data([1])])
    #expect(store.read() == first)
    #expect(store.imageData("a.jpg") == Data([1]))
    // Same picture, no new data: kept.
    try store.write(first, images: [:])
    #expect(store.hasImage("a.jpg"))
    let second = WidgetSnapshot(entries: [.init(day: day, count: 1, years: [2020])])
    try store.write(second, images: [:])
    #expect(!store.hasImage("a.jpg"))
    #expect(store.read()?.entry(for: day)?.count == 1)
    store.clear()
    #expect(store.read() == nil)
  }
}
