import Foundation

/// A calendar day as people mean it ("2026-12-26" where they are), so a streak or a widget entry doesn't move when the
/// time zone does. Always Gregorian: "this day in 2019" is the same day whatever calendar the iPhone shows.
public struct DayKey: Codable, Hashable, Sendable, Comparable, CustomStringConvertible {
  public var year: Int
  public var month: Int
  public var day: Int

  public init(year: Int, month: Int, day: Int) {
    self.year = year; self.month = month; self.day = day
  }

  public init(_ date: Date, timeZone: TimeZone = .current) {
    let parts = Self.calendar(timeZone).dateComponents([.year, .month, .day], from: date)
    self.init(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
  }

  public static func calendar(_ timeZone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
  }

  /// The day's first moment (some days start at 1 am: a clock change at midnight).
  public func start(timeZone: TimeZone = .current) -> Date {
    let calendar = Self.calendar(timeZone)
    let noon = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    return calendar.startOfDay(for: noon)
  }

  public func adding(days: Int) -> DayKey {
    let utc = TimeZone(identifier: "UTC") ?? .current
    let noon = start(timeZone: utc).addingTimeInterval(12 * 3600)
    return DayKey(noon.addingTimeInterval(Double(days) * 86_400), timeZone: utc)
  }

  public static func < (a: DayKey, b: DayKey) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

  public var description: String {
    func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
    return "\(year)-\(two(month))-\(two(day))"
  }

  static func isLeap(_ year: Int) -> Bool { year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) }
}

/// "On this day": the photos taken on today's date in earlier years.
public enum ThisDay {
  /// The start and end of each matching day, newest year first, down to `oldest`. In a year without a February 29,
  /// the 28th also brings back the photos taken on a 29th, so they aren't skipped three years out of four.
  public static func intervals(for day: DayKey, oldest: Date, timeZone: TimeZone = .current) -> [Range<Date>] {
    let first = DayKey(oldest, timeZone: timeZone).year
    guard first < day.year else { return [] }
    var out: [Range<Date>] = []
    for year in (first..<day.year).reversed() {
      var days: [DayKey] = []
      if !(day.month == 2 && day.day == 29) || DayKey.isLeap(year) {
        days.append(DayKey(year: year, month: day.month, day: day.day))
      }
      if day.month == 2, day.day == 28, !DayKey.isLeap(day.year), DayKey.isLeap(year) {
        days.append(DayKey(year: year, month: 2, day: 29))
      }
      for match in days {
        out.append(match.start(timeZone: timeZone)..<match.adding(days: 1).start(timeZone: timeZone))
      }
    }
    return out
  }

  /// "1 photo", "8 photos", "2 videos", "8 photos and 2 videos".
  public static func countText(photos: Int, videos: Int) -> String {
    let p = "\(photos.formatted()) \(photos == 1 ? "photo" : "photos")"
    let v = "\(videos.formatted()) \(videos == 1 ? "video" : "videos")"
    if videos == 0 { return p }
    return photos == 0 ? v : "\(p) and \(v)"
  }

  /// "3 days in a row"; nil until there's a row to speak of.
  public static func streakText(_ days: Int) -> String? { days >= 2 ? "\(days.formatted()) days in a row" : nil }

  /// "2019", "2019 and 2022", "2016, 2019 and 2022", "5 years, 2014 to 2022".
  public static func yearsText(_ years: [Int]) -> String {
    let sorted = Array(Set(years)).sorted()
    switch sorted.count {
    case 0: return ""
    case 1: return "\(sorted[0])"
    case 2, 3: return sorted.dropLast().map(String.init).joined(separator: ", ") + " and \(sorted[sorted.count - 1])"
    default: return "\(sorted.count) years, \(sorted[0]) to \(sorted[sorted.count - 1])"
    }
  }
}

/// Days in a row the person went through their "On this day" photos. A plain count: nothing reminds, warns or counts
/// down, and a day with no photos to swipe doesn't break it (up to `longestGap` in a row).
public struct Streak: Codable, Equatable, Sendable {
  /// A gap longer than this ends the streak without looking further.
  public static let longestGap = 60

  public private(set) var count: Int
  public private(set) var last: DayKey?

  public init(count: Int = 0, last: DayKey? = nil) {
    self.count = count; self.last = last
  }

  /// The count to show on `today`: 0 once a day that had photos went by unseen.
  public func current(today: DayKey, hadPhotos: (DayKey) -> Bool) -> Int {
    guard let last else { return 0 }
    // Same day, or the clock (or the traveller) went back: still going.
    guard last < today else { return count }
    var day = last.adding(days: 1), gap = 0
    while day < today {
      gap += 1
      if gap > Self.longestGap || hadPhotos(day) { return 0 }
      day = day.adding(days: 1)
    }
    return count
  }

  /// `today` was gone through. Doing it twice counts once.
  public mutating func complete(today: DayKey, hadPhotos: (DayKey) -> Bool) {
    if let last, last >= today { return }
    count = current(today: today, hadPhotos: hadPhotos) + 1
    last = today
  }
}
