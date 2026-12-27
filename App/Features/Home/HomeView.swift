import Commit
import Overview
#if DEBUG
import Photos
#endif
import Ranking
import Store
import SwiftUI
import UIKit

enum HomeRoute: Hashable {
  case duplicates(DuplicateGroup.Kind)
  case swipefile(Preset)
  /// The checklist of everything that can go.
  case cleanUp
  /// A grid to pick deletes from: every screenshot, or an answer's matches (by answer id).
  case pickScreenshots
  case pickAnswer(Int)
  case squish
  /// Today's photos from earlier years.
  case onThisDay
  /// The library by month, and one month (as it was when it opened).
  case months
  case month(Months.Month)
  /// Swiping through an Ask answer (by answer id).
  case ask(Int)
  /// "Make album" from an answer or a section (by draft id, `AskModel.albumDrafts`).
  case album(Int)
}

/// Home is Ask Roll (spec §1): a greeting, what's worth clearing (one card per cleanup category), and a composer to
/// describe anything else. Asking turns Home into a conversation; swiping and applying are steps of it. Duplicates,
/// Squish and the preset piles open from the cards.
struct HomeView: View {
  var openSwipefiles: () -> Void = {}
  @Environment(AppModel.self) private var app

  var body: some View {
    AskHome(model: AskModel(app: app), openSwipefiles: openSwipefiles)
  }
}

private struct AskHome: View {
  @State var model: AskModel
  let openSwipefiles: () -> Void

  @Environment(AppModel.self) private var app
  @State private var path: [HomeRoute] = AskHome.initialPath
  /// A few thumbnails per category for the cards.
  @State private var fans: [CleanupCategory: [String]] = [:]
  /// The pile each answer swipes into, once made.
  @State private var piles: [Int: SwipefileRecord] = [:]
  @State private var fullScreen: String?
  /// A swipe step is being opened (its pile is being made): further taps wait.
  @State private var opening = false
  /// "Make a video" from an event section.
  @State private var video: VideoRequest?
  @FocusState private var composerFocused: Bool

  /// DEBUG: `-UITestOpen squish|onthisday` opens that screen on launch (screenshots).
  private static var initialPath: [HomeRoute] {
    #if DEBUG
    let arguments = ProcessInfo.processInfo.arguments
    if let i = arguments.firstIndex(of: "-UITestOpen"), i + 1 < arguments.count {
      if arguments[i + 1] == "squish" { return [.squish] }
      if arguments[i + 1] == "onthisday" { return [.onThisDay] }
    }
    #endif
    return []
  }

  var body: some View {
    NavigationStack(path: $path) {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            if !app.access.canRead {
              noAccess
            } else if model.isChatting {
              chat
            } else {
              intro
            }
          }
          .padding(.horizontal, Roll.Space.page)
          .padding(.bottom, Roll.Space.xl)
          .animation(Roll.Motion.ease, value: model.turns)
          Color.clear.frame(height: 1).id("end")
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: model.turns) {
          withAnimation(Roll.Motion.ease) { proxy.scrollTo("end", anchor: .bottom) }
        }
      }
      .safeAreaInset(edge: .bottom) {
        if app.access.canRead { AskComposer(model: model, focused: $composerFocused) }
      }
      .overlay(alignment: .top) { topFade }
      .rollPage()
      .toolbar(.hidden, for: .navigationBar)
      .navigationTitle("Roll")
      .navigationDestination(for: HomeRoute.self, destination: destination)
      .task(id: app.libraryRevision) { await loadFans() }
      .task(id: app.libraryRevision) { await app.onThisDay.refresh(canRead: app.access.canRead) }
      .onChange(of: app.libraryRevision, initial: true) { app.months.libraryChanged() }
      .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
        Task { await app.onThisDay.refresh(canRead: app.access.canRead) }
      }
      #if DEBUG
      .task { openAlbumForUITest() }
      #endif
      .onChange(of: path) { _, path in
        // Back from swiping: "Swipe through N" counts what's left.
        if path.isEmpty {
          Task {
            await model.refreshRemaining()
            await app.refreshIfKeepsChanged()
          }
          Task { await app.onThisDay.refresh(canRead: app.access.canRead) }
          Task { await app.months.refresh() }
        }
      }
      .onChange(of: app.opensOnThisDay, initial: true) { _, opens in
        guard opens else { return }
        app.opensOnThisDay = false
        if app.access.canRead, path != [.onThisDay] { path = [.onThisDay] }
      }
      .onAppear { Task { await app.refreshIfKeepsChanged() } }  // back from another tab
      .sheet(item: $video) { MemoryVideoView(request: $0) }
      .fullScreenCover(item: Binding(get: { fullScreen.map(AskPhotoID.init) }, set: { fullScreen = $0?.id })) {
        FullScreenPhoto(id: $0.id)
      }
    }
  }

  #if DEBUG
  /// `-UITestOpen album`: a Make album grid of the library's newest 30 photos, none selected (swipe-to-select test).
  private func openAlbumForUITest() {
    let arguments = ProcessInfo.processInfo.arguments
    guard let i = arguments.firstIndex(of: "-UITestOpen"), i + 1 < arguments.count, arguments[i + 1] == "album",
          path.isEmpty else { return }
    let options = PHFetchOptions()
    options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    options.fetchLimit = 30
    var ids: [String] = []
    PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in ids.append(asset.localIdentifier) }
    guard !ids.isEmpty else { return }
    path.append(.album(model.store(AlbumDraft(ids: ids, preselected: [], name: "Drag test", query: nil))))
  }
  #endif

  /// Paper under the status bar, fading into the page, so the conversation scrolls out of sight cleanly.
  private var topFade: some View {
    VStack(spacing: 0) {
      Roll.Palette.paper.frame(height: 0).background(Roll.Palette.paper.ignoresSafeArea(edges: .top))
      LinearGradient(colors: [Roll.Palette.paper, Roll.Palette.paper.opacity(0)], startPoint: .top, endPoint: .bottom)
        .frame(height: 18)
    }
    .allowsHitTesting(false)
  }

  private var summary: CleanupSummary { app.home.summary }

  // MARK: Intro

  @ViewBuilder private var intro: some View {
    HStack(spacing: Roll.Space.xs) {
      RollMark(size: Roll.Size.avatar)
      Text(Self.greeting()).font(Roll.Typeface.headline).foregroundStyle(.rollInk2)
    }
    .padding(.top, Roll.Space.s)
    Text("What should we clear today?")
      .rollTitle(Roll.Typeface.display, tracking: Roll.Typeface.displayTracking)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isHeader)
      .padding(.top, Roll.Space.m)
    libraryLine.padding(.top, Roll.Space.xs)
    clearedLine

    VStack(spacing: Roll.Space.s) {
      SetupCard()
      SquishRecoveryBanner()
      LivingAlbumCards { saved in
        if let draft = app.living.draft(for: saved) { path.append(.album(model.store(draft))) }
      }
      OnThisDayCard(model: app.onThisDay)
      MonthsCard(model: app.months)
    }
    .padding(.top, Roll.Space.l)

    HStack(alignment: .firstTextBaseline) {
      SectionLabel("Found in your library")
      Spacer()
      if app.home.headlineBytes > 0 {
        Text(SizeWording.toFree(app.home.headlineBytes))
          .font(Roll.Typeface.caption)
          .foregroundStyle(.rollInk3)
          .multilineTextAlignment(.trailing)
      }
    }
    .padding(.top, Roll.Space.l)
    .padding(.bottom, Roll.Space.s)

    if sortedCards.contains(where: { $0.total.count > 0 && $0.kind != .bigVideos }) {
      Button { path.append(.cleanUp) } label: {
        HStack(spacing: 6) {
          Text("Clean up all at once").minimumScaleFactor(0.7)
          Image(systemName: "arrow.right").font(.footnote.weight(.bold)).opacity(0.6)
        }
      }
      .buttonStyle(.roll(.primary, fullWidth: true))
      .padding(.bottom, Roll.Space.s)
      .accessibilityIdentifier("home.cleanUp")
    }
    VStack(spacing: Roll.Space.s) {
      ForEach(sortedCards) { card in
        NavigationLink(value: route(for: card.kind)) {
          SuggestionCard(ids: fans[card.kind] ?? [], symbol: card.symbol, title: card.kind.title,
                         detail: [card.countText, card.bytesText].compactMap { $0 }.joined(separator: " · "),
                         note: card.detail)
            .opacity(card.total.count == 0 ? 0.55 : 1)
        }
        .buttonStyle(PressScale())
        .accessibilityIdentifier("home.card.\(card.kind.rawValue)")
      }
      Button(action: openSwipefiles) {
        SuggestionCard(ids: [], symbol: "rectangle.stack", title: "Your swipefiles", detail: swipefilesText)
      }
      .buttonStyle(PressScale())
    }

    ICloudOption().padding(.top, Roll.Space.l)
    Text("Sizes are estimates. Deleted items stay in Recently Deleted for 30 days.")
      .font(Roll.Typeface.caption)
      .foregroundStyle(.rollInk3)
      .padding(.top, Roll.Space.s)
  }

  /// "29,589 photos and videos · about 61 GB on this iPhone" (only what's known to be on the device; "so far" until
  /// every original was checked), or what the scan is doing.
  @ViewBuilder private var libraryLine: some View {
    if let status = scanStatus {
      VStack(alignment: .leading, spacing: Roll.Space.xs) {
        StatusLine(text: status)
        if app.indexProgress.phase == .indexing, app.indexProgress.total > 0 {
          RollProgressBar(value: Double(app.indexProgress.processed) / Double(app.indexProgress.total))
        }
      }
    } else if app.home.hasLoaded, summary.library.count > 0 {
      let local = CleanupSummary.capped(summary.library.onDeviceBytes, deviceTotal: app.home.storage?.total,
                                        deviceAvailable: app.home.storage?.available)
      let count = Text(summary.library.count.formatted()).foregroundStyle(.rollInk).fontWeight(.semibold)
      Group {
        if local > 0 {
          Text("\(count) photos and videos · about \(Text(ByteFormat.short(local)).foregroundStyle(.rollInk).fontWeight(.semibold)) on\u{00A0}this\u{00A0}iPhone\(summary.library.uncheckedBytes > 0 ? " so far" : "")")
        } else {
          Text("\(count) photos and videos")
        }
      }
      .font(Roll.Typeface.subhead)
      .foregroundStyle(.rollInk2)
    }
  }

  /// Everything cleared with Roll: one number, with the part that wasn't on this iPhone apart.
  @ViewBuilder private var clearedLine: some View {
    if let cleared = SizeWording.clearedSoFar(app.home.cleared) {
      VStack(alignment: .leading, spacing: 2) {
        Text(cleared.title).font(Roll.Typeface.subhead.weight(.semibold)).foregroundStyle(.rollInk)
        if let note = cleared.note { Text(note).font(Roll.Typeface.caption).foregroundStyle(.rollInk3) }
      }
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, Roll.Space.xs)
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("home.cleared")
    }
  }

  /// What a running scan is doing, or nil when none is.
  private var scanStatus: String? {
    let progress = app.indexProgress
    switch progress.phase {
    case .syncing, .started: return "Reading your library…"
    case .indexing where progress.total > 0:
      return "Looking at \(progress.processed.formatted()) of \(progress.total.formatted()) items…"
    case .indexing: return "Reading your library…"
    case .thermalPause: return "Paused while your iPhone cools down."
    default: return nil
    }
  }

  private var swipefilesText: String {
    let piles = "\(summary.swipefileCount) \(summary.swipefileCount == 1 ? "pile" : "piles")"
    return summary.queued.count > 0 ? "\(piles) · \(summary.queued.count.formatted()) queued" : piles
  }

  static func greeting(_ date: Date = .now) -> String {
    switch Calendar.current.component(.hour, from: date) {
    case 5..<12: "Good morning"
    case 12..<17: "Good afternoon"
    default: "Good evening"
    }
  }

  // MARK: Conversation

  @ViewBuilder private var chat: some View {
    HStack(spacing: Roll.Space.xs) {
      RollMark(size: 22)
      Text("Ask Roll").font(Roll.Typeface.headline).foregroundStyle(.rollInk)
      Spacer()
      Button("New search", systemImage: "xmark") {
        withAnimation(Roll.Motion.ease) { model.startOver() }
      }
      .buttonStyle(.rollCircle)
    }
    .padding(.top, Roll.Space.xs)
    .padding(.bottom, Roll.Space.l)

    VStack(alignment: .leading, spacing: Roll.Space.xl) {
      ForEach(model.turns) { turn in
        switch turn {
        case .asked(_, let text):
          UserBubble(text: text)
        case .answer(let answer):
          AnswerView(answer: answer, isActionable: answer.id == model.actionableAnswer?.id, model: model,
                     swipe: swipe, open: { fullScreen = $0 }, pick: { path.append(.pickAnswer($0.id)) },
                     makeAlbum: { path.append(.album($0)) },
                     makeVideo: { video = $0 })
        case .saved(_, let name):
          RollTurn {
            AnswerTitle(title: "Saved as a pile", subtitle: "“\(name)” is in Swipefiles, ready to swipe any time.")
            Button("Open Swipefiles", action: openSwipefiles).buttonStyle(.rollSecondary)
          }
        case .done(_, let total):
          let cleared = SizeWording.cleared(total)
          RollTurn(showsMark: false) {
            DoneRing()
            AnswerTitle(title: cleared.title,
                        subtitle: [cleared.note, "\(total.count.formatted()) \(total.count == 1 ? "item is" : "items are") in Recently Deleted for 30 days. The space comes back once it's emptied."]
                          .compactMap { $0 }.joined(separator: " "))
            if let next = nextCard {
              NavigationLink(value: route(for: next.kind)) {
                SuggestionCard(ids: fans[next.kind] ?? [], symbol: next.symbol, title: "Next: \(next.kind.title)",
                               detail: [next.countText, next.bytesText].compactMap { $0 }.joined(separator: " · "))
              }
              .buttonStyle(PressScale())
            }
          }
        }
      }
    }
  }

  /// Biggest first; empty categories last (still openable, quieter).
  private var sortedCards: [HomeCard] {
    let cards = app.home.cards
    return cards.filter { $0.total.count > 0 }.sorted { $0.total.bytes > $1.total.bytes }
      + cards.filter { $0.total.count == 0 }
  }

  /// The biggest category left, for "Next:".
  private var nextCard: HomeCard? {
    app.home.cards.filter { $0.total.count > 0 }.max { $0.total.onDeviceBytes < $1.total.onDeviceBytes }
  }

  private func swipe(_ answer: AskModel.Answer) {
    guard !opening else { return }
    composerFocused = false
    opening = true
    Task {
      defer { opening = false }
      guard let pile = try? await model.pile(for: answer), !path.contains(.ask(answer.id)) else { return }
      piles[answer.id] = pile
      path.append(.ask(answer.id))
    }
  }

  // MARK: Access

  @ViewBuilder private var noAccess: some View {
    if app.access == .notDetermined {
      RollEmptyState(title: "Photos access needed",
                     message: "Roll needs Photos access to find what you can clean up. Nothing leaves your phone.") {
        // HIG (Privacy) and Guideline 5.1.1(iv): the one button before the system alert says Continue, not Allow.
        // The system alert is where people allow access.
        Button("Continue") {
          Task {
            await app.requestAccess()
            app.startIndexing()
          }
        }
        .buttonStyle(.rollPrimary)
        .accessibilityIdentifier("home.photosAccess.continue")
      }
      .padding(.top, 120)
    } else {
      RollEmptyState(title: "Photos access is off",
                     message: "Turn on Photos access for Roll in Settings to find what you can clean up.") {
        Button("Open Settings") {
          if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }
        .buttonStyle(.rollPrimary)
      }
      .padding(.top, 120)
    }
  }

  // MARK: Routes

  private func loadFans() async {
    var out: [CleanupCategory: [String]] = [:]
    out[.duplicates] = summary.groups(.duplicates).prefix(3).map(\.keeper)
    out[.similarShots] = summary.groups(.similarShots).prefix(3).map(\.keeper)
    out[.screenshots] = (try? await app.previewCards(for: .screenshots, limit: 3)) ?? []
    out[.blurry] = (try? await app.previewCards(for: .blurry, limit: 3)) ?? []
    out[.bigVideos] = (try? await app.previewCards(for: .bigVideos, limit: 3)) ?? []
    fans = out
  }

  private func route(for category: CleanupCategory) -> HomeRoute {
    switch category {
    case .duplicates: .duplicates(.duplicates)
    case .similarShots: .duplicates(.similarShots)
    case .screenshots: .pickScreenshots
    case .blurry: .swipefile(.blurry)
    case .bigVideos: .squish
    }
  }

  /// Something from an answer was deleted: back to the conversation, where the cleared turn is waiting.
  private func cleared(_ report: CommitReport) {
    Task {
      await model.applied(report)
      try? await Task.sleep(for: .milliseconds(350))
      path.removeAll()
    }
  }

  @ViewBuilder private func destination(_ route: HomeRoute) -> some View {
    switch route {
    case .duplicates(let kind): DuplicatesView(kind: kind)
    case .swipefile(let preset): SwipeReviewView(swipefile: preset.swipefile(created: 0))
    case .cleanUp: CleanUpView()
    case .pickScreenshots: PickGridView(source: .screenshots)
    case .pickAnswer(let id):
      if let answer = model.answer(id: id), let result = answer.result {
        PickGridView(source: .matches(answer.find.map { PhotoSection.events($0) }
          ?? [PhotoSection(id: "all", title: nil, ids: result.matches.map(\.id))]), deleted: cleared)
      } else {
        RollEmptyState(title: "This answer is gone", message: "Go back and ask again.").rollPage()
      }
    case .squish: SquishView()
    case .onThisDay: OnThisDayView(model: app.onThisDay)
    case .months: MonthsView(model: app.months)
    case .month(let month): MonthView(model: app.months, month: month) { path = [.months, .month($0)] }
    case .album(let id):
      if let draft = model.albumDrafts[id] {
        AlbumMakerView(model: AlbumMakerModel(app: app, draft: draft), done: { path.removeAll() })
      } else {
        RollEmptyState(title: "This answer is gone", message: "Go back and ask again.").rollPage()
      }
    case .ask(let id):
      if let answer = model.answer(id: id), let pile = piles[id] {
        let matches = answer.result?.matches ?? []
        SwipeReviewView(
          swipefile: pile, subtitle: AskModel.swipeSubtitle(answer),
          deck: app.engine.map { SearchDeck(matches: matches, engine: $0, repositories: app.repositories) },
          taken: Dictionary(matches.compactMap { m in m.created.map { (m.id, $0) } }, uniquingKeysWith: { a, _ in a }),
          onApplied: { report in
            if let report, !report.deleted.isEmpty { cleared(report) }
          })
      } else {
        RollEmptyState(title: "This answer is gone", message: "Go back and ask again.").rollPage()
      }
    }
  }
}

private struct AskPhotoID: Identifiable {
  let id: String
}

#if DEBUG
#Preview("Home") {
  PreviewHost { HomeView() }
}

#Preview("Home, AI not ready") {
  PreviewHost(modelReady: false) { HomeView() }
}
#endif
