import Commit
import Overview
import SwiftUI

/// Pick photos to delete from a grid: tap one, drag across several, take a month or everything, then the last check.
struct PickGridView: View {
  let source: PickSource
  /// After a delete, once the sheet has closed.
  var deleted: (CommitReport) -> Void = { _ in }
  @Environment(AppModel.self) private var app

  var body: some View {
    PickGridScreen(model: PickGridModel(app: app, source: source), deleted: deleted)
  }
}

struct PickGridScreen: View {
  @State var model: PickGridModel
  var deleted: (CommitReport) -> Void = { _ in }
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var request: DeleteRequest?
  @State private var fullScreen: String?

  /// Opened from the Clean up list: picks go back there instead of being deleted here.
  private var isPartOfCleanUp: Bool { if case .cleanUp = model.source { true } else { false } }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: Roll.Space.s) {
        switch model.state {
        case .loading:
          RollEmptyState(title: "Looking…", message: "Getting your photos together.", busy: true).padding(.top, 80)
        case .needsModel:
          RollEmptyState(title: "On-device AI not ready",
                         message: "This pile is found by describing it, which needs the on-device AI.")
            .padding(.top, 80)
        case .failed:
          RollEmptyState(title: "This couldn't load", message: "Go back and open it again.").padding(.top, 80)
        case .ready where model.sections.isEmpty && model.fillsAsRead && app.isReadingLibrary:
          RollEmptyState(title: "Still reading your photos", message: "They show up here as Roll reads them on this iPhone.",
                         busy: true).padding(.top, 80)
        case .ready where model.sections.isEmpty:
          RollEmptyState(title: "Nothing left here", message: "Roll checks new photos as it indexes them.").padding(.top, 80)
        case .ready:
          TrustLine(text: model.trust)
          controls
          // Each row carries its own start: iOS draws a row once more after a delete took its section away, and looking
          // the start up then would be out of range.
          ForEach(Array(zip(model.sections, model.starts)), id: \.0.id) { section, start in
            header(section)
            grid(section, start: start)
          }
        }
      }
      .padding(.horizontal, Roll.Space.page)
      .padding(.top, Roll.Space.xs)
      .padding(.bottom, Roll.Space.xl)
    }
    .rollPage()
    .navigationTitle(model.title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.visible, for: .navigationBar)
    .toolbar(.hidden, for: .tabBar)
    .safeAreaInset(edge: .bottom) { bar }
    .task { await model.start() }
    .onChange(of: app.libraryRevision) { Task { await model.libraryChanged() } }
    .fullScreenPhoto($fullScreen)
    .lastCheck($request, app: app) { report in
      model.removed(report.deleted)
      deleted(report)
    }
  }

  private var controls: some View {
    HStack(spacing: Roll.Space.s) {
      Text("\(Text(model.selection.count.formatted()).foregroundStyle(.rollInk).fontWeight(.semibold)) of \(model.selection.ids.count.formatted()) picked")
        .font(Roll.Typeface.subhead.monospacedDigit())
        .foregroundStyle(.rollInk2)
        .accessibilityIdentifier("picks.count")
      Spacer(minLength: 0)
      if model.canSort {
        RollChip(title: "Oldest first", isOn: !model.newestFirst) { model.sort(newestFirst: !model.newestFirst) }
      }
      Button(model.selection.allSelected ? "Deselect all" : "Select all") {
        withAnimation(Roll.Motion.quick) {
          if model.selection.allSelected { model.selection.deselectAll() } else { model.selection.selectAll() }
        }
      }
      .buttonStyle(.rollText)
      .accessibilityIdentifier("picks.all")
    }
  }

  @ViewBuilder private func header(_ section: PhotoSection) -> some View {
    if let title = section.title {
      let all = model.selection.containsAll(section.ids)
      HStack(alignment: .firstTextBaseline, spacing: Roll.Space.xs) {
        Text(title).font(Roll.Typeface.headline).foregroundStyle(.rollInk).accessibilityAddTraits(.isHeader)
          .fixedSize(horizontal: false, vertical: true)
        Text(section.ids.count.formatted()).font(Roll.Typeface.subhead.monospacedDigit()).foregroundStyle(.rollInk3)
        Spacer(minLength: 0)
        Button(all ? "Deselect" : "Select") {
          withAnimation(Roll.Motion.quick) { model.selection.toggle(section: section.ids) }
        }
        .buttonStyle(.rollText)
        .accessibilityLabel("\(all ? "Deselect" : "Select") \(title)")
        .accessibilityIdentifier("picks.section.\(section.id)")
      }
      .padding(.top, Roll.Space.xs)
      .padding(.bottom, -Roll.Space.s)
    }
  }

  private func grid(_ section: PhotoSection, start: Int) -> some View {
    let range = start..<(start + section.ids.count)
    return SelectableGrid(ids: section.ids, style: .delete, firstIndex: start, isSelected: model.selection.contains,
                          toggle: { model.selection.toggle($0) },
                          dragBegan: { model.selection.beginDrag(at: start + $0, in: range) },
                          dragMoved: { model.selection.continueDrag(to: start + $0) },
                          dragEnded: { model.selection.endDrag() },
                          open: { fullScreen = $0 }, aspect: model.aspect)
  }

  @ViewBuilder private var bar: some View {
    if model.state == .ready, !model.sections.isEmpty {
      if isPartOfCleanUp {
        BottomBar {
          Button("Done · \(model.selection.count.formatted()) picked") { dismiss() }
            .buttonStyle(.roll(.primary, fullWidth: true))
            .accessibilityIdentifier("picks.done")
        }
      } else {
        PickBar(ids: model.picked, bytes: model.pickedBytes, unit: model.unit) {
          request = DeleteRequest(picks: model.picked)
        }
      }
    }
  }
}

#if DEBUG
#Preview("Pick screenshots") {
  PreviewHost { NavigationStack { PickGridView(source: .screenshots) } }
}
#endif
