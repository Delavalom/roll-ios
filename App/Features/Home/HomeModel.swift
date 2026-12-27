import Foundation
import Monitor
import Observation
import Overview
import Store

/// Home's numbers: the cleanup summary, recomputed when the library changes (an index batch landed, a sync or a
/// commit finished; `AppModel.bumpLibrary`). Scans run one at a time and at most once per `minimumInterval`; changes
/// that arrive meanwhile fold into the next scan. The totals read the slim rows; `HomeScan` (RollCore) keeps the
/// duplicate groups and makes them again only when something they're made from changed.
@Observable @MainActor
final class HomeModel {
  static let minimumInterval: Duration = .seconds(5)

  private(set) var summary = CleanupSummary()
  private(set) var hasLoaded = false
  /// Everything cleared with Roll so far.
  private(set) var cleared = CategoryTotal.zero
  /// The device's storage, read with each scan: Home never shows more than the space in use.
  private(set) var storage: StorageSnapshot?

  @ObservationIgnored private let scan: HomeScan
  @ObservationIgnored private let repositories: Repositories
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private var dirty = false
  @ObservationIgnored private var lastScan: ContinuousClock.Instant?
  @ObservationIgnored private var indexing = false

  init(scan: HomeScan, repositories: Repositories) {
    self.scan = scan
    self.repositories = repositories
  }

  /// - Parameter indexing: whether the Indexer is still working (changed groups are then made again at most every
  ///   `HomeScan.regroupInterval`; the change that ends a run catches up).
  func libraryChanged(indexing: Bool = false) {
    self.indexing = indexing
    dirty = true
    guard task == nil else { return }
    task = Task { [weak self] in
      while let self, self.dirty {
        self.dirty = false
        if let last = self.lastScan {
          let wait = Self.minimumInterval - (ContinuousClock.now - last)
          if wait > .zero { try? await Task.sleep(for: wait) }
        }
        if let count = try? await self.repositories.cleared() { self.cleared = CategoryTotal(count) }
        if let fresh = try? await self.scan.scan(indexing: self.indexing) {
          self.summary = fresh
          self.storage = try? StorageStats.snapshot()
          self.hasLoaded = true
        }
        self.lastScan = .now
      }
      self?.task = nil
    }
  }

  /// The duplicate groups a delete is planned with, matching the Store as of now: `summary` can be some seconds old (45
  /// while indexing), and a kept shot edited since then no longer protects anything. Throws rather than use old groups.
  func groupsForDelete() async throws -> [DuplicateGroup] {
    try await scan.scan(strict: true).groups
  }

  /// "You can free about X on this iPhone": only originals on the device, capped at the space in use.
  var headlineBytes: Int64 {
    summary.onDeviceHeadline(deviceTotal: storage?.total, deviceAvailable: storage?.available)
  }

  /// The paywall's opening line when it's reached from the app (the free cleanups ran out, say): Home's own headline
  /// and categories, so it never shows a number Home doesn't. nil until Home has loaded, or below the floor.
  var paywallPitch: PaywallPitch? { PaywallPitch.make(onDeviceBytes: headlineBytes, found: summary.foundOnDevice) }

  /// One card per category, in Home's order.
  var cards: [HomeCard] {
    [
      HomeCard(kind: .duplicates, total: summary[.duplicates], unit: ("extra copy", "extra copies")),
      HomeCard(kind: .similarShots, total: summary[.similarShots], unit: ("extra shot", "extra shots")),
      HomeCard(kind: .screenshots, total: summary[.screenshots], unit: ("screenshot", "screenshots")),
      HomeCard(kind: .blurry, total: summary[.blurry], unit: ("blurry photo", "blurry photos")),
      HomeCard(kind: .bigVideos, total: summary[.bigVideos], unit: ("big video", "big videos"),
               squishSavings: summary.bigVideoSavingsOnDevice),
    ]
  }
}

struct HomeCard: Identifiable {
  let kind: CleanupCategory
  let total: CategoryTotal
  let unit: (one: String, many: String)
  /// Big videos only: about how much squishing them saves (the card's size stays their full size).
  var squishSavings: Int64 = 0

  var id: CleanupCategory { kind }

  var countText: String { "\(total.count.formatted()) \(total.count == 1 ? unit.one : unit.many)" }

  var symbol: String {
    switch kind {
    case .duplicates: "square.on.square"
    case .similarShots: "square.stack.3d.down.right"
    case .screenshots: "iphone"
    case .blurry: "camera.metering.unknown"
    case .bigVideos: "film.stack"
    }
  }

  /// Big videos are squished, not deleted: say so, with what that saves on this iPhone (Home's header counts it).
  var detail: String? {
    guard kind == .bigVideos else { return nil }
    return squishSavings > 0 ? "Squish to save \(ByteFormat.about(squishSavings))" : "Squish them to a smaller size"
  }

  /// The card's size, and which bytes it counts (`SizeWording.card`).
  var bytesText: String? { SizeWording.card(total) }
}
