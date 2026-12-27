import Overview
import Store

/// A delete queued under the duplicate queues, the way the Duplicates screen did before `PicksQueue`. The app writes none
/// any more, but the rule about them (docs/data-rules/home-regroup.md) still guards whatever is stored there.
extension DuplicateReview {
  static func queue(_ group: DuplicateGroup, keeper: String, repositories: Repositories, now: Double = 1) async throws {
    try await ensureSwipefile(kind: group.kind, repositories: repositories, now: now)
    try await repositories.replaceQueue(swipefileId: swipefileId(for: group.kind), with: group.members.filter { $0 != keeper }, at: now)
  }

  /// Every member but one is queued.
  static func isQueued(_ group: DuplicateGroup, queued: Set<String>) -> Bool {
    group.members.filter { !queued.contains($0) }.count == 1
  }
}
