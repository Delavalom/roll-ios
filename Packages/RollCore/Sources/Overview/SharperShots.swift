import Foundation
import Ranking
import Store

/// For a blurry photo: is there a sharp one from the same moment? Counts photos (not screenshots) taken within a minute
/// of it that aren't blurry. It says "from the same minute", never "of the same thing": nothing here compares what's in them.
public struct SharperShots: Sendable {
  public static let window: Double = 60

  /// Dates of the sharp photos, sorted.
  private let sharp: [Double]
  private let blurry: [String: Double]

  public init(records: [AssetRecord]) {
    var sharp: [Double] = [], blurry: [String: Double] = [:]
    for r in records where r.mediaType == Preset.imageMediaType && r.subtypes & Preset.screenshotSubtype == 0 {
      guard let created = r.created, let blur = r.blur, !r.deleted else { continue }
      if blur < AssetRecord.blurryBelow { blurry[r.id] = created } else if r.qualityTrusted { sharp.append(created) }
    }
    self.sharp = sharp.sorted()
    self.blurry = blurry
  }

  /// How many sharp photos were taken within a minute of `id`; nil when it isn't a dated blurry photo.
  public func count(near id: String) -> Int? {
    guard let created = blurry[id] else { return nil }
    return lowerBound(created + Self.window, inclusive: true) - lowerBound(created - Self.window, inclusive: false)
  }

  /// "You have 2 sharper photos from the same minute."
  public func note(for id: String) -> String? {
    switch count(near: id) {
    case nil: nil
    case 0?: "No sharper photo from the same minute."
    case 1?: "You have a sharper photo from the same minute."
    case let n?: "You have \(n) sharper photos from the same minute."
    }
  }

  /// How many dates are before `value` (or at it, when `inclusive`).
  private func lowerBound(_ value: Double, inclusive: Bool) -> Int {
    var low = 0, high = sharp.count
    while low < high {
      let mid = (low + high) / 2
      if sharp[mid] < value || (inclusive && sharp[mid] == value) { low = mid + 1 } else { high = mid }
    }
    return low
  }
}
