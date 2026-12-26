import Foundation
import Store

/// The queues of some swipefiles, read from the Store and planned.
public struct CommitQueue: Sendable, Equatable {
  public var plan: CommitPlan
  /// The queued assets' rows (deleted ones included), in no particular order.
  public var records: [AssetRecord]
}

extension CommitPlanner {
  /// Reads the queues of `swipefileIds` and plans them. Also reads every shot of each protected group a queued asset
  /// belongs to: the kept shot isn't queued itself, and without its row the planner would take it for gone and hold one
  /// more shot back.
  ///
  /// `groups` can be older than the last edit, so they aren't taken at their word: a shot edited since it was analysed
  /// doesn't count as the one that stays (it may look like nothing else now), and a shot queued as a copy that is in no
  /// group is held back. `copies`: the queued ones that are only copies though their queue isn't a duplicate one (picks
  /// from Duplicates, Similar shots or Clean up).
  public static func load(swipefileIds: [String], repositories: Repositories, isPro: Bool, quotaRemaining: Int,
                          protecting groups: [[String]], copies picked: Set<String> = []) async throws -> CommitQueue {
    var queued: [DecisionRecord] = []
    var swipefiles: [String: SwipefileRecord] = [:]
    for id in swipefileIds {
      guard let swipefile = try await repositories.swipefile(id: id) else { continue }
      swipefiles[id] = swipefile
      queued += try await repositories.queued(for: id)
    }
    let queuedIds = Set(queued.map(\.assetId))
    let touched = groups.filter { !queuedIds.isDisjoint(with: $0) }
    let records = try await repositories.assets(ids: Array(queuedIds.union(touched.joined())))
    let byId = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
    let staying = touched.map { $0.filter { byId[$0]?.signalsDone ?? false } }
    // Queued only as a copy of another shot, not swiped away for itself in one of these piles.
    let copies = Set(queued.filter { DuplicateQueues.ids.contains($0.swipefileId) }.map(\.assetId))
      .union(picked.intersection(queuedIds))
      .subtracting(queued.filter { !DuplicateQueues.ids.contains($0.swipefileId) && $0.verdict == .action
        && !($0.swipefileId == PicksQueue.swipefileId && picked.contains($0.assetId))
        && swipefiles[$0.swipefileId]?.action == .delete }.map(\.assetId))
    let alone = copies.subtracting(touched.joined()).sorted().map { [$0] }
    let plan = plan(queued: queued, records: byId, swipefiles: swipefiles, isPro: isPro, quotaRemaining: quotaRemaining,
                    protecting: staying + alone)
    return CommitQueue(plan: plan, records: records.filter { queuedIds.contains($0.id) })
  }
}
