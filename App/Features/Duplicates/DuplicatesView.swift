import Commit
import Dedupe
import Overview
import SwiftUI

/// Duplicates: every extra copy is already marked; the user checks and deletes them all at once. Similar shots: a list
/// of days, nothing picked until the user picks a day. Both end in the last check.
struct DuplicatesView: View {
  let kind: DuplicateGroup.Kind
  @Environment(AppModel.self) private var app

  var body: some View {
    if kind == .duplicates {
      DuplicateSetsScreen(model: SetsModel(app: app, kind: kind))
    } else {
      SimilarDaysScreen(model: SetsModel(app: app, kind: kind))
    }
  }
}

private struct DuplicateSetsScreen: View {
  @State var model: SetsModel
  @Environment(AppModel.self) private var app
  @State private var request: DeleteRequest?

  var body: some View {
    let total = model.picks.totals(of: model.marked)
    SetsPage(model: model) {
      SetsList(model: model, sets: model.picks.sets, trust: "Every set keeps one photo. Tap a copy to keep it too.")
    }
    .safeAreaInset(edge: .bottom) {
      if !model.picks.sets.isEmpty {
        PickBar(count: total.count, bytes: total.bytes, unit: ("copy", "copies")) {
          let marked = model.marked
          request = DeleteRequest(picks: marked, stays: "One photo of every set stays.", copies: Set(marked))
        }
      }
    }
    .lastCheck($request, app: app) { model.removed($0.deleted) }
  }
}

private struct SimilarDaysScreen: View {
  @State var model: SetsModel
  @Environment(AppModel.self) private var app
  @State private var request: DeleteRequest?
  @State private var inside: DayRoute?

  var body: some View {
    let total = model.picks.totals(of: model.marked)
    SetsPage(model: model) { DaysList(model: model, look: { inside = DayRoute(id: $0.id) }) }
      .safeAreaInset(edge: .bottom) {
        if !model.days.isEmpty {
          PickBar(count: total.count, bytes: total.bytes, unit: ("shot", "shots")) {
            let marked = model.marked
            request = DeleteRequest(picks: marked, stays: "The best shot of every set stays.", copies: Set(marked))
          }
        }
      }
      .navigationDestination(item: $inside) { DayScreen(model: model, id: $0.id) }
      .lastCheck($request, app: app) { model.removed($0.deleted) }
  }
}

struct DayRoute: Hashable, Identifiable {
  let id: String
}

/// The page around the sets or days: loading, empty, and following Home's groups.
struct SetsPage<Content: View>: View {
  let model: SetsModel
  @ViewBuilder let content: Content
  @Environment(AppModel.self) private var app

  var body: some View {
    ScrollView {
      Group {
        if model.failed {
          RollEmptyState(title: "This couldn't load", message: "Go back and open it again.").padding(.top, 80)
        } else if model.picks.sets.isEmpty {
          RollEmptyState(title: model.hasLoaded ? "No \(model.title.lowercased()) found" : "Looking…",
                         message: "Roll checks new photos as it indexes them.", busy: !model.hasLoaded)
            .padding(.top, 80)
        } else {
          content
        }
      }
      .padding(.horizontal, Roll.Space.page)
      .padding(.top, Roll.Space.xs)
      .padding(.bottom, Roll.Space.xl)
    }
    .rollPage()
    .navigationTitle(model.title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .task(id: model.groups) { await model.load() }
    .task(id: app.home.hasLoaded) { if app.home.hasLoaded, !model.hasLoaded { await model.load() } }
  }
}

/// Similar shots by day, the biggest day first.
struct DaysList: View {
  let model: SetsModel
  let look: (SetPicks.Day) -> Void

  var body: some View {
    LazyVStack(alignment: .leading, spacing: Roll.Space.s) {
      TrustLine(text: "Nothing is picked until you tap a day. The best shot of every set stays.")
      HStack {
        SectionLabel("Biggest days first")
        Spacer()
        Button(model.allDaysPicked ? "Deselect all" : "Select all") {
          withAnimation(Roll.Motion.quick) { model.pickedDays = model.allDaysPicked ? [] : Set(model.days.map(\.id)) }
        }
        .buttonStyle(.rollText)
        .accessibilityIdentifier("picks.all")
      }
      ForEach(Array(model.days.enumerated()), id: \.element.id) { index, day in
        let extra = model.picks.totals(of: model.picks.marked(in: day.sets))
        let stays = day.sets.reduce(0) { $0 + $1.members.count } - extra.count
        PickRow(fan: day.sets.prefix(3).map(\.keeper), symbol: "square.stack.3d.down.right", title: SetsModel.title(day),
                detail: "\(extra.count.formatted()) extra · keeps \(stays.formatted())\n\(ByteFormat.about(extra.bytes))",
                isOn: model.isPicked(day), identifier: "day.\(index)",
                toggle: { model.toggle(day) }, look: { look(day) })
      }
    }
  }
}

/// Inside a day: its sets, then pick it (or let it go).
struct DayScreen: View {
  let model: SetsModel
  let id: String
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let day = model.days.first { $0.id == id }
    let count = model.picks.marked(in: day?.sets ?? []).count
    ScrollView {
      SetsList(model: model, sets: day?.sets ?? [], trust: "Every set keeps one shot. Tap a shot to keep it too.")
        .padding(.horizontal, Roll.Space.page)
        .padding(.top, Roll.Space.xs)
        .padding(.bottom, Roll.Space.xl)
    }
    .rollPage()
    .navigationTitle(day.map { SetsModel.title($0) } ?? "")
    .navigationBarTitleDisplayMode(.inline)
    .safeAreaInset(edge: .bottom) {
      if let day {
        BottomBar {
          Button(model.isPicked(day) ? "Don't pick this day" : "Pick this day · \(count.formatted()) \(count == 1 ? "shot" : "shots")") {
            model.toggle(day)
            dismiss()
          }
          .buttonStyle(.roll(model.isPicked(day) ? .secondary : .primary, fullWidth: true))
          .disabled(count == 0 && !model.isPicked(day))
          .accessibilityIdentifier("day.pick")
        }
      }
    }
  }
}

/// Sets as cards, each with its shots: green "Stays" on what's kept, an ember tick on what goes.
struct SetsList: View {
  let model: SetsModel
  let sets: [SetPicks.PhotoSet]
  let trust: String
  @State private var fullScreen: String?

  var body: some View {
    LazyVStack(alignment: .leading, spacing: Roll.Space.s) {
      TrustLine(text: trust)
      SectionLabel("\(sets.count.formatted()) \(sets.count == 1 ? "set" : "sets")")
        .padding(.top, Roll.Space.xxs)
      ForEach(Array(sets.enumerated()), id: \.element.id) { index, set in
        SetCard(model: model, set: set, index: index, open: { fullScreen = $0 })
      }
    }
    .sensoryFeedback(.warning, trigger: model.refused) { _, new in new != nil }
    .fullScreenPhoto($fullScreen)
  }
}

private struct SetCard: View {
  let model: SetsModel
  let set: SetPicks.PhotoSet
  let index: Int
  let open: (String) -> Void

  /// Shots shown before "+N".
  private static let shown = 9
  private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 3)
  @State private var expanded = false

  var body: some View {
    let marked = model.picks.totals(of: model.picks.marked(in: [set]))
    VStack(alignment: .leading, spacing: Roll.Space.s) {
      LazyVGrid(columns: columns, spacing: 4) {
        ForEach(Array((expanded ? set.members : Array(set.members.prefix(Self.shown))).enumerated()), id: \.element) { i, id in
          let goes = model.picks.isMarked(id)
          Button { withAnimation(Roll.Motion.quick) { model.toggle(id, in: set) } } label: { tile(id, goes: goes) }
            .buttonStyle(PressScale())
            .photoPreview(id, aspect: model.aspect(id), open: open)
            .accessibilityLabel(goes ? "Goes" : "Stays")
            .accessibilityHint(goes ? "Tap to keep it too" : "Tap to delete it")
            .accessibilityIdentifier("set.\(index).shot.\(i)")
        }
      }
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline) { why; Spacer(minLength: Roll.Space.s); goes(marked) }
        VStack(alignment: .leading, spacing: 2) { why; goes(marked) }
      }
      if !expanded, set.members.count > Self.shown {
        Button("Show all \(set.members.count.formatted())") { withAnimation(Roll.Motion.ease) { expanded = true } }
          .buttonStyle(RollTextButtonStyle(color: .rollInk2))
      }
    }
    .rollCard(padding: Roll.Space.s)
  }

  private var why: some View {
    Text(note).font(Roll.Typeface.subhead).foregroundStyle(model.refused == set.id ? .rollInk : .rollInk2)
      .contentTransition(.opacity)
  }

  private func goes(_ total: CategoryTotal) -> some View {
    Text(total.count == 0 ? "All stay" : "\(total.count.formatted()) \(total.count == 1 ? "goes" : "go") · \(ByteFormat.about(total.bytes))")
      .font(Roll.Typeface.figure).foregroundStyle(.rollInk)
      .contentTransition(.numericText())
  }

  /// "Kept: largest", while the keeper is Roll's choice.
  private var note: String {
    if model.refused == set.id { return "One always stays. Keep another first." }
    if model.picks.isMarked(set.keeper) { return "Kept: your pick" }
    return switch set.reason {
    case nil: "One stays"
    case .favorite: "Kept: your favorite"
    case .bestLooking: "Kept: best-looking"
    case .largest: "Kept: largest"
    case .newest: "Kept: newest"
    }
  }

  private func tile(_ id: String, goes: Bool) -> some View {
    Color.clear
      .aspectRatio(1, contentMode: .fit)
      .overlay { Thumbnail(id: id, side: 400).opacity(goes ? 0.55 : 1) }
      .clipShape(RoundedRectangle(cornerRadius: Roll.Radius.cell, style: .continuous))
      .overlay {
        if !goes {
          RoundedRectangle(cornerRadius: Roll.Radius.cell, style: .continuous).strokeBorder(.rollKeep, lineWidth: 2.5)
        }
      }
      .overlay(alignment: goes ? .topTrailing : .bottomLeading) {
        if goes {
          DeleteTick(on: true, onPhoto: true).padding(6)
        } else {
          StaysTag().padding(6)
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: Roll.Radius.cell, style: .continuous))
  }
}

/// Green "Stays" on a kept shot.
private struct StaysTag: View {
  var body: some View {
    HStack(spacing: 5) {
      Circle().fill(.rollKeep).frame(width: 7, height: 7)
      Text("Stays").font(Roll.Typeface.label).foregroundStyle(.rollInk)
    }
    .padding(.horizontal, 9)
    .frame(height: 24)
    .background(.rollCard, in: Capsule())
    .fixedSize()
  }
}

#if DEBUG
#Preview("Duplicates") {
  PreviewHost { NavigationStack { DuplicatesView(kind: .duplicates) } }
}

#Preview("Similar shots") {
  PreviewHost { NavigationStack { DuplicatesView(kind: .similarShots) } }
}
#endif
