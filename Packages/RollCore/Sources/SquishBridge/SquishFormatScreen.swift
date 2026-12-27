import Foundation
import Library
import Squish
import Store

/// Finds the videos Squish would refuse at export time (Dolby Vision, ProRes, Apple Log) before they can be selected,
/// by reading each local candidate's track format, in the background. Results are stored per asset and hold while the
/// asset is unchanged: a pass in `videoProbe` (the video may then start selected), a refusal in `squishRefusal` (it
/// leaves the list and the savings). Videos only in iCloud aren't probed (nothing is downloaded). One probing task at
/// a time: a call made while one runs waits for it instead of starting another.
///
/// The same reading gives the file's size, for refused videos too. After the candidates, a pass reads the size of the
/// other big local videos still sized by a guess (slow motion, or refused before Roll kept sizes): the size only, so
/// what Squish offers doesn't change (docs/data-rules/one-size.md).
///
/// Each probe gets `timeout`. One that doesn't answer records nothing (the video isn't selected by default) and isn't
/// probed again until the next launch; after `maxConsecutiveTimeouts` in a row the pass stops (PhotoKit isn't
/// answering).
public actor SquishFormatScreen {
  /// What one pass did.
  public struct Screening: Sendable, Equatable {
    /// Newly refused (Dolby Vision, ProRes, Apple Log).
    public var refused: Int
    /// Results stored: passes and refusals.
    public var recorded: Int
    public var timedOut: Int
    /// Sizes read for videos Squish doesn't offer.
    public var sized: Int
    public init(refused: Int = 0, recorded: Int = 0, timedOut: Int = 0, sized: Int = 0) {
      self.refused = refused; self.recorded = recorded; self.timedOut = timedOut; self.sized = sized
    }
    /// Whether the Store says something new.
    public var changed: Bool { recorded + sized > 0 }
  }

  /// Opening a local video and reading its track formats takes well under a second.
  public static let defaultTimeout: Duration = .seconds(10)
  public static let maxConsecutiveTimeouts = 3

  private let probe: any VideoFormatProbing
  private let repositories: Repositories
  private let timeout: Duration
  /// Probed with an answer during this launch (an unreadable video is tried again on the next pass).
  private var probed: Set<String> = []
  /// Probes that timed out during this launch: tried again next launch.
  private var timedOut: Set<String> = []
  private var running: Task<Screening, Error>?

  public init(probe: any VideoFormatProbing, repositories: Repositories,
              timeout: Duration = SquishFormatScreen.defaultTimeout) {
    self.probe = probe
    self.repositories = repositories
    self.timeout = timeout
  }

  /// Probes the local video candidates without a stored result. Returns how many were newly refused.
  @discardableResult
  public func run() async throws -> Int {
    try await screen().refused
  }

  /// One pass over `catalog` (a fresh `SquishCatalog.load` when nil; pass one the caller just loaded to save a read).
  @discardableResult
  public func screen(catalog: SquishCatalog? = nil) async throws -> Screening {
    if let running { return try await running.value }
    let task = Task { try await self.probeAll(catalog) }
    running = task
    defer { running = nil }
    return try await task.value
  }

  private func probeAll(_ given: SquishCatalog?) async throws -> Screening {
    let catalog: SquishCatalog
    if let given { catalog = given } else { catalog = try await SquishCatalog.load(repositories: repositories, keep4K: false) }
    let passed = try await repositories.passedVideoProbes()
    // `cloudOnly`: the original isn't known to be on this iPhone (not checked yet counts as iCloud).
    var screening = try await probe(catalog.items.filter {
      $0.kind == .video && !passed.contains($0.assetID) && !catalog.cloudOnly.contains($0.assetID)
    }.map(\.assetID))
    guard screening.timedOut < Self.maxConsecutiveTimeouts else { return screening }  // PhotoKit may not be answering
    let rest = try await probe(try await neverOffered(), sizeOnly: true)
    screening.sized = rest.sized
    screening.timedOut += rest.timedOut
    return screening
  }

  /// Big local videos still sized by a guess that no squish probe will read: refused, or a kind Squish never takes.
  private func neverOffered() async throws -> [String] {
    let ids = try await repositories.guessedVideoIDs(over: SquishCandidates.minVideoBytes)
    let refused = Set(try await repositories.activeSquishRefusals().map(\.assetId))
    let offered = Set(try await repositories.assetsSlim(ids: ids).filter { SquishCandidates.isCandidate($0) }.map(\.id))
    return ids.filter { refused.contains($0) || !offered.contains($0) }
  }

  /// Probes `ids`: videos Squish offers, without a stored result and known to be on this iPhone. Stops at `deadline`
  /// with what it stored; the probe that cuts short is tried again on the next pass. `sizeOnly`: any local videos, and
  /// only their size is stored.
  func probe(_ ids: [String], until deadline: ContinuousClock.Instant? = nil,
             sizeOnly: Bool = false) async throws -> Screening {
    var screening = Screening(), inARow = 0
    let probe = probe
    for id in ids where !probed.contains(id) && !timedOut.contains(id) {
      try Task.checkCancellation()
      let left = deadline.map { min(timeout, $0 - .now) } ?? timeout
      guard left > .zero else { break }
      let answer = await Deadline.answer(within: left) { await probe.probe(for: id) }
      try Task.checkCancellation()
      if answer == nil, let deadline, ContinuousClock.now >= deadline { break }
      guard let answer else {
        timedOut.insert(id)
        screening.timedOut += 1
        inARow += 1
        if inARow >= Self.maxConsecutiveTimeouts { break }
        continue
      }
      inARow = 0
      guard let result = answer else { continue }
      probed.insert(id)
      if sizeOnly {
        if let bytes = result.bytes, try await repositories.recordFileBytes(assetId: id, bytes: bytes) { screening.sized += 1 }
        continue
      }
      screening.recorded += 1
      switch result.verdict {
      case .squishable:
        // What the file measured lets the plan drop a video that's already compact (`SquishPlanner.offer`).
        try await repositories.recordVideoProbePassed(assetId: id, facts: result.facts ?? VideoProbeFacts(), bytes: result.bytes)
        continue
      case .dolbyVision:
        try await repositories.recordSquishRefusal(assetId: id, reason: SquishRefusal.hdrVideoKept)
        screening.refused += 1
      case .proRes, .appleLog:
        try await repositories.recordSquishRefusal(assetId: id, reason: SquishRefusal.text(for: .unsupportedFormat))
        screening.refused += 1
      }
      if let bytes = result.bytes { try await repositories.recordFileBytes(assetId: id, bytes: bytes) }
    }
    return screening
  }
}
