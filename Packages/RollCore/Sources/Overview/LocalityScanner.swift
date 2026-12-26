import Foundation
import Library
import Store

/// Whether an asset's original resource is on this iPhone, asked with network access off (never downloads).
public protocol LocalityChecking: Sendable {
  /// true: on the device; false: only in iCloud; nil: no answer (missing, cancelled).
  func isLocal(_ record: AssetRecord) async -> Bool?
}

/// Checks where the originals of cleanup candidates are (`CleanupSummary.localityCandidates`, plus Squish's), so
/// "You can free about X on this iPhone" counts only originals that are on the device. Not-yet-checked items go first,
/// largest first; then known ones are re-checked, largest first (iOS offloads originals over time); at most `budget`
/// per scan. Keep one scanner for the launch: an item it tried (answered or not) isn't tried again for `recheckAfter`,
/// so repeated scans only check what's new. Each check gets `timeout`: one that doesn't answer counts as not checked
/// (the stored locality stays; unknown counts as iCloud), and after `maxConsecutiveTimeouts` in a row the scan stops
/// (PhotoKit isn't answering). Run it at utility priority.
///
/// `thenLibrary` spends what the candidates leave of the budget on the rest of the library, so its size on this iPhone
/// becomes whole too (docs/data-rules/on-phone-totals.md). One check took about 32 ms on an iPhone 13 Pro Max, so a full
/// round is about a minute of work whatever is in it; the rest is left alone while the iPhone is hot.
public actor LocalityScanner {
  public struct Result: Sendable, Equatable {
    public var checked: Int
    public var local: Int
    public var iCloud: Int
    /// No answer, including `timedOut`.
    public var unanswered: Int
    public var timedOut: Int
    /// Answers that differ from what was stored (a first answer does): the only ones written.
    public var changed: Int
    public init(checked: Int, local: Int, iCloud: Int, unanswered: Int, timedOut: Int = 0, changed: Int = 0) {
      self.checked = checked; self.local = local; self.iCloud = iCloud; self.unanswered = unanswered
      self.timedOut = timedOut; self.changed = changed
    }
  }

  public static let defaultBudget = 2_000
  public static let defaultRecheckAfter: Duration = .seconds(3_600)
  /// A local original answers with its first chunk and an iCloud-only one fails at once, both in milliseconds.
  public static let defaultTimeout: Duration = .seconds(5)
  public static let maxConsecutiveTimeouts = 3
  /// Items outside the candidates checked again per scan, picked at random so all of them get their turn: iOS may have
  /// offloaded some since (about 8 s of work).
  public static let libraryRechecks = 250

  private let repositories: Repositories
  private let checker: any LocalityChecking
  private let budget: Int
  private let recheckAfter: Duration
  private let timeout: Duration
  /// Whether the iPhone is cool enough for the rest of the library.
  private let calm: @Sendable () -> Bool
  /// When each item was last tried by this scanner.
  private var tried: [String: ContinuousClock.Instant] = [:]

  public init(repositories: Repositories, checker: any LocalityChecking, budget: Int = LocalityScanner.defaultBudget,
              recheckAfter: Duration = LocalityScanner.defaultRecheckAfter,
              timeout: Duration = LocalityScanner.defaultTimeout,
              calm: @escaping @Sendable () -> Bool = LocalityScanner.isCalm) {
    self.repositories = repositories; self.checker = checker; self.budget = budget
    self.recheckAfter = recheckAfter; self.timeout = timeout; self.calm = calm
  }

  /// Below thermal `serious`.
  public static let isCalm: @Sendable () -> Bool = {
    [.nominal, .fair].contains(ProcessInfo.processInfo.thermalState)
  }

  private func isDue(_ id: String, _ now: ContinuousClock.Instant) -> Bool {
    tried[id].map { now - $0 >= recheckAfter } ?? true
  }

  /// - Parameters:
  ///   - deadline: stop then, with what was found so far; the check it cuts short doesn't count as tried.
  ///   - thenLibrary: also check the rest of the library, after the candidates nobody has checked.
  public func scan(_ candidateIDs: [String], until deadline: ContinuousClock.Instant? = nil,
                   thenLibrary: Bool = false) async throws -> Result {
    let now = ContinuousClock.now
    let candidates = Set(candidateIDs)
    let due = candidates.filter { isDue($0, now) }
    let records = try await repositories.assetsSlim(ids: Array(due))
    func largestFirst(_ a: AssetRecord, _ b: AssetRecord) -> Bool { (a.estBytes, b.id) > (b.estBytes, a.id) }
    let unchecked = records.filter { $0.originalLocal == nil }.sorted(by: largestFirst)
    let known = records.filter { $0.originalLocal != nil }.sorted(by: largestFirst)
    let rest = thenLibrary
      ? try await library(room: budget - unchecked.count, known: known.count, skipping: candidates, now: now)
      : (first: [], again: [])
    let restIDs = Set((rest.first + rest.again).map(\.id))
    let ordered = unchecked + rest.first + known + rest.again
    var local: [String] = [], iCloud: [String] = [], unanswered = 0, checked = 0, timedOut = 0, inARow = 0
    let checker = checker
    for record in ordered.prefix(budget) {
      try Task.checkCancellation()
      if restIDs.contains(record.id), !calm() { continue }
      let left = deadline.map { min(timeout, $0 - .now) } ?? timeout
      guard left > .zero else { break }
      let answer = await Deadline.answer(within: left) { await checker.isLocal(record) }
      try Task.checkCancellation()  // a cancelled scan gives up its last check: not tried
      if answer == nil, let deadline, ContinuousClock.now >= deadline { break }
      checked += 1
      tried[record.id] = .now
      guard let answer else {
        unanswered += 1
        timedOut += 1
        inARow += 1
        if inARow >= Self.maxConsecutiveTimeouts { break }
        continue
      }
      inARow = 0
      switch answer {
      case true?: local.append(record.id)
      case false?: iCloud.append(record.id)
      case nil: unanswered += 1
      }
    }
    let changed = try await repositories.setOriginalLocal(local, local: true)
      + repositories.setOriginalLocal(iCloud, local: false)
    return Result(checked: checked, local: local.count, iCloud: iCloud.count, unanswered: unanswered,
                  timedOut: timedOut, changed: changed)
  }

  /// The rest of the library: `first`, never checked, largest first, in at most the part of `room` that leaves half of
  /// it to known candidates (their answers are Home's headline); `again`, a few known ones.
  private func library(room: Int, known: Int, skipping candidates: Set<String>,
                       now: ContinuousClock.Instant) async throws -> (first: [AssetRecord], again: [AssetRecord]) {
    guard room > 0, calm() else { return ([], []) }
    func pick(_ ids: [String], _ count: Int) async throws -> [AssetRecord] {
      let ids = Array(ids.lazy.filter { !candidates.contains($0) && self.isDue($0, now) }.prefix(count))
      let byId = Dictionary(try await repositories.assetsSlim(ids: ids).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
      return ids.compactMap { byId[$0] }
    }
    let first = try await pick(repositories.uncheckedOriginalIDs(), room - min(known, room / 2))
    return (first, try await pick(repositories.checkedOriginalIDs().shuffled(), Self.libraryRechecks))
  }
}
