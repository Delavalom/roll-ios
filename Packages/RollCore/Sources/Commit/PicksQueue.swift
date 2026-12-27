import Foundation
import Store

/// What a pick-to-delete screen (Duplicates, Similar shots, a grid, the checklist) hands to the commit sheet: its picks,
/// queued under one hidden system swipefile, so deleting them goes through `CommitPlanner` and `PhotoKitCommitter` like
/// every other change. The screen holds the picks; this queue only carries them, and is emptied when the sheet closes.
public enum PicksQueue {
  public static let swipefileId = SheetQueues.picksId

  public static func swipefile(created: Double) -> SwipefileRecord {
    SwipefileRecord(id: swipefileId, name: "Picks", kind: .custom, prompts: [], action: .delete, created: created)
  }

  /// Makes the queue exactly `ids`, in that order (the order they're deleted in), each once.
  public static func replace(with ids: [String], repositories: Repositories,
                             now: Double = Date().timeIntervalSince1970) async throws {
    if try await repositories.swipefile(id: swipefileId) == nil { try await repositories.save(swipefile(created: now)) }
    var seen = Set<String>()
    try await repositories.replaceQueue(swipefileId: swipefileId, with: ids.filter { seen.insert($0).inserted }, at: now)
  }

  public static func clear(repositories: Repositories) async throws {
    try await repositories.replaceQueue(swipefileId: swipefileId, with: [], at: 0)
  }
}
