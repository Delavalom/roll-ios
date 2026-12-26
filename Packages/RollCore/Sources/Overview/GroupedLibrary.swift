import Store

/// Duplicate groups with the picture each member had when they were made. Groups can be used for a while after the
/// library moved on (`HomeScan`, while indexing), and a photo edited and analysed again since may look like nothing in
/// its old group: `CleanupSummary.make` drops members whose picture changed.
public struct GroupedLibrary: Sendable, Equatable {
  /// What a slim row says about the picture. The same hash is still the same shot to `DuplicateGrouper`; a row without
  /// one counts as changed after any later edit.
  public struct Picture: Sendable, Equatable {
    var phash: UInt64?
    var modified: Double?

    init(_ record: AssetRecord) {
      phash = record.phash
      modified = record.phash == nil ? record.modified : nil
    }
  }

  /// Asset ids per group, in `DuplicateGrouper` order.
  public var ids: [[String]]
  /// By asset id, for every member.
  public var pictures: [String: Picture]

  init(ids: [[String]], records: [AssetRecord]) {
    self.ids = ids
    let members = Set(ids.joined())
    pictures = Dictionary(records.lazy.filter { members.contains($0.id) }.map { ($0.id, Picture($0)) },
                          uniquingKeysWith: { first, _ in first })
  }
}
