import Commit
import Observation
import Overview
import SwiftUI

/// Clean up: a checklist of what's safest to delete. The user ticks what should go, looks inside any of it, and one
/// button takes it all to the last check.
struct CleanUpView: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    CleanUpScreen(model: CleanUpModel(app: app))
  }
}

@Observable @MainActor
final class CleanUpModel {
  let duplicates: SetsModel
  let similar: SetsModel
  let screenshots: PickGridModel
  let blurry: PickGridModel
  var ticked = Set(CleanUpKind.allCases.filter(\.startsTicked))
  private(set) var hasLoaded = false
  @ObservationIgnored private let app: AppModel

  init(app: AppModel) {
    self.app = app
    duplicates = SetsModel(app: app, kind: .duplicates)
    similar = SetsModel(app: app, kind: .similarShots)
    screenshots = PickGridModel(app: app, source: .cleanUp(.oldScreenshots))
    blurry = PickGridModel(app: app, source: .cleanUp(.veryBlurry))
  }

  /// Home's groups: the sets follow them.
  var groups: [DuplicateGroup] { duplicates.groups + similar.groups }

  func load() async {
    await duplicates.load()
    await similar.load()
    if screenshots.state != .ready { await screenshots.load() }
    if blurry.state != .ready { await blurry.load() }
    hasLoaded = app.home.hasLoaded
  }

  /// More photos were read: the kinds that were empty look again. One with photos stays as it is under the user's picks.
  func libraryChanged() async {
    await screenshots.libraryChanged()
    await blurry.libraryChanged()
  }

  /// What a kind would delete, after looking inside. Similar shots are taken whole here, not by day.
  func picks(_ kind: CleanUpKind) -> [String] {
    switch kind {
    case .duplicates: duplicates.picks.marked()
    case .similarShots: similar.picks.marked()
    case .oldScreenshots: screenshots.picked
    case .veryBlurry: blurry.picked
    }
  }

  func total(_ kind: CleanUpKind) -> CategoryTotal {
    let ids = picks(kind)
    return switch kind {
    case .duplicates: duplicates.picks.totals(of: ids)
    case .similarShots: similar.picks.totals(of: ids)
    case .oldScreenshots: CategoryTotal(count: ids.count, bytes: screenshots.pickedBytes)
    case .veryBlurry: CategoryTotal(count: ids.count, bytes: blurry.pickedBytes)
    }
  }

  /// Every ticked kind's picks, each photo once: one can be a blurry duplicate.
  var chosen: (ids: [String], bytes: Int64) {
    var seen = Set<String>(), ids: [String] = [], bytes: Int64 = 0
    for kind in CleanUpKind.allCases where ticked.contains(kind) {
      let fresh = picks(kind).filter { seen.insert($0).inserted }
      ids += fresh
      let size: Int64 = switch kind {
      case .duplicates: duplicates.picks.totals(of: fresh).bytes
      case .similarShots: similar.picks.totals(of: fresh).bytes
      case .oldScreenshots: screenshots.bytes(of: fresh)
      case .veryBlurry: blurry.bytes(of: fresh)
      }
      bytes += size
    }
    return (ids, bytes)
  }

  /// The chosen ones that go only because another shot stays: not also ticked as an old screenshot or very blurry.
  var copies: Set<String> {
    func ids(_ kinds: [CleanUpKind]) -> Set<String> { Set(kinds.filter(ticked.contains).flatMap(picks)) }
    return ids([.duplicates, .similarShots]).subtracting(ids([.oldScreenshots, .veryBlurry]))
  }

  func fan(_ kind: CleanUpKind) -> [String] {
    switch kind {
    case .duplicates: duplicates.picks.sets.prefix(3).map(\.keeper)
    case .similarShots: similar.picks.sets.prefix(3).map(\.keeper)
    case .oldScreenshots: Array(screenshots.selection.ids.prefix(3))
    case .veryBlurry: Array(blurry.selection.ids.prefix(3))
    }
  }

  func failed(_ kind: CleanUpKind) -> Bool {
    switch kind {
    case .duplicates: duplicates.failed
    case .similarShots: similar.failed
    case .oldScreenshots: screenshots.state == .failed
    case .veryBlurry: blurry.state == .failed
    }
  }

  func toggle(_ kind: CleanUpKind) {
    if ticked.remove(kind) == nil { ticked.insert(kind) }
  }

  func removed(_ ids: [String]) {
    duplicates.removed(ids)
    similar.removed(ids)
    screenshots.removed(ids)
    blurry.removed(ids)
  }
}

private struct CleanUpScreen: View {
  @State var model: CleanUpModel
  @Environment(AppModel.self) private var app
  @State private var request: DeleteRequest?
  @State private var inside: CleanUpKind?

  var body: some View {
    let chosen = model.chosen
    ScrollView {
      VStack(alignment: .leading, spacing: Roll.Space.s) {
        Text("Tick what should go").rollTitle().accessibilityAddTraits(.isHeader)
        TrustLine(text: "One photo of every set stays. Favorites are never picked for you.")
          .padding(.bottom, Roll.Space.xxs)
        if model.hasLoaded {
          ForEach(CleanUpKind.allCases) { kind in row(kind) }
        } else {
          RollEmptyState(title: "Looking…", message: "Counting what you could clear.", busy: true).padding(.top, 40)
        }
      }
      .padding(.horizontal, Roll.Space.page)
      .padding(.top, Roll.Space.xs)
      .padding(.bottom, Roll.Space.xl)
    }
    .rollPage()
    .navigationTitle("Clean up")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .safeAreaInset(edge: .bottom) {
      if model.hasLoaded {
        PickBar(ids: chosen.ids, bytes: chosen.bytes, unit: ("photo", "photos")) {
          let sets = model.ticked.contains(.duplicates) || model.ticked.contains(.similarShots)
          request = DeleteRequest(picks: chosen.ids, stays: sets ? "One photo of every set stays." : nil, copies: model.copies)
        }
      }
    }
    .task(id: model.groups) { await model.load() }
    .task(id: app.home.hasLoaded) { if app.home.hasLoaded, !model.hasLoaded { await model.load() } }
    .onChange(of: app.libraryRevision) { Task { await model.libraryChanged() } }
    .navigationDestination(item: $inside, destination: look)
    .lastCheck($request, app: app) { model.removed($0.deleted) }
  }

  private func row(_ kind: CleanUpKind) -> some View {
    let total = model.total(kind)
    let detail: String = switch kind {
    case .duplicates: "extra \(total.count == 1 ? "copy" : "copies")"
    case .similarShots: "extra \(total.count == 1 ? "shot" : "shots")"
    case .oldScreenshots: "from over a year ago"
    case .veryBlurry: total.count == 1 ? "photo" : "photos"
    }
    return PickRow(fan: model.fan(kind), symbol: "sparkles.rectangle.stack", title: kind.title,
                   detail: model.failed(kind) ? "Couldn't load" : total.count == 0 ? (!model.fan(kind).isEmpty ? "All stay" : app.isReadingLibrary ? "Still reading your photos" : "None found")
                     : "\(total.count.formatted()) \(detail) · \(ByteFormat.about(total.bytes))",
                   isOn: model.ticked.contains(kind) && total.count > 0, isEmpty: model.fan(kind).isEmpty,
                   identifier: "cleanup.\(kind.rawValue)",
                   toggle: { model.toggle(kind) }, look: { inside = kind })
  }

  @ViewBuilder private func look(_ kind: CleanUpKind) -> some View {
    switch kind {
    case .duplicates: CleanUpSets(model: model.duplicates)
    case .similarShots: CleanUpSets(model: model.similar)
    case .oldScreenshots: PickGridScreen(model: model.screenshots)
    case .veryBlurry: PickGridScreen(model: model.blurry)
    }
  }
}

/// The sets of a kind, looked at from the checklist: choices count there, nothing is deleted here.
private struct CleanUpSets: View {
  let model: SetsModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let count = model.picks.marked().count
    ScrollView {
      SetsList(model: model, sets: model.picks.sets, trust: "Every set keeps one photo. Tap a copy to keep it too.")
        .padding(.horizontal, Roll.Space.page)
        .padding(.top, Roll.Space.xs)
        .padding(.bottom, Roll.Space.xl)
    }
    .rollPage()
    .navigationTitle(model.title)
    .navigationBarTitleDisplayMode(.inline)
    .safeAreaInset(edge: .bottom) {
      BottomBar {
        Button("Done · \(count.formatted()) picked") { dismiss() }
          .buttonStyle(.roll(.primary, fullWidth: true))
          .accessibilityIdentifier("picks.done")
      }
    }
  }
}

#if DEBUG
#Preview("Clean up") {
  PreviewHost { NavigationStack { CleanUpView() } }
}
#endif
