import Foundation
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
    again = true
    if let running { return await running.value }
    let task = Task {
      while again {
        again = false
        await load(canRead: canRead)
      }
      running = nil
    }
    running = task
    await task.value
  }

  private func load(canRead: Bool) async {
    let source = OnThisDay(repositories: repositories), day = DayKey(.now)
    guard canRead else {
      today = OnThisDay.Day(day: day)
      if hasWidget { WidgetStore.shared()?.clear() }
      return
    }
    guard let loaded = try? await source.load(day) else { return }
    var stored = storedStreak
    // The days the streak has to look back over, then the widget's days ahead.
    var days: [DayKey: OnThisDay.Day] = [day: loaded]
    var ask = (1..<WidgetSnapshot.daysAhead).map { day.adding(days: $0) }
    if var past = stored.last?.adding(days: 1) {
      while past < day, ask.count < WidgetSnapshot.daysAhead + Streak.longestGap {
        ask.append(past)
        past = past.adding(days: 1)
      }
    }
    for other in ask { days[other] = try? await source.load(other) }
    let hadPhotos: (DayKey) -> Bool = { days[$0]?.rows.isEmpty == false }
    if loaded.isDone {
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
        let name = "\(day.day)-\(pick.id.prefix(36)).jpg"
        if !store.hasImage(name), let image = await thumbnails.image(for: pick.id, side: Self.pictureSide) {
          pictures[name] = UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
        }
        if store.hasImage(name) || pictures[name] != nil {
          entry.image = name
          entry.imageYear = OnThisDay.year(of: pick)
        }
      }
      entries.append(entry)
    }
    let snapshot = WidgetSnapshot(entries: entries)
    guard snapshot != store.read() || !pictures.isEmpty else { return }
    guard (try? store.write(snapshot, images: pictures)) != nil else { return }
    WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.widgetKind)
  }

  private static func widgetIsInstalled() async -> Bool {
    await withCheckedContinuation { done in
      WidgetCenter.shared.getCurrentConfigurations { result in
        done.resume(returning: (try? result.get())?.contains { $0.kind == WidgetStore.widgetKind } ?? false)
      }
    }
  }
}
