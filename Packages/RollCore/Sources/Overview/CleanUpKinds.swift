import Foundation
import Ranking
import Store

/// The kinds on the "Clean up" checklist. The two with the least to lose start ticked; the user ticks the others.
public enum CleanUpKind: String, CaseIterable, Sendable, Identifiable {
  case duplicates, oldScreenshots, veryBlurry, similarShots

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .duplicates: "Duplicates"
    case .oldScreenshots: "Old screenshots"
    case .veryBlurry: "Very blurry"
    case .similarShots: "Similar shots"
    }
  }

  public var startsTicked: Bool { self == .duplicates || self == .oldScreenshots }

  /// Half the blurry threshold: nothing in the frame is in focus.
  public static let veryBlurryBelow = AssetRecord.blurryBelow / 2

  /// Screenshots taken more than a year before `now`, oldest first. Never a favorite, never one without a date, never one
  /// the user kept in the Screenshots pile.
  public static func oldScreenshots(_ records: [AssetRecord], kept: KeptPhotos, now: Date = Date(), calendar: Calendar = .current) -> [AssetRecord] {
    guard let limit = calendar.date(byAdding: .year, value: -1, to: now)?.timeIntervalSince1970 else { return [] }
    return records
      .filter { r in
        !r.isFavorite && Preset.screenshots.candidateFilter(r) && !kept.contains(r.id, in: .screenshots)
          && (r.created.map { $0 < limit } ?? false)
      }
      .sorted { ($0.created ?? 0, $0.id) < ($1.created ?? 0, $1.id) }
  }

  /// The blurriest photos, worst first. Never a favorite, never one the user kept in the Blurry pile.
  public static func veryBlurry(_ records: [AssetRecord], kept: KeptPhotos) -> [AssetRecord] {
    records
      .filter { r in
        !r.isFavorite && Preset.blurry.candidateFilter(r) && !kept.contains(r.id, in: .blurry)
          && (r.blur.map { $0 < veryBlurryBelow } ?? false)
      }
      .sorted { ($0.blur ?? 0, $0.id) < ($1.blur ?? 0, $1.id) }
  }
}
