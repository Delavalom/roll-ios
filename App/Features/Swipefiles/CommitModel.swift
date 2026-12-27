import Commit
import Entitlements
import Foundation
import Observation
import Overview
import Squish
import SquishBridge
import Store

/// The commit sheet's model: builds the `CommitPlanner` plan for some swipefiles' queues, then applies it with
/// `PhotoKitCommitter` (iOS shows its own confirmation for every delete). Squishes run through `ReplaceFlow`.
@Observable @MainActor
final class CommitModel {
  enum Phase: Equatable {
    case loading
    case ready
    case applying
    /// "Try with 10 first" deleted its 10; the rest of the plan waits for "delete the other N" or "Stop here".
    case tried
    case done(CommitReport)
    /// The user declined a system prompt. Nothing more was applied or spent; verified squish copies may be waiting.
    case cancelled(CommitReport)
    /// A change failed partway (not a user decline). The report holds what was applied before it; `reason` is why.
    case stopped(CommitReport, SquishRefusal)
    case failed(String)
  }

  /// A squish that didn't happen, with why.
  struct Refusal: Identifiable, Equatable {
    let assetID: String
    let reason: SquishRefusal
    var id: String { assetID }
  }

  /// Deletes "Try with 10 first" makes, and the least a plan needs for trying to be worth a second question.
  static let trialCount = 10
  static let trialFrom = 20

  let swipefileIds: [String]
  /// What a pick screen marked (Duplicates, a grid, the checklist): queued under `PicksQueue` while the sheet is open.
  let picks: [String]?
  /// The picks that are copies (`DeleteRequest.copies`).
  private let copies: Set<String>
  /// What the pick screen promises stays ("One photo of every set stays.").
  let stays: String?
  let keep4K: Bool
  let allowNetwork: Bool
  private(set) var phase: Phase = .loading
  private(set) var plan = CommitPlan()
  private(set) var progressText: String?
  /// What the last check says about the plan's deletes.
  private(set) var summary = DeleteSummary()
  /// What "Try with 10 first" deleted, while the rest of its plan waits for an answer.
  private(set) var tried: [String] = []
  /// Items the free limit held back from the last run, still queued. The done screen says so.
  private(set) var heldBack = 0

  @ObservationIgnored private var picksQueued = false
  @ObservationIgnored private let app: AppModel
  @ObservationIgnored private var committer: PhotoKitCommitter?
  /// What this sheet applied in runs before the current one (a trial, Roll Pro unlocked for the rest, or a retry); every
  /// later report includes it.
  @ObservationIgnored private var earlier = CommitReport()
  @ObservationIgnored private var squishSeen: [String] = []

  init(app: AppModel, swipefileIds: [String], keep4K: Bool = false, allowNetwork: Bool = false) {
    self.app = app
    self.swipefileIds = swipefileIds
    picks = nil
    copies = []
    stays = nil
    self.keep4K = keep4K
    self.allowNetwork = allowNetwork
  }

  /// Deletes picks made on a screen that holds them itself.
  init(app: AppModel, request: DeleteRequest) {
    self.app = app
    swipefileIds = [PicksQueue.swipefileId]
    picks = request.picks
    copies = request.copies
    stays = request.stays
    keep4K = false
    allowNetwork = false
  }

  var isPro: Bool { app.entitlements.isPro }

  /// Squish needs full Photos access; with limited access the squishes would all be refused.
  var squishNeedsFullAccess: Bool { !plan.squishes.isEmpty && app.access != .full }

  /// What the confirm sheet must say squish can't carry over (includes the iCloud Shared Library line).
  var transferLimitations: [String] { SquishLimitations.items }

  /// About how much the squishes save, from the planner's estimates.
  var estimatedSquishSavings: Int64 {
    let catalog = SquishPlanner.plan(records: plannedRecords, keep4K: keep4K, videoFacts: plannedFacts)
    let ids = Set(plan.squishes.map(\.assetID))
    return catalog.filter { ids.contains($0.assetID) }.reduce(0) { $0 + $1.estimatedSavings }
  }

  @ObservationIgnored private var plannedRecords: [AssetRecord] = []
  /// What the format probe measured, so an already compact video adds no savings here either.
  @ObservationIgnored private var plannedFacts: [String: VideoProbeFacts] = [:]

  var canApply: Bool { (phase == .ready || phase == .tried) && (!plan.isEmpty || !plan.stale.isEmpty) && !blockedByAccessOnly }

  /// Only squishes are queued and they can't run without full access.
  private var blockedByAccessOnly: Bool {
    squishNeedsFullAccess && plan.deletes.isEmpty && plan.albumMoves.isEmpty && plan.stale.isEmpty
  }

  var applyTitle: String {
    if !plan.deletes.isEmpty { return "Delete \(summary.things)" }
    if !plan.squishes.isEmpty, plan.albumMoves.isEmpty {
      return "Squish \(plan.squishes.count.formatted()) \(plan.squishes.count == 1 ? "item" : "items")"
    }
    return "Apply"
  }

  /// Only deletes, and enough of them that trying a few first tells the user something. Not once a run deleted some.
  var offersTrial: Bool {
    phase == .ready && earlier.deleted.isEmpty && plan.deletes.count > Self.trialFrom && plan.squishes.isEmpty && plan.albumMoves.isEmpty
  }

  func load() async {
    phase = .loading
    do {
      if let picks, !picksQueued {
        try await PicksQueue.replace(with: picks, repositories: app.repositories)
        picksQueued = true
      }
      try await replan()
      // Back from the paywall after a trial: still the trial's screen.
      phase = tried.isEmpty ? .ready : .tried
    } catch where earlier != CommitReport() {
      // Planned again after a run: that one still happened, so never "nothing was changed".
      deletesNotApplied = tried.isEmpty ? 0 : plan.deletes.count
      phase = .stopped(earlier, .failed("Roll couldn't check the rest again, so nothing more was changed."))
    } catch {
      phase = .failed(picks == nil ? "Your queue couldn't load." : "Your picks couldn't load. Nothing was changed.")
    }
  }

  private func replan() async throws {
    let repositories = app.repositories
    plannedFacts = try await repositories.videoProbeFacts()
    let pro = app.entitlements.isPro
    let remaining = pro ? Int.max : try await app.quota.remaining()
    // Never delete every shot of a duplicate group (its keeper swiped away in another pile, say). The groups first, and
    // fresh ones (also after a trial): an edit since the picks were made may have broken up a set.
    let groups = try await plansDeletes() ? await app.home.groupsForDelete() : []
    var leaving = Set<String>()
    for id in swipefileIds { leaving.formUnion(try await repositories.queued(for: id).filter { $0.verdict == .action }.map(\.assetId)) }
    let protected = DuplicateReview.protectedGroups(groups, queued: leaving)
    let queue = try await CommitPlanner.load(swipefileIds: swipefileIds, repositories: repositories, isPro: pro,
                                             quotaRemaining: remaining, protecting: protected, copies: copies)
    plannedRecords = queue.records
    plan = queue.plan
    summary = DeleteSummary(plan: plan, records: queue.records)
  }

  /// Whether these piles have a delete waiting (an album or a squish needs no duplicate groups).
  private func plansDeletes() async throws -> Bool {
    for id in swipefileIds where try await app.repositories.swipefile(id: id)?.action == .delete {
      if try await app.repositories.queued(for: id).contains(where: { $0.verdict == .action }) { return true }
    }
    return false
  }

  /// "Try with 10 first": deletes the first 10 (iOS asks as always), then waits.
  func tryFirst() async {
    guard offersTrial else { return }
    phase = .applying
    let committer = app.makeCommitter()
    self.committer = committer
    let trial = plan.trial(Self.trialCount)
    await run(deletes: plan.deletes.count, isTrial: true) { progress in try await committer.apply(trial, progress: progress) }
  }

  /// "Stop here" after the trial. The rest stays by choice, so nothing reads as held back by the free limit.
  func stopHere() {
    guard phase == .tried else { return }
    phase = .done(earlier)
  }

  /// The paywall closed. Before a run (or between a trial and the rest), plan again: Roll Pro may cover it all now.
  func paywallClosed() async {
    switch phase {
    case .done, .cancelled, .stopped: await continueWithPro()
    default: await load()
    }
  }

  /// Roll Pro was unlocked from a finished run: plan what it held back, right here. Copies still waiting next to their
  /// originals come first (`HeldBackNotice` says so); settling them brings this back.
  private func continueWithPro() async {
    switch phase {
    case .done(let report), .cancelled(let report), .stopped(let report, _):
      guard isPro, heldBack > 0, !report.hasUnsettledCopies else { return }
      let waiting = heldBack
      heldBack = 0
      tried = []  // that question was answered: this is a new plan, not the trial's rest
      earlier = report
      await load()
      if case .stopped = phase, plan.squishes.isEmpty { deletesNotApplied = waiting }  // still the last run's plan
    default: break
    }
  }

  func apply() async {
    guard canApply else { return }
    phase = .applying
    let committer = app.makeCommitter(keep4K: keep4K, allowNetwork: allowNetwork)
    self.committer = committer
    await run(deletes: plan.deletes.count) { [plan] progress in try await committer.apply(plan, progress: progress) }
  }

  /// The report shown after a run (done, cancelled or stopped).
  var report: CommitReport? {
    switch phase {
    case .done(let r), .cancelled(let r), .stopped(let r, _): r
    // Between runs (a trial, an unlock), and closed or failed there: what ran before still happened.
    case .loading, .ready, .applying, .tried, .failed: earlier == CommitReport() ? nil : earlier
    }
  }

  /// Whether the queue survives closing the sheet. The Squish screen empties `__squish__` when its sheet closes.
  /// Picks stay ticked on their own screen instead.
  var keepsQueue: Bool { swipefileIds != [SquishQueue.swipefileId] && picks == nil }

  /// Planned deletes that didn't happen because the run stopped.
  private(set) var deletesNotApplied = 0

  /// After a declined squish prompt or a failure: ask again to delete the originals of the verified copies.
  func retrySquishDeletes() async {
    guard let report, phase != .applying, let committer, !report.pendingSquishCopies.isEmpty else { return }
    phase = .applying
    let pending = report.pendingSquishCopies
    earlier = report
    earlier.pendingSquishCopies = []
    await run(deletes: 0) { [plan] _ in try await committer.retrySquishDeletes(pending, of: plan) }
  }

  /// Removes squish copies the user doesn't want (a declined prompt) or that failed verification.
  func discardCopies(_ ids: [String]) async {
    guard !ids.isEmpty else { return }
    let committer = committer ?? app.makeCommitter()
    do {
      try await committer.discardCopies(ids)
      switch phase {
      case .cancelled(var report):
        report.pendingSquishCopies.removeAll { ids.contains($0.newAssetID) }
        report.leftoverCopyIDs.removeAll { ids.contains($0) }
        phase = .cancelled(report)
      case .done(var report):
        report.leftoverCopyIDs.removeAll { ids.contains($0) }
        report.pendingSquishCopies.removeAll { ids.contains($0.newAssetID) }
        report.squishSkipped.removeAll { ids.contains($0.newAssetID) }
        phase = .done(report)
      case .stopped(var report, let reason):
        report.leftoverCopyIDs.removeAll { ids.contains($0) }
        report.pendingSquishCopies.removeAll { ids.contains($0.newAssetID) }
        report.squishSkipped.removeAll { ids.contains($0.newAssetID) }
        phase = .stopped(report, reason)
      default: break
      }
    } catch {
      progressText = "The copies couldn't be removed."
    }
    app.bumpLibrary()
    await continueWithPro()
  }

  /// `deletes`: how many deletes were asked for. A trial makes only the first of them, then plans the rest again.
  private func run(deletes: Int, isTrial: Bool = false,
                   _ body: (@escaping @Sendable (CommitProgress) -> Void) async throws -> CommitOutcome) async {
    squishSeen = []
    deletesNotApplied = 0
    let progress: @Sendable (CommitProgress) -> Void = { [weak self] update in
      Task { @MainActor in self?.show(update) }
    }
    do {
      let outcome = try await body(progress)
      switch outcome {
      case .applied(let report) where isTrial: await finishTrial(report)
      case .applied(let report):
        heldBack = await stillHeldBack()
        phase = .done(earlier.followed(by: report))
      case .cancelled(let report):
        heldBack = await stillHeldBack()
        phase = .cancelled(earlier.followed(by: report))
      }
    } catch let failure as CommitFailure {
      heldBack = await stillHeldBack()
      deletesNotApplied = max(0, deletes - failure.report.deleted.count)
      phase = .stopped(earlier.followed(by: failure.report), Self.reason(for: failure.underlying))
    } catch {
      phase = .failed("Photos couldn't make the change.")
    }
    progressText = nil
    app.bumpLibrary()
    await continueWithPro()
  }

  /// The plan's held back items that are still queued (a delete may have taken the last shot of a set off the queue).
  private func stillHeldBack() async -> Int {
    guard plan.blockedByQuota > 0 else { return 0 }
    let waiting = try? await app.quota.allowance(for: swipefileIds).here
    return min(plan.blockedByQuota, waiting ?? plan.blockedByQuota)
  }

  /// The trial's 10 went. Planned again before anything shows, so the screen goes straight to "delete the other N".
  private func finishTrial(_ report: CommitReport) async {
    earlier = earlier.followed(by: report)
    do {
      try await replan()
      if plan.deletes.isEmpty {
        heldBack = await stillHeldBack()
        phase = .done(earlier)
      } else {
        tried = report.deleted
        phase = .tried
      }
    } catch {
      plan.deletes.removeAll(where: Set(report.deleted).contains)
      heldBack = await stillHeldBack()
      deletesNotApplied = plan.deletes.count
      phase = .stopped(earlier, .failed("Roll couldn't check the rest again, so nothing more was deleted."))
    }
  }

  /// Why a run stopped, in the squish refusal's terms (needs Full Access, not enough space, ...). Failures that aren't
  /// squish-specific read as Photos refusing the change.
  static func reason(for error: any Error) -> SquishRefusal {
    switch SquishRefusal.classify(error) {
    case .failed("Something went wrong."): .failed("Photos couldn't make the change.")
    case let other: other
    }
  }

  /// The sheet closed. Squish copies that are still waiting (a declined or failed prompt, a skipped original) move to
  /// Home's recovery banner, which re-reads them from the journal.
  func closed() {
    if picks != nil {
      let repositories = app.repositories
      Task { try? await PicksQueue.clear(repositories: repositories) }
    }
    guard let report, !report.pendingSquishCopies.isEmpty || !report.squishSkipped.isEmpty
      || !report.squishUnregistered.isEmpty || !report.leftoverCopyIDs.isEmpty || !plan.squishes.isEmpty else { return }
    let app = app
    Task { await app.reconcileSquishes() }
  }

  /// Squishes that didn't happen, classified for the UI.
  static func refusals(in report: CommitReport) -> [Refusal] {
    report.squishFailures.map { Refusal(assetID: $0.assetID, reason: SquishRefusal.classify($0.error)) }
  }

  private func show(_ progress: CommitProgress) {
    guard phase == .applying else { return }
    switch progress {
    case .deleting(let done, let total): progressText = "Deleting \(done) of \(total)…"
    case .addingToAlbum(let name): progressText = "Adding to \(name)…"
    case .squishing(let step):
      if !squishSeen.contains(step.assetID) { squishSeen.append(step.assetID) }
      let stage = switch step.stage {
      case .downloading: "downloading from iCloud"
      case .encoding: "encoding"
      case .verifying: "checking the copy"
      case .saving: "saving"
      }
      progressText = "Squishing \(squishSeen.count) of \(plan.squishes.count) · \(stage)…"
    case .deletingSquishedOriginals(let count): progressText = "Replacing \(count) originals…"
    }
  }
}
