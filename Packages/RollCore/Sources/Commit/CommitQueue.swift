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
  /// more shot back. A shot queued for delete in another pile doesn't count as the one that stays: that pile may be
  /// applied next, and by then the set is gone from the overview and nothing protects its last shot.
  public static func load(swipefileIds: [String], repositories: Repositories, isPro: Bool, quotaRemaining: Int,
                          protecting groups: [[String]]) async throws -> CommitQueue {
    var queued: [DecisionRecord] = []
    var swipefiles: [String: SwipefileRecord] = [:]
    for id in swipefileIds {
      guard let swipefile = try await repositories.swipefile(id: id) else { continue }
      swipefiles[id] = swipefile
      queued += try await repositories.queued(for: id)
    }
    let queuedIds = Set(queued.map(\.assetId))
    var leavingElsewhere = Set<String>()
    for swipefile in try await repositories.swipefiles() where swipefile.action == .delete && swipefiles[swipefile.id] == nil {
      leavingElsewhere.formUnion(try await repositories.queued(for: swipefile.id).filter { $0.verdict == .action }.map(\.assetId))
    }
    leavingElsewhere.subtract(queuedIds)
    let touched = groups.filter { !queuedIds.isDisjoint(with: $0) }.map { $0.filter { !leavingElsewhere.contains($0) } }
    let records = try await repositories.assets(ids: Array(queuedIds.union(touched.joined())))
    let plan = plan(queued: queued, records: Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) }),
                    swipefiles: swipefiles, isPro: isPro, quotaRemaining: quotaRemaining, protecting: touched)
    return CommitQueue(plan: plan, records: records.filter { queuedIds.contains($0.id) })
  }
}
