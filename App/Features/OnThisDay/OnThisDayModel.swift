import CoreGraphics
import Foundation
import Library
import Observation
import OnThisDay
import Overview
import Store
import UIKit
import WidgetKit

/// "On this day": today's photos from earlier years, how many days in a row the person went through them, and the
/// widget's snapshot. Refreshed with Home (the library changed, back from swiping, Roll came to the front).
@Observable @MainActor
final class OnThisDayModel {
  static let streakKey = "onThisDayStreak"
  /// The widget picture's longer side, in pixels: sharp on a medium widget, and small enough for its memory limit.
  static let pictureSide = 900

  private(set) var today = OnThisDay.Day(day: DayKey(.now))
  /// Days in a row, as of today.
  private(set) var streak = 0
  /// Swiped to delete (or to an album) and not applied yet, from any day.
  private(set) var queued = 0

  @ObservationIgnored let repositories: Repositories
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let thumbnails: any ThumbnailProvider
  /// Off in previews: nothing is written for the widget.
  @ObservationIgnored private let hasWidget: Bool
  @ObservationIgnored private var running: Task<Void, Never>?
  @ObservationIgnored private var again = false
  /// As of the last refresh asked for, also by one still running.
  @ObservationIgnored private var canRead = false
  /// The day's cards that couldn't be shown and were passed over.
  @ObservationIgnored private var skipped: (day: DayKey, ids: Set<String>) = (DayKey(.now), [])

  init(repositories: Repositories, defaults: UserDefaults, thumbnails: any ThumbnailProvider, hasWidget: Bool) {
    self.repositories = repositories
    self.defaults = defaults
    self.thumbnails = thumbnails
    self.hasWidget = hasWidget
  }

  /// Home shows the card while there's something to look at, or a queue to finish.
  var hasCard: Bool { !today.rows.isEmpty || queued > 0 || today.isDone }

  /// One refresh at a time; calls meanwhile fold into one more.
  func refresh(canRead: Bool) async {
    self.canRead = canRead
    again = true
    if let running { return await running.value }
    let task = Task {
      while again {
        again = false
        await load()
      }
      running = nil
    }
    running = task
    await task.value
  }

  /// After a swipe or a skip in `day`'s deck. The last one counts the day right away: Roll may not be opened again
  /// until tomorrow.
  func saw(_ event: OnThisDayDeck.Event, in day: DayKey) async {
    if case .skipped(let id) = event {
      if skipped.day != day { skipped = (day, []) }
      skipped.ids.insert(id)
    }
    guard let loaded = try? await OnThisDay(repositories: repositories).load(day), isSeen(loaded) else { return }
    await refresh(canRead: canRead)
  }

  private func isSeen(_ day: OnThisDay.Day) -> Bool {
    day.isSeen(skipped: skipped.day == day.day ? skipped.ids : [])
  }

  private func load() async {
    let source = OnThisDay(repositories: repositories), day = DayKey(.now)
    guard canRead else {
      today = OnThisDay.Day(day: day)
      if hasWidget { WidgetStore.shared()?.clear() }
      return
    }
    guard let loaded = try? await source.load(day) else { return }
    var stored = storedStreak
    // The widget's days ahead, then the days since the streak's last one, up to the first that was missed.
    var days: [DayKey: OnThisDay.Day] = [day: loaded]
    for ahead in 1..<WidgetSnapshot.daysAhead {
      let next = day.adding(days: ahead)
      days[next] = try? await source.load(next)
    }
    if var past = stored.last?.adding(days: 1) {
      var looked = 0
      while past < day, looked < Streak.longestGap {
        days[past] = try? await source.load(past)
        if days[past]?.canBeMissed == true { break }
        past = past.adding(days: 1)
        looked += 1
      }
    }
    let hadPhotos: (DayKey) -> Bool = { days[$0]?.canBeMissed == true }
    if isSeen(loaded) {
      stored.complete(today: day, hadPhotos: hadPhotos)
      storedStreak = stored
    }
    let queue = (try? await repositories.queued(for: SystemSwipefile.onThisDayId).map(\.assetId)) ?? []
    queued = ((try? await repositories.assets(ids: queue)) ?? []).filter { !$0.deleted }.count
    streak = stored.current(today: day, hadPhotos: hadPhotos)
    today = loaded
    if hasWidget {
      await updateWidget((0..<WidgetSnapshot.daysAhead).compactMap { days[day.adding(days: $0)] }, streak: stored,
                         hadPhotos: hadPhotos)
    }
  }

  private var storedStreak: Streak {
    get { defaults.data(forKey: Self.streakKey).flatMap { try? JSONDecoder().decode(Streak.self, from: $0) } ?? Streak() }
    set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.streakKey) }
  }

  // MARK: - Widget

  /// Writes the next days for the widget, only while one is on the Home Screen: otherwise no copy of a photo is kept.
  private func updateWidget(_ days: [OnThisDay.Day], streak: Streak, hadPhotos: (DayKey) -> Bool) async {
    guard let store = WidgetStore.shared() else { return }
    guard await Self.widgetIsInstalled() else { return store.clear() }
    var entries: [WidgetSnapshot.Entry] = [], pictures: [String: Data] = [:]
    for day in days {
      var entry = WidgetSnapshot.Entry(day: day.day, count: day.rows.count, countText: day.countText, years: day.years,
                                       done: day.isDone, streak: streak.current(today: day.day, hadPhotos: hadPhotos))
      if let pick = OnThisDay.pick(day.rows) {
        let picture = await picture(of: pick, day: day.day, in: store)
        if let picture {
          entry.image = picture.name
          entry.imageYear = OnThisDay.year(of: pick)
          pictures[picture.name] = picture.data
        }
      }
      entries.append(entry)
    }
    let snapshot = WidgetSnapshot(entries: entries)
    guard snapshot != store.read() || !pictures.isEmpty else { return }
    guard (try? store.write(snapshot, images: pictures)) != nil else { return }
    WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.widgetKind)
  }

  /// The photo's file, with its data unless the folder has it. The small copy iOS keeps of an original that's in
  /// iCloud stands in until the full image is on the iPhone.
  private func picture(of row: ThisDayRow, day: DayKey, in store: WidgetStore) async -> (name: String, data: Data?)? {
    func name(isPreview: Bool) -> String {
      WidgetSnapshot.pictureName(day: day, id: row.id, modified: row.modified, isPreview: isPreview)
    }
    func jpeg(_ image: CGImage) -> Data? { UIImage(cgImage: image).jpegData(compressionQuality: 0.8) }
    let sharp = name(isPreview: false), preview = name(isPreview: true)
    if store.hasImage(sharp) { return (sharp, nil) }
    switch await thumbnails.fresh(for: row.id, side: Self.pictureSide, spec: .localBest) {
    case .image(let image): return jpeg(image).map { (sharp, $0) }
    case .preview(let image): return store.hasImage(preview) ? (preview, nil) : jpeg(image).map { (preview, $0) }
    default: return store.hasImage(preview) ? (preview, nil) : nil
    }
  }

  private static func widgetIsInstalled() async -> Bool {
    await withCheckedContinuation { done in
      WidgetCenter.shared.getCurrentConfigurations { result in
        done.resume(returning: (try? result.get())?.contains { $0.kind == WidgetStore.widgetKind } ?? false)
      }
    }
  }
}
