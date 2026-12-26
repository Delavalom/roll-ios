/// What adding photos to an album did, read from the album itself at commit time (never from the Store).
public struct AlbumAdd: Sendable, Equatable {
  /// Weren't in the album; they are now.
  public var added: [String] = []
  /// Were in the album already. Nothing changed for them, so they cost nothing.
  public var alreadyIn: [String] = []

  public init(added: [String] = [], alreadyIn: [String] = []) {
    self.added = added; self.alreadyIn = alreadyIn
  }

  /// Splits `wanted` by the album's `members`. Photos not in `library` (gone, or out of reach) are in neither list.
  public init(wanted: [String], library: Set<String>, members: Set<String>) {
    for id in wanted where library.contains(id) {
      if members.contains(id) { alreadyIn.append(id) } else { added.append(id) }
    }
  }
}

/// What the album-created screen says: what Photos really did with the picked photos.
public struct AlbumOutcome: Sendable, Equatable {
  public var album: String
  public var added: [String]
  public var alreadyIn: Int
  /// Picked photos that aren't in the library any more.
  public var missing: Int

  public init(album: String, added: [String], alreadyIn: Int = 0, missing: Int = 0) {
    self.album = album; self.added = added; self.alreadyIn = alreadyIn; self.missing = missing
  }

  /// `plan` is one album's queue, `report` what applying it did (empty when there was nothing to apply).
  public init(album: String, plan: CommitPlan, report: CommitReport = CommitReport()) {
    let added = report.addedToAlbums.values.flatMap { $0 }
    let alreadyIn = report.alreadyInAlbums.values.reduce(0) { $0 + $1.count }
    let planned = plan.albumMoves.values.reduce(0) { $0 + $1.count }
    self.init(album: album, added: added, alreadyIn: alreadyIn,
              missing: max(0, planned - added.count - alreadyIn) + plan.stale.count)
  }

  /// None of the picked photos is in the album.
  public var isEmpty: Bool { added.isEmpty && alreadyIn == 0 }

  public var title: String {
    if isEmpty { return "Nothing was added" }
    guard !added.isEmpty else { return "Already in “\(album)”" }
    return "Added \(Self.photos(added.count)) to “\(album)”"
  }

  public var message: String {
    if isEmpty { return "The photos you picked aren't in your library any more." }
    let gone = missing == 0 ? nil
      : "\(Self.photos(missing)) you picked \(missing == 1 ? "isn't" : "aren't") in your library any more."
    let there: String
    if added.isEmpty {
      there = missing == 0 ? "Every photo you picked was already in this album."
        : "\(Self.photos(alreadyIn)) you picked \(alreadyIn == 1 ? "was" : "were") already in this album."
    } else {
      there = "The album is in Photos on this iPhone."
        + (alreadyIn == 0 ? "" : " \(Self.photos(alreadyIn)) you picked \(alreadyIn == 1 ? "was" : "were") already in it.")
    }
    return [there, gone].compactMap(\.self).joined(separator: " ")
  }

  private static func photos(_ n: Int) -> String { "\(n.formatted()) \(n == 1 ? "photo" : "photos")" }
}
