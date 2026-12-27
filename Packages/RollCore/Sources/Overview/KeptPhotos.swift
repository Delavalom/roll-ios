import Ranking
import Store

/// What the user kept in a category's own pile (swiped right in Screenshots, Blurry or Big videos). The pile's deck
/// doesn't show those again, so Home doesn't count them there either (docs/data-rules/on-phone-totals.md). A keep in
/// another pile says nothing about this category, and Duplicates and Similar shots have no pile to keep in.
public struct KeptPhotos: Sendable, Equatable {
  /// The categories with a pile of their own.
  static let piles: [(category: CleanupCategory, preset: Preset)] = [
    (.screenshots, .screenshots), (.blurry, .blurry), (.bigVideos, .bigVideos),
  ]

  public var ids: [CleanupCategory: Set<String>]

  public init(_ ids: [CleanupCategory: Set<String>] = [:]) { self.ids = ids }

  public func contains(_ id: String, in category: CleanupCategory) -> Bool { ids[category]?.contains(id) == true }

  public static func load(_ repositories: Repositories) async throws -> KeptPhotos {
    var kept = KeptPhotos()
    for (category, preset) in piles {
      let ids = try await repositories.keptIDs(swipefileId: preset.swipefile(created: 0).id)
      if !ids.isEmpty { kept.ids[category] = ids }
    }
    return kept
  }

  /// For a screen that marks photos by itself (Clean up): also what was kept going month by month or on On this day.
  /// Those are about the photo, not a category, so Home still counts it, but Roll never picks it to delete.
  public static func loadForMarking(_ repositories: Repositories) async throws -> KeptPhotos {
    var kept = try await load(repositories)
    for id in [SystemSwipefile.monthsId, SystemSwipefile.onThisDayId] {
      let ids = try await repositories.keptIDs(swipefileId: id)
      for (category, _) in piles { kept.ids[category, default: []].formUnion(ids) }
    }
    return kept
  }
}

/// A cleanup candidate and what taking it frees: a deletion's full size, or a big video's squish savings, which count
/// only once its format was read.
public struct FreeableItem: Sendable, Equatable {
  public var id: String
  public var frees: Int64
  public var isSquish: Bool
}
