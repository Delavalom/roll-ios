import Foundation
import Observation
import Overview
import Ranking
import Store

/// What a pick grid shows.
enum PickSource: Hashable {
  /// Every screenshot by month, without those kept in the Screenshots pile (Home doesn't count them either).
  case screenshots
  /// A search's matches, by event when the answer has them.
  case matches([PhotoSection])
  /// A pile's likely matches (weaker ones are left to swiping).
  case pile(SwipefileRecord)
  /// A kind on the Clean up list: starts with everything picked, to look through and let some stay.
  case cleanUp(CleanUpKind)

  func hash(into hasher: inout Hasher) {
    switch self {
    case .screenshots: hasher.combine(0)
    case .matches(let sections): hasher.combine(sections.first?.ids.first)
    case .pile(let pile): hasher.combine(pile.id)
    case .cleanUp(let kind): hasher.combine(kind)
    }
  }
}

/// A grid of photos to pick for deleting: its sections, what's picked and how much that is. Nothing is picked at the
/// start except on the Clean up list, where the whole kind was ticked.
@Observable @MainActor
final class PickGridModel {
  /// Cards read from a pile for its grid.
  static let pileLimit = 1_000

  enum State { case loading, ready, needsModel, failed }

  let source: PickSource
  private(set) var state: State = .loading
  private(set) var sections: [PhotoSection] = []
  /// Where each section starts in `selection.ids`.
  private(set) var starts: [Int] = []
  var selection = GridSelection(ids: [])
  private(set) var newestFirst = true

  @ObservationIgnored private let app: AppModel
  private var records: [String: AssetRecord] = [:]
  @ObservationIgnored private var reloading = false
  @ObservationIgnored private var changed = false

  init(app: AppModel, source: PickSource) {
    self.app = app
    self.source = source
  }

  var title: String {
    switch source {
    case .screenshots: "Screenshots"
    case .matches: "Pick to delete"
    case .pile(let pile): pile.name
    case .cleanUp(let kind): kind.title
    }
  }

  /// What the screen promises, above the grid.
  var trust: String {
    switch source {
    case .screenshots, .pile: "Only what you mark gets deleted."
    case .matches: "Search can be wrong, so you choose what goes."
    case .cleanUp(.veryBlurry): "Favorites are never picked for you. Tap a photo to keep it."
    case .cleanUp: "All from over a year ago, no favorites. Tap one to keep it."
    }
  }

  /// Sorting by date only where the sections are dates.
  var canSort: Bool { source == .screenshots || source == .cleanUp(.oldScreenshots) }

  var unit: (one: String, many: String) {
    if source == .screenshots || source == .cleanUp(.oldScreenshots) { return ("screenshot", "screenshots") }
    return selection.selected.contains(where: { records[$0]?.mediaType == 2 }) ? ("item", "items") : ("photo", "photos")
  }

  var picked: [String] { selection.ordered }
  var pickedBytes: Int64 { bytes(of: selection.selected) }
  func bytes(of ids: some Sequence<String>) -> Int64 { ids.reduce(0) { $0 + (records[$1]?.estBytes ?? 0) } }

  func aspect(_ id: String) -> CGFloat { records[id]?.aspect ?? 1 }

  /// The first load, and once more if photos were read meanwhile and it found nothing.
  func start() async {
    guard state != .ready else { return }
    changed = false
    await load()
    if changed { await libraryChanged() }
  }

  /// Its photos come from the library as it's read; a search's matches are fixed when opened.
  var fillsAsRead: Bool {
    switch source {
    case .screenshots, .pile, .cleanUp: true
    case .matches: false
    }
  }

  /// More photos were read: a grid that opened empty looks again, one load at a time. One with photos stays as it is
  /// under the user's picks.
  func libraryChanged() async {
    changed = true
    guard fillsAsRead, state == .ready, !reloading else { return }
    reloading = true
    while changed, sections.isEmpty {
      changed = false
      await load()
      if state == .failed { state = .ready }  // the next change tries again
    }
    reloading = false
  }

  func load() async {
    do {
      let found: [AssetRecord]
      switch source {
      case .screenshots:
        let kept = try await KeptPhotos.load(app.repositories)
        found = try await app.repositories.liveAssetsSlim().filter {
          Preset.screenshots.candidateFilter($0) && !kept.contains($0.id, in: .screenshots)
        }
      case .cleanUp(let kind):
        let all = try await app.repositories.liveAssetsSlim(), kept = try await KeptPhotos.loadForMarking(app.repositories)
        found = kind == .veryBlurry ? CleanUpKind.veryBlurry(all, kept: kept) : CleanUpKind.oldScreenshots(all, kept: kept)
      case .matches(let sections):
        found = try await app.repositories.assets(ids: sections.flatMap(\.ids)).filter { !$0.deleted }
      case .pile(let pile):
        guard let deck = app.deck(for: pile) else { state = .needsModel; return }
        let ids = try await deck.candidates(for: pile, limit: Self.pileLimit, excluding: []).filter { !$0.lowConfidence }.map(\.id)
        let byId = try await app.repositories.assets(ids: ids).reduce(into: [:]) { $0[$1.id] = $1 }
        found = ids.compactMap { byId[$0] }.filter { !$0.deleted }
      }
      // Also when it opened before its photos were read: they come picked, like the rest of the kind.
      let startsPicked = state == .loading || sections.isEmpty
      records = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
      if case .cleanUp = source, startsPicked {
        arrange(found)
        selection.selectAll()
      } else {
        arrange(found)
      }
      state = .ready
    } catch {
      if !Task.isCancelled { state = .failed }
    }
  }

  func sort(newestFirst: Bool) {
    self.newestFirst = newestFirst
    arrange(Array(records.values))
  }

  /// After a delete: what went leaves the grid.
  func removed(_ ids: [String]) {
    let gone = Set(ids)
    for id in gone { records[id] = nil }
    show(sections.compactMap { section in
      let left = section.ids.filter { !gone.contains($0) }
      return left.isEmpty ? nil : PhotoSection(id: section.id, title: section.title, ids: left)
    })
  }

  private func arrange(_ found: [AssetRecord]) {
    switch source {
    case .screenshots, .cleanUp(.oldScreenshots):
      show(PhotoSection.months(found, newestFirst: newestFirst))
    case .matches(let sections):
      show(sections.compactMap { section in
        let live = section.ids.filter { records[$0] != nil }
        return live.isEmpty ? nil : PhotoSection(id: section.id, title: section.title, ids: live)
      })
    case .pile, .cleanUp:
      show(found.isEmpty ? [] : [PhotoSection(id: "all", title: nil, ids: found.map(\.id))])
    }
  }

  private func show(_ sections: [PhotoSection]) {
    self.sections = sections
    var start = 0
    starts = sections.map { section in
      defer { start += section.ids.count }
      return start
    }
    selection.show(sections.flatMap(\.ids))
  }
}

extension AssetRecord {
  /// Width over height; 1 when it isn't known.
  nonisolated var aspect: CGFloat {
    guard let pixelW, let pixelH, pixelW > 0, pixelH > 0 else { return 1 }
    return CGFloat(pixelW) / CGFloat(pixelH)
  }
}
