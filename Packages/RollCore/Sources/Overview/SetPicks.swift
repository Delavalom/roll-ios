import Dedupe
import Foundation
import Store

/// The Duplicates and Similar shots screens: for every set, which shots stay and which are marked to go. At least one
/// shot of a set always stays. By default the keeper and any favorite stay and the rest are marked.
public struct SetPicks: Sendable, Equatable {
  public struct PhotoSet: Sendable, Equatable, Identifiable {
    public let id: String
    /// The keeper first, then the others in creation order.
    public let members: [String]
    public let keeper: String
    /// Why the keeper was chosen; nil when nothing told the shots apart.
    public let reason: KeeperPolicy.Reason?
    /// When the keeper was taken.
    public let created: Double?
  }

  public private(set) var sets: [PhotoSet] = []
  public private(set) var stays: Set<String> = []
  private var defaultStays: Set<String> = []
  private var bytes: [String: Int64] = [:]

  public init() {}

  /// - Parameters:
  ///   - groups: in the order to show them. Members without a live record are dropped, and those edited since they were
  ///     analysed (they may be a copy of nothing now, docs/data-rules/home-regroup.md); so is a set left with one.
  ///   - kept: the user's earlier choices ("keep this one too"). A set with any of them keeps those, and its favorites:
  ///     one may be a favorite only since.
  ///   - markedByHand: shots the user marked on this visit, so a favorite among them stays marked.
  public init(groups: [DuplicateGroup], records: [String: AssetRecord], kept: Set<String> = [],
              markedByHand: Set<String> = []) {
    for group in groups {
      let live = group.members.compactMap { records[$0] }.filter { !$0.deleted && $0.signalsDone }
      guard live.count > 1 else { continue }
      let keeper = live.first { $0.id == group.keeper } ?? live.first { $0.id == KeeperPolicy.keeper(live) }!
      let ids = live.map(\.id)
      sets.append(PhotoSet(id: group.id, members: [keeper.id] + ids.filter { $0 != keeper.id }, keeper: keeper.id,
                           reason: KeeperPolicy.reason(keeper: keeper, in: live), created: keeper.created))
      for record in live { bytes[record.id] = record.estBytes }
      let favorites = Set(live.filter(\.isFavorite).map(\.id)), usual = favorites.union([keeper.id])
      let chosen = kept.intersection(ids)
      defaultStays.formUnion(usual)
      stays.formUnion(chosen.isEmpty ? usual : chosen.union(favorites.subtracting(markedByHand)))
    }
  }

  public func isMarked(_ id: String) -> Bool { bytes[id] != nil && !stays.contains(id) }

  /// Marks a shot, or lets a marked one stay. Returns false, changing nothing, for the last shot of a set that stays.
  @discardableResult
  public mutating func toggle(_ id: String, in set: PhotoSet) -> Bool {
    guard set.members.contains(id) else { return false }
    if stays.insert(id).inserted { return true }
    guard set.members.contains(where: { $0 != id && stays.contains($0) }) else { return false }
    stays.remove(id)
    return true
  }

  /// What to remember for a set: the shots that stay when that isn't the default, else nothing.
  public func keptToSave(in set: PhotoSet) -> Set<String> {
    let now = stays.intersection(set.members)
    return now == defaultStays.intersection(set.members) ? [] : now
  }

  /// The marked shots of `sets` (all of them by default), set by set.
  public func marked(in sets: [PhotoSet]? = nil) -> [String] {
    (sets ?? self.sets).flatMap { $0.members.filter(isMarked) }
  }

  public func totals(of ids: [String]) -> CategoryTotal {
    CategoryTotal(count: ids.count, bytes: ids.reduce(0) { $0 + (bytes[$1] ?? 0) })
  }

  /// Takes deleted shots out; a set left with one shot goes too.
  public mutating func remove(_ ids: some Sequence<String>) {
    let gone = Set(ids)
    guard !gone.isEmpty else { return }
    sets = sets.compactMap { set in
      guard !gone.isDisjoint(with: set.members) else { return set }
      let left = set.members.filter { !gone.contains($0) }
      guard left.count > 1 else { return nil }
      return PhotoSet(id: set.id, members: left, keeper: gone.contains(set.keeper) ? left[0] : set.keeper,
                      reason: gone.contains(set.keeper) ? nil : set.reason, created: set.created)
    }
    for id in gone { bytes[id] = nil }
    stays.subtract(gone)
    defaultStays.subtract(gone)
  }

  // MARK: Days

  /// The sets of one day (by their keeper's date).
  public struct Day: Sendable, Equatable, Identifiable {
    /// The day's start in seconds since 1970, or "undated".
    public let id: String
    public let date: Date?
    public let sets: [PhotoSet]
  }

  /// `days` after shots were removed: the same order (re-sorting would move the next day under the user's finger), without
  /// the sets and days that are finished.
  public func refreshed(_ days: [Day]) -> [Day] {
    let left = Dictionary(uniqueKeysWithValues: sets.map { ($0.id, $0) })
    return days.compactMap { day in
      let sets = day.sets.compactMap { left[$0.id] }
      return sets.isEmpty ? nil : Day(id: day.id, date: day.date, sets: sets)
    }
  }

  /// Sets by day, the day with the most to free first; sets without a date last.
  public func days(calendar: Calendar = .current) -> [Day] {
    let byDay = Dictionary(grouping: sets) { set in
      set.created.map { calendar.startOfDay(for: Date(timeIntervalSince1970: $0)) }
    }
    return byDay
      .map { date, sets in
        (Day(id: date.map { "\(Int($0.timeIntervalSince1970))" } ?? "undated", date: date, sets: sets),
         totals(of: marked(in: sets)).bytes)
      }
      .sorted { a, b in
        guard let da = a.0.date, let db = b.0.date else { return a.0.date != nil }
        return a.1 != b.1 ? a.1 > b.1 : da > db
      }
      .map(\.0)
  }
}
