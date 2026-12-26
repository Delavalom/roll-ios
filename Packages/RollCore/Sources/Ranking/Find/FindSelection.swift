import Foundation

/// The "Make album" grid: which of an answer's photos go into the album, and its name. Strong matches start selected;
/// tapping toggles; the order of `ids` is the order photos are added in.
public struct AlbumSelection: Sendable, Equatable {
  private var grid: GridSelection
  public var name: String

  /// - Parameters:
  ///   - ids: every photo the grid shows, in order (duplicates dropped).
  ///   - preselected: those that start selected (the strong matches); others in it are ignored.
  public init(ids: [String], preselected: some Sequence<String>, name: String) {
    grid = GridSelection(ids: ids, preselected: preselected)
    self.name = name
  }

  public var ids: [String] { grid.ids }
  public var selected: Set<String> { grid.selected }
  public var count: Int { grid.count }
  public var allSelected: Bool { grid.allSelected }
  public func isSelected(_ id: String) -> Bool { grid.contains(id) }
  public mutating func toggle(_ id: String) { grid.toggle(id) }
  /// A drag across the grid (`GridSelection`).
  public mutating func beginDrag(at index: Int) { grid.beginDrag(at: index) }
  public mutating func continueDrag(to index: Int) { grid.continueDrag(to: index) }
  public mutating func endDrag() { grid.endDrag() }
  public mutating func selectAll() { grid.selectAll() }
  public mutating func deselectAll() { grid.deselectAll() }

  /// The selection in the grid's order: what Create adds.
  public var orderedSelection: [String] { grid.ordered }

  public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  public var canCreate: Bool { count > 0 && !trimmedName.isEmpty }

  /// "Add 24 photos", for the Create button.
  public var createTitle: String { "Add \(count.formatted()) \(count == 1 ? "photo" : "photos")" }

  /// The album name an answer suggests: the query with a capital first letter ("Soccer").
  public static func defaultName(query: String) -> String {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return q.prefix(1).uppercased() + q.dropFirst()
  }
}

/// "More like these": 1 to `limit` photos picked from an answer become the seeds of the next search (V5).
public struct SeedPick: Sendable, Equatable {
  public static let limit = 3
  public private(set) var ids: [String] = []

  public init(ids: [String] = []) { self.ids = Array(ids.prefix(Self.limit)) }

  /// Adds or removes `id`; adding past the limit does nothing.
  public mutating func toggle(_ id: String) {
    if let i = ids.firstIndex(of: id) { ids.remove(at: i) } else if ids.count < Self.limit { ids.append(id) }
  }

  public func contains(_ id: String) -> Bool { ids.contains(id) }
  public var isFull: Bool { ids.count >= Self.limit }
  public var canSearch: Bool { !ids.isEmpty }

  /// "Find more like these (2)", or a hint before any is picked.
  public var actionTitle: String {
    ids.isEmpty ? "Pick up to \(Self.limit) photos" : "More like \(ids.count == 1 ? "this one" : "these \(ids.count)")"
  }

  /// The refinement chip once searched: "Like 2 photos".
  public static func chipTitle(_ count: Int) -> String { "Like \(count) \(count == 1 ? "photo" : "photos")" }
}
