import Foundation
import Store

/// What the app holds about living albums between indexing passes: one offer per saved search with new photos
/// ("12 new photos for Soccer"), until the person adds them or says not now. Nothing is ever added without them
/// (`LivingAlbum`): an offer only opens a review grid.
public struct LivingAlbumInbox: Sendable, Equatable {
  public struct Item: Sendable, Equatable, Identifiable {
    public var savedSearchId: String
    public var albumName: String
    public var query: String
    /// New photos, in the answer's order.
    public var ids: [String]
    /// Stored with `Repositories.markSavedSearchRun` once the person has acted on the offer.
    public var watermark: Int64
    public var id: String { savedSearchId }

    /// "12 new photos for Soccer".
    public var title: String { "\(ids.count.formatted()) new \(ids.count == 1 ? "photo" : "photos") for \(albumName)" }
  }

  public private(set) var items: [Item] = []
  /// Saved search → photos the person has acted on since launch. An offer computed before they answered can arrive
  /// after it; the Store's decisions cover every later one.
  private var settled: [String: Set<String>] = [:]

  public init(items: [Item] = []) { self.items = items }

  /// Records the latest offer for `saved`: replaces its earlier one in place, or appends; an empty offer removes it.
  /// Photos already acted on are left out.
  public mutating func receive(_ offer: LivingAlbum.Offer, for saved: SavedSearchRecord) {
    let done = settled[saved.id] ?? []
    let ids = offer.ids.filter { !done.contains($0) }
    let item = Item(savedSearchId: saved.id, albumName: saved.albumName, query: saved.query, ids: ids,
                    watermark: offer.watermark)
    if let i = items.firstIndex(where: { $0.savedSearchId == saved.id }) {
      if ids.isEmpty { items.remove(at: i) } else { items[i] = item }
    } else if !ids.isEmpty {
      items.append(item)
    }
  }

  /// Saved searches that no longer exist lose their offers.
  public mutating func keep(only savedSearchIds: Set<String>) {
    items.removeAll { !savedSearchIds.contains($0.savedSearchId) }
  }

  public func item(_ savedSearchId: String) -> Item? { items.first { $0.savedSearchId == savedSearchId } }

  /// The person acted on the photos they were `shown` (added some or all, or "Not now"): those leave the inbox.
  /// Returns the watermark to store, or nil when the offer grew while they were looking: the photos they haven't seen
  /// stay offered, and the watermark waits for them.
  @discardableResult
  public mutating func resolve(_ savedSearchId: String, shown: [String]) -> Int64? {
    settled[savedSearchId, default: []].formUnion(shown)
    guard let i = items.firstIndex(where: { $0.savedSearchId == savedSearchId }) else { return nil }
    let seen = Set(shown)
    items[i].ids.removeAll { seen.contains($0) }
    return items[i].ids.isEmpty ? items.remove(at: i).watermark : nil
  }
}

/// "Keep this album updated" on the album-created screen.
public enum KeepUpdatedOffer: Sendable, Equatable {
  /// Offer it.
  case available
  /// A saved search for this query and album already exists.
  case alreadyKept
  /// Not for this album: it wasn't made from a typed query, or "more like these" picked photos that a saved query
  /// can't remember.
  case unavailable

  public static func state(query: String?, seeds: [String], albumName: String, saved: [SavedSearchRecord])
    -> KeepUpdatedOffer {
    guard let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty, seeds.isEmpty,
          !albumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .unavailable }
    let folded = query.lowercased()
    if saved.contains(where: { $0.query.lowercased() == folded && $0.albumName == albumName }) { return .alreadyKept }
    return .available
  }
}
