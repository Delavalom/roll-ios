import Store

/// Where someone without Roll Pro stands against the free limit while they queue a pile, so nobody swipes past it
/// without being told (rule: `docs/data-rules/free-limit.md`). Also the words for it.
public struct FreeAllowance: Sendable, Equatable {
  /// Free cleanups not spent yet.
  public var remaining: Int
  /// Photos queued in this pile that would spend one.
  public var here: Int
  /// Photos queued only in other piles. They share the same free cleanups.
  public var elsewhere: Int

  public init(remaining: Int, here: Int, elsewhere: Int = 0) {
    self.remaining = max(0, remaining); self.here = here; self.elsewhere = elsewhere
  }

  /// Free cleanups nothing queued has claimed yet.
  public var left: Int { max(0, remaining - here - elsewhere) }

  /// How many in this pile Review & apply would hold back.
  public var past: Int { max(0, here - remaining) }

  /// "38 free cleanups left", "No free cleanups left", "12 of these need Roll Pro".
  public var title: String {
    if past > 0 {
      if remaining == 0 { return here == 1 ? "This one needs Roll Pro" : "All \(here.formatted()) of these need Roll Pro" }
      return "\(past.formatted()) of these \(past == 1 ? "needs" : "need") Roll Pro"
    }
    guard left > 0 else { return "No free cleanups left" }
    let count = "\(left.formatted()) free \(left == 1 ? "cleanup" : "cleanups") left"
    return elsewhere > 0 ? "\(count) with \(elsewhere.formatted()) queued in other piles" : count
  }

  /// What that means for the next one. Nil while there are free ones left.
  public var detail: String? {
    guard left == 0 else { return nil }
    if past > 0 {
      return remaining == 0 ? "Your \(FreeQuota.limit) free cleanups are used."
        : "The first \(remaining.formatted()) can go now, the rest once you unlock it."
    }
    if remaining == 0 { return "You can keep going. Applying more needs Roll Pro." }
    if elsewhere > 0 {
      return "Your piles share them, and \(elsewhere.formatted()) \(elsewhere == 1 ? "is" : "are") queued in other piles."
    }
    return "These can go now. More than that needs Roll Pro."
  }
}

extension FreeQuota {
  /// The free limit as the pile (or piles) `swipefileIds` meets it. Only for someone without Pro. `picked`: what a
  /// screen has marked so far, in place of what its queue holds.
  public func allowance(for swipefileIds: [String], picked: Set<String>? = nil) async throws -> FreeAllowance {
    let waiting = try await repositories.waitingCleanups(in: swipefileIds, albumAdds: Self.countsAlbumAdds)
    let here = picked ?? waiting.here
    return FreeAllowance(remaining: try await remaining(), here: here.count,
                         elsewhere: waiting.elsewhere.subtracting(here).count)
  }
}
