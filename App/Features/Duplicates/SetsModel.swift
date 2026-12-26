import Foundation
import Observation
import Overview
import Store

/// Duplicates or Similar shots: every set with what stays and what's marked (`SetPicks`). Choosing to keep another shot
/// is remembered; the marks themselves are only on this screen until the last check deletes them.
@Observable @MainActor
final class SetsModel {
  let kind: DuplicateGroup.Kind
  private(set) var picks = SetPicks()
  private(set) var days: [SetPicks.Day] = []
  private(set) var hasLoaded = false
  /// The sets couldn't be read: never shown as "none found".
  private(set) var failed = false
  /// Similar shots: the days picked. Nothing is at the start.
  var pickedDays: Set<String> = []
  @ObservationIgnored private var aspects: [String: CGFloat] = [:]
  /// The set where the user tried to mark the last shot that stays.
  private(set) var refused: String?

  @ObservationIgnored private let app: AppModel
  @ObservationIgnored private var saving: Task<Void, Never>?
  /// Goes up with every choice and delete here, so a load that started before one never overwrites it.
  @ObservationIgnored private var revision = 0
  /// Shots marked by hand on this visit: reading the sets again doesn't take a favorite's mark off.
  @ObservationIgnored private var markedByHand: Set<String> = []

  init(app: AppModel, kind: DuplicateGroup.Kind) {
    self.app = app
    self.kind = kind
  }

  var title: String { kind == .duplicates ? "Duplicates" : "Similar shots" }

  /// The groups the sets are made from: Home's, so index batches show up here.
  var groups: [DuplicateGroup] { app.home.summary.groups(kind) }

  func load() async {
    while await !loadOnce() {}
  }

  /// False when something was chosen or deleted meanwhile: what was read is old, so it's read again.
  private func loadOnce() async -> Bool {
    await saving?.value
    let groups = groups, started = revision, markedByHand = markedByHand
    guard let records = try? await app.repositories.liveAssetsSlim(),
          let kept = try? await DuplicateReview.kept(kind, repositories: app.repositories) else {
      // Home made the sets again: the next load is on its way, nothing failed.
      guard !Task.isCancelled else { return true }
      failed = picks.sets.isEmpty
      hasLoaded = true
      return true
    }
    // A library's worth of sets: built off the main thread.
    let built = await Task.detached {
      let members = Set(groups.lazy.flatMap(\.members))
      let byId = records.reduce(into: [String: AssetRecord]()) { if members.contains($1.id) { $0[$1.id] = $1 } }
      let picks = SetPicks(groups: groups, records: byId, kept: kept, markedByHand: markedByHand)
      return (picks, picks.days(), byId.mapValues(\.aspect))
    }.value
    guard !Task.isCancelled else { return true }
    guard revision == started else { return false }
    (picks, days, aspects) = built
    failed = false
    pickedDays.formIntersection(days.map(\.id))
    hasLoaded = app.home.hasLoaded
    return true
  }

  func aspect(_ id: String) -> CGFloat { aspects[id] ?? 1 }

  func toggle(_ id: String, in set: SetPicks.PhotoSet) {
    guard picks.toggle(id, in: set) else {
      refused = set.id
      return
    }
    refused = nil
    revision += 1
    if picks.isMarked(id) { markedByHand.insert(id) } else { markedByHand.remove(id) }
    let kept = picks.keptToSave(in: set), members = set.members, kind = kind, repositories = app.repositories
    let previous = saving
    saving = Task {
      await previous?.value
      try? await DuplicateReview.saveKept(kept, members: members, kind: kind, repositories: repositories)
    }
  }

  /// After a delete: finished sets leave the screen at once (Home's next scan agrees a few seconds later).
  func removed(_ ids: [String]) {
    revision += 1
    picks.remove(ids)
    days = picks.refreshed(days)
    pickedDays.formIntersection(days.map(\.id))
  }

  // MARK: Days

  func isPicked(_ day: SetPicks.Day) -> Bool { pickedDays.contains(day.id) }

  func toggle(_ day: SetPicks.Day) {
    if pickedDays.remove(day.id) == nil { pickedDays.insert(day.id) }
  }

  var allDaysPicked: Bool { !days.isEmpty && pickedDays.count == days.count }

  /// What the delete button takes: every marked copy, or the marked shots of the picked days.
  var marked: [String] {
    kind == .duplicates ? picks.marked() : picks.marked(in: days.filter(isPicked).flatMap(\.sets))
  }

  /// "Tue, June 4"; the year too when it isn't this one.
  static func title(_ day: SetPicks.Day, now: Date = .now) -> String {
    guard let date = day.date else { return "No date" }
    let style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.wide).day()
    return date.formatted(Calendar.current.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
  }
}
