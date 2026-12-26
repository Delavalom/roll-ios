import Foundation
import Store

/// Picks which asset of a duplicate group to keep by default. The user can override it.
public enum KeeperPolicy {
  /// favorite > highest aesthetic > largest pixel count > newest. Remaining ties go to the smallest id.
  /// - Precondition: `group` is not empty (groups from `DuplicateGrouper` always have >= 2).
  public static func keeper(_ group: [AssetRecord]) -> String {
    precondition(!group.isEmpty, "KeeperPolicy.keeper needs at least one record")
    return group.min(by: ranksBefore)!.id
  }

  /// Why a keeper won, for "Kept: largest".
  public enum Reason: Sendable, Equatable { case favorite, bestLooking, largest, newest }

  /// The rule that first told `keeper` apart from the others: what's true of it and not of the ones it beat there. nil
  /// when nothing did (identical rows), or when the ones it beat were never scored.
  public static func reason(keeper: AssetRecord, in group: [AssetRecord]) -> Reason? {
    let others = group.filter { $0.id != keeper.id }
    if keeper.isFavorite, others.contains(where: { !$0.isFavorite }) { return .favorite }
    let looks = others.filter { score($0) != score(keeper) }
    if !looks.isEmpty { return looks.allSatisfy { score($0) > -.infinity && score($0) < score(keeper) } ? .bestLooking : nil }
    if others.contains(where: { pixels($0) != pixels(keeper) }) {
      return others.allSatisfy { pixels($0) <= pixels(keeper) } ? .largest : nil
    }
    guard let created = keeper.created, others.contains(where: { $0.created != created }) else { return nil }
    return others.allSatisfy { ($0.created ?? -.infinity) <= created } ? .newest : nil
  }

  private static func ranksBefore(_ a: AssetRecord, _ b: AssetRecord) -> Bool {
    if a.isFavorite != b.isFavorite { return a.isFavorite }
    let sa = score(a), sb = score(b)
    if sa != sb { return sa > sb }
    let pa = pixels(a), pb = pixels(b)
    if pa != pb { return pa > pb }
    let ca = a.created ?? -.infinity, cb = b.created ?? -.infinity
    if ca != cb { return ca > cb }
    return a.id < b.id
  }

  /// Missing and NaN scores both rank below every real score.
  private static func score(_ r: AssetRecord) -> Double {
    guard let s = r.aesthetic, !s.isNaN else { return -.infinity }
    return s
  }

  private static func pixels(_ r: AssetRecord) -> Int { (r.pixelW ?? 0) * (r.pixelH ?? 0) }
}
