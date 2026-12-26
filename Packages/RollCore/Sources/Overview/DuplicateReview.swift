import Foundation
import Store

/// Duplicates and Similar shots (spec §6). The screens hold the picks (`SetPicks`) and delete them through Commit's
/// `PicksQueue`; what's remembered between visits is only what the user chose to keep, as `.keep` decisions under a hidden
/// system swipefile per kind (`__duplicates__` for exact copies, `__similar__` for similar shots).
public enum DuplicateReview {
  public static func swipefileId(for kind: DuplicateGroup.Kind) -> String {
    kind == .duplicates ? SystemSwipefile.duplicatesId : SystemSwipefile.similarShotsId
  }

  public static func swipefile(kind: DuplicateGroup.Kind = .duplicates, created: Double) -> SwipefileRecord {
    SwipefileRecord(id: swipefileId(for: kind), name: kind == .duplicates ? "Duplicates" : "Similar shots",
                    kind: .custom, prompts: [], action: .delete, created: created)
  }

  /// The stored system swipefile for `kind`, created on first use.
  @discardableResult
  public static func ensureSwipefile(kind: DuplicateGroup.Kind = .duplicates, repositories: Repositories,
                                     now: Double = Date().timeIntervalSince1970) async throws -> SwipefileRecord {
    if let stored = try await repositories.swipefile(id: swipefileId(for: kind)) { return stored }
    let record = swipefile(kind: kind, created: now)
    try await repositories.save(record)
    return record
  }

  /// The shots of this kind the user chose to keep where Roll had picked otherwise (`SetPicks.keptToSave`).
  public static func kept(_ kind: DuplicateGroup.Kind, repositories: Repositories) async throws -> Set<String> {
    Set(try await repositories.decisions(for: swipefileId(for: kind)).filter { $0.verdict == .keep }.map(\.assetId))
  }

  /// Remembers which shots of a set stay (`kept` empty: Roll's own pick again).
  public static func saveKept(_ kept: Set<String>, members: [String], kind: DuplicateGroup.Kind,
                              repositories: Repositories, now: Double = Date().timeIntervalSince1970) async throws {
    try await ensureSwipefile(kind: kind, repositories: repositories, now: now)
    try await repositories.setKept(kept, among: members, swipefileId: swipefileId(for: kind), at: now)
  }

  /// Empties both kinds' queues, once at launch. Before `SetPicks` these screens queued their deletes here; nothing shows
  /// those queues any more, and a forgotten one would count its shots as leaving. What the user kept stays.
  public static func clearQueues(repositories: Repositories) async throws {
    for kind in [DuplicateGroup.Kind.duplicates, .similarShots] {
      try await repositories.replaceQueue(swipefileId: swipefileId(for: kind), with: [], at: 0)
    }
  }

  /// The keeper the queue implies: the one member left unqueued when all the others are; otherwise the default.
  public static func keeper(of group: DuplicateGroup, queued: Set<String>) -> String {
    let left = group.members.filter { !queued.contains($0) }
    return left.count == 1 ? left[0] : group.keeper
  }

  /// Each group as `[keeper] + others`, the shape `CommitPlanner.plan(protecting:)` takes, with the keeper the
  /// queue implies (`queued`: everything about to be deleted).
  public static func protectedGroups(_ groups: [DuplicateGroup], queued: Set<String>) -> [[String]] {
    groups.map { group in
      let keeper = keeper(of: group, queued: queued)
      return [keeper] + group.members.filter { $0 != keeper }
    }
  }
}

extension DuplicateGroup {
  var queue: DuplicateQueues.Group {
    DuplicateQueues.Group(swipefileId: DuplicateReview.swipefileId(for: kind), members: members, keeper: keeper)
  }
}
