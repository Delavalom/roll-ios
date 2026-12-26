import Foundation
import Store

/// What the last check says about the photos a plan would delete.
public struct DeleteSummary: Sendable, Equatable {
  public var count = 0
  public var videos = 0
  public var favorites = 0
  public var estBytes: Int64 = 0
  /// How many times iOS asks: once per change request.
  public var prompts = 0

  public init() {}

  /// - Parameter records: the queued assets' rows (`CommitQueue.records`); others are ignored.
  public init(plan: CommitPlan, records: [AssetRecord]) {
    let ids = Set(plan.deletes)
    let deleting = records.filter { ids.contains($0.id) }
    count = plan.deletes.count
    videos = deleting.filter { $0.mediaType == 2 }.count
    favorites = deleting.filter(\.isFavorite).count
    estBytes = plan.estBytes
    prompts = (count + PhotoKitCommitter.deleteChunk - 1) / PhotoKitCommitter.deleteChunk
  }

  /// "1,716 photos", "1 video", "12 items" (a mix).
  public var things: String { Self.things(count, videos: videos) }

  public static func things(_ count: Int, videos: Int) -> String {
    let noun = videos == 0 ? "photo" : videos == count ? "video" : "item"
    return "\(count.formatted()) \(noun)\(count == 1 ? "" : "s")"
  }

  public var favoritesText: String {
    favorites == 0 ? "No favorites in here." : "\(favorites.formatted()) \(favorites == 1 ? "favorite is" : "favorites are") in here."
  }

  public var promptsText: String {
    prompts > 1 ? "iOS asks you to confirm \(prompts.formatted()) times, up to \(PhotoKitCommitter.deleteChunk) at a time."
      : "iOS asks you to confirm before anything goes."
  }
}
