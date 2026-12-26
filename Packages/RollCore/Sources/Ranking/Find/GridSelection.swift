import Foundation

/// Which photos of a grid are picked: tap one, drag across several, pick a section or everything.
public struct GridSelection: Sendable, Equatable {
  /// Every photo the grid shows, in order.
  public private(set) var ids: [String]
  public private(set) var selected: Set<String>

  /// Duplicates in `ids` are dropped, and so is anything in `preselected` the grid doesn't show.
  public init(ids: [String], preselected: some Sequence<String> = []) {
    var seen = Set<String>()
    self.ids = ids.filter { seen.insert($0).inserted }
    selected = Set(preselected).intersection(seen)
  }

  public var count: Int { selected.count }
  public var allSelected: Bool { !ids.isEmpty && selected.count == ids.count }
  /// The selection in the grid's order.
  public var ordered: [String] { ids.filter(selected.contains) }
  public func contains(_ id: String) -> Bool { selected.contains(id) }

  public mutating func toggle(_ id: String) {
    guard ids.contains(id) else { return }
    if selected.remove(id) == nil { selected.insert(id) }
  }

  public mutating func selectAll() { selected = Set(ids) }
  public mutating func deselectAll() { selected = [] }

  public func containsAll(_ section: [String]) -> Bool { !section.isEmpty && section.allSatisfy(selected.contains) }

  /// Picks all of `section`, or lets all of it go when it was already picked.
  public mutating func toggle(section: [String]) {
    if containsAll(section) { selected.subtract(section) } else { selected.formUnion(Set(ids).intersection(section)) }
  }

  /// The same grid with other photos or another order; what's still there stays picked.
  public mutating func show(_ ids: [String]) { self = GridSelection(ids: ids, preselected: selected) }

  // MARK: Drag

  /// A drag across the grid, as in Photos: the first photo flips, and every photo between it and the finger (in grid
  /// order) takes that new state; photos the drag leaves again go back to how they were before it.
  private struct Drag: Sendable, Equatable {
    let anchor: Int
    let selecting: Bool
    let before: Set<String>
    let bounds: ClosedRange<Int>
  }

  private var drag: Drag?

  /// Starts a drag on the photo at `index` and flips it. The drag stays inside `section` (positions in `ids`; the whole
  /// grid when nil): indexes past its ends count as its first or last photo.
  public mutating func beginDrag(at index: Int, in section: Range<Int>? = nil) {
    let range = (section ?? ids.indices).clamped(to: ids.indices)
    guard !range.isEmpty else { return }
    let bounds = range.lowerBound...(range.upperBound - 1)
    let anchor = min(max(index, bounds.lowerBound), bounds.upperBound)
    drag = Drag(anchor: anchor, selecting: !selected.contains(ids[anchor]), before: selected, bounds: bounds)
    continueDrag(to: anchor)
  }

  /// The finger is over the photo at `index`.
  public mutating func continueDrag(to index: Int) {
    guard let drag else { return }
    let end = min(max(index, drag.bounds.lowerBound), drag.bounds.upperBound)
    let range = ids[min(drag.anchor, end)...max(drag.anchor, end)]
    selected = drag.selecting ? drag.before.union(range) : drag.before.subtracting(range)
  }

  public mutating func endDrag() { drag = nil }
}
