import Foundation
import Store

/// "Make album" queues its selection under a hidden system swipefile per album (`__album__/<name>`, action album), so
/// creating it goes through `CommitPlanner` and `PhotoKitCommitter` like every other change: the same quota rule
/// (`FreeQuota.countsAlbumAdds`), Store bookkeeping and progress. A living album (`SavedSearchRecord.swipefileId`)
/// points at the same queue, so photos already added count as decided and aren't offered again.
///
/// **Photos is the truth about what an album holds.** An applied decision only says Roll added the photo once: the
/// album may have been deleted since, or the photo taken out of it. So the queue never decides that a photo needn't be
/// added; the committer reads the real album (`AlbumAdd`).
public enum AlbumQueue {
  public static let prefix = "__album__/"

  public static func swipefileId(album: String) -> String { prefix + normalized(album) }

  public static func swipefile(album: String, created: Double) -> SwipefileRecord {
    let name = normalized(album)
    return SwipefileRecord(id: swipefileId(album: name), name: name, kind: .custom, prompts: [], action: .album,
                           albumName: name, created: created)
  }

  /// Makes the album's queue exactly `ids` (in that order) and returns its swipefile id. A photo this queue added
  /// before is queued again, marked as a re-add (`isReadd`: never charged twice). Queued photos not in `ids` are taken
  /// off; a re-add goes back to being applied, and photos passed over ("Not now") stay passed over.
  @discardableResult
  public static func replace(album: String, with ids: [String], repositories: Repositories,
                             now: Double = Date().timeIntervalSince1970) async throws -> String {
    let id = swipefileId(album: album)
    if try await repositories.swipefile(id: id) == nil {
      try await repositories.save(swipefile(album: album, created: now))
    }
    let decisions = try await repositories.decisions(for: id)
    let added = Set(decisions.filter(wasAdded).map(\.assetId))
    let wanted = Set(ids)
    for decision in decisions where !decision.applied && decision.verdict != .keep && !wanted.contains(decision.assetId) {
      if isReadd(decision) {
        try await repositories.record(DecisionRecord(swipefileId: id, assetId: decision.assetId, verdict: .action,
                                                     decidedAt: decision.decidedAt, applied: true))
      } else {
        try await repositories.undo(swipefileId: id, assetId: decision.assetId)
      }
    }
    var seen = Set<String>()
    for (offset, asset) in ids.enumerated() where seen.insert(asset).inserted {
      try await repositories.record(DecisionRecord(swipefileId: id, assetId: asset,
                                                   verdict: added.contains(asset) ? .album : .action,
                                                   decidedAt: now + Double(offset) / 1_000_000))
    }
    return id
  }

  /// Marks `ids` as passed over for this album (`.keep`), unless already added, so a living album doesn't offer them
  /// again.
  public static func pass(album: String, ids: [String], repositories: Repositories,
                          now: Double = Date().timeIntervalSince1970) async throws {
    let id = swipefileId(album: album)
    if try await repositories.swipefile(id: id) == nil {
      try await repositories.save(swipefile(album: album, created: now))
    }
    let added = Set(try await repositories.decisions(for: id).filter(wasAdded).map(\.assetId))
    for asset in ids where !added.contains(asset) {
      try await repositories.record(DecisionRecord(swipefileId: id, assetId: asset, verdict: .keep, decidedAt: now))
    }
  }

  /// The person acted on a living album's offer: every photo they were shown and didn't pick is passed over (all of
  /// them for "Not now"), so it's never offered for this album again. The decisions carry that, not the watermark:
  /// a photo Roll can't read yet holds the watermark below everything after it (`Repositories.firstUnembeddedRowid`).
  /// - Parameter watermark: what to store for the saved search (`LivingAlbumInbox.resolve`); nil leaves it.
  public static func resolveOffer(savedSearchId: String, album: String, shown: [String], picked: [String] = [],
                                  watermark: Int64?, repositories: Repositories,
                                  now: Double = Date().timeIntervalSince1970) async throws {
    let picked = Set(picked)
    try await pass(album: album, ids: shown.filter { !picked.contains($0) }, repositories: repositories, now: now)
    // The stored watermark never goes back, so 0 only records the run.
    try await repositories.markSavedSearchRun(id: savedSearchId, lastSeenRowid: watermark ?? 0, at: now)
  }

  /// A queued photo this queue already added once. The album queue's own decisions are `.action`; `.album` marks the
  /// second time round.
  static func isReadd(_ decision: DecisionRecord) -> Bool {
    decision.verdict == .album && decision.swipefileId.hasPrefix(prefix)
  }

  private static func wasAdded(_ decision: DecisionRecord) -> Bool { decision.applied || isReadd(decision) }

  static func normalized(_ album: String) -> String {
    let name = album.trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? CommitPlanner.fallbackAlbumName : name
  }
}
