import Foundation
import Overview
import Store

/// The taste scan's numbers. On a fresh install nobody has checked where any original is, so adding up what's on this
/// iPhone gives 0. The first look checks before it adds up, inside a wait a new user accepts, and the summary holds only
/// what was confirmed: the rest stays "in iCloud or not checked yet" (docs/data-rules/on-phone-totals.md).
extension CandidateChecks {
  public struct FirstLook: Sendable, Equatable {
    public var summary: CleanupSummary
    public var checked = 0
    public var local = 0
    /// Video formats read (a big video's savings count only then).
    public var formats = 0
    /// The checks alone, without the scans around them.
    public var elapsed: Duration = .zero
  }

  /// About 250 checks at the 32 ms each took on an iPhone 13 Pro Max.
  public static let firstLookTime: Duration = .seconds(8)
  /// The most items checked however fast PhotoKit answers.
  public static let firstLookItems = 1_000
  /// Items per turn. Reading a video's format takes longer than placing an original, so a turn of either is about as long.
  static let deletionsPerTurn = 20
  static let videosPerTurn = 5

  /// Checks the candidates that free the most first, deletions and big videos taking turns: either alone could use up
  /// the time and add nothing (Squish leaves Dolby Vision videos as they are). Stops after `within` or `items`; a check
  /// that fails or doesn't answer never holds the taste scan up. `run` goes on from here later: same scanner, same groups.
  public func firstLook(within time: Duration = CandidateChecks.firstLookTime,
                        items limit: Int = CandidateChecks.firstLookItems) async throws -> FirstLook {
    var look = FirstLook(summary: try await home.scan())
    let start = ContinuousClock.now
    let deadline = start + time
    var deletions = look.summary.freeableItems.filter { !$0.isSquish }.map(\.id)[...]
    var videos = look.summary.freeableItems.filter(\.isSquish).map(\.id)[...]
    var stopped = false
    while !stopped, look.checked < limit, ContinuousClock.now < deadline, !(deletions.isEmpty && videos.isEmpty) {
      let photos = Array(deletions.prefix(min(Self.deletionsPerTurn, limit - look.checked)))
      deletions = deletions.dropFirst(photos.count)
      stopped = await !turn(photos, areVideos: false, until: deadline, &look)
      guard !stopped else { break }
      let clips = Array(videos.prefix(min(Self.videosPerTurn, limit - look.checked)))
      videos = videos.dropFirst(clips.count)
      stopped = await !turn(clips, areVideos: true, until: deadline, &look)
    }
    look.elapsed = ContinuousClock.now - start
    if look.checked > 0 { look.summary = try await home.scan() }
    return look
  }

  /// False when PhotoKit isn't answering or a check failed: no more turns.
  private func turn(_ ids: [String], areVideos: Bool, until deadline: ContinuousClock.Instant,
                    _ look: inout FirstLook) async -> Bool {
    guard !ids.isEmpty else { return true }
    do {
      let placed = try await locality.scan(ids, until: deadline)
      look.checked += placed.checked
      look.local += placed.local
      if areVideos, placed.local > 0 {
        let onPhone = Set(try await repositories.assetsSlim(ids: ids).filter { $0.locality == .onDevice }.map(\.id))
        let passed = try await repositories.passedVideoProbes()
        look.formats += try await formats.probe(ids.filter { onPhone.contains($0) && !passed.contains($0) },
                                                until: deadline).recorded
      }
      return placed.timedOut < LocalityScanner.maxConsecutiveTimeouts
    } catch {
      return false
    }
  }
}
