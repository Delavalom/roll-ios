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
/// `scanLibrary` spends what the candidates leave of the budget on the rest of the library, so its size on this iPhone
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
    /// The scan stopped because PhotoKit isn't answering (`maxConsecutiveTimeouts` in a row).
    public var gaveUp = false
    public init(checked: Int = 0, local: Int = 0, iCloud: Int = 0, unanswered: Int = 0, timedOut: Int = 0, changed: Int = 0) {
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
  static let saveEvery = 200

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

  /// - Parameters:
  ///   - deadline: stop then, with what was found so far; the check it cuts short doesn't count as tried.
  ///   - leavingRoom: stop early enough for `scanLibrary` to follow in the same budget. Candidates nobody has checked
  ///     are never held back for it; checking known ones again gives up at most half of what's left.
  public func scan(_ candidateIDs: [String], until deadline: ContinuousClock.Instant? = nil,
                   leavingRoom: Bool = false) async throws -> Result {
    let due = Set(candidateIDs).filter { isDue($0) }
    let records = try await repositories.assetsSlim(ids: Array(due))
    func largestFirst(_ a: AssetRecord, _ b: AssetRecord) -> Bool { (a.estBytes, b.id) > (b.estBytes, a.id) }
    let unchecked = records.filter { $0.originalLocal == nil }.sorted(by: largestFirst)
    let known = records.filter { $0.originalLocal != nil }.sorted(by: largestFirst)
    var room = budget
    if leavingRoom, unchecked.count < budget {
      let rest = try await library(skipping: Set(candidateIDs))
      room -= min(rest.first.count + min(rest.again.count, Self.libraryRechecks), (budget - unchecked.count) / 2)
    }
    return try await check((unchecked + Self.turns(known, room: room - unchecked.count)).prefix(room), until: deadline)
  }

  /// Known candidates to check again when they don't all fit: the largest in half the room, the others by lot, so none
  /// is counted as on this iPhone for good after iOS offloaded it.
  private static func turns(_ known: [AssetRecord], room: Int) -> [AssetRecord] {
    guard room > 0, known.count > room else { return known }
    return known.prefix(room / 2) + known.dropFirst(room / 2).shuffled()
  }

  /// The rest of the library, once the candidates are done, in the `room` they left of the budget: never checked ones,
  /// largest first, and a few known ones again. Nothing while the iPhone is hot.
  public func scanLibrary(skipping candidateIDs: [String], after candidates: Result) async throws -> Result {
    let room = budget - candidates.checked
    // PhotoKit wasn't answering a moment ago: don't keep asking.
    guard room > 0, !candidates.gaveUp else { return Result() }
    let rest = try await library(skipping: Set(candidateIDs))
    let again = rest.again.shuffled().prefix(min(Self.libraryRechecks, max(1, room / 4)))
    let ids = Array(rest.first.prefix(room - again.count)) + again
    let byId = Dictionary(try await repositories.assetsSlim(ids: ids).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    return try await check(ids.compactMap { byId[$0] }[...], while: calm)
  }

  /// What `scanLibrary` could check now: never checked, largest first, and checked before.
  private func library(skipping candidates: Set<String>) async throws -> (first: [String], again: [String]) {
    guard calm() else { return ([], []) }
    let first = try await repositories.uncheckedOriginalIDs(), again = try await repositories.checkedOriginalIDs()
    return (first.filter { !candidates.contains($0) && isDue($0) }, again.filter { !candidates.contains($0) && isDue($0) })
  }

  private func isDue(_ id: String) -> Bool { tried[id].map { ContinuousClock.now - $0 >= recheckAfter } ?? true }

  /// Asks for each in turn, storing the answers every `saveEvery`: an app that's closed midway loses little.
  private func check(_ records: ArraySlice<AssetRecord>, until deadline: ContinuousClock.Instant? = nil,
                     while mayGoOn: () -> Bool = { true }) async throws -> Result {
    var result = Result(), local: [String] = [], iCloud: [String] = [], inARow = 0
    let checker = checker
    for record in records {
      try Task.checkCancellation()
      let left = deadline.map { min(timeout, $0 - .now) } ?? timeout
      guard left > .zero, mayGoOn() else { break }
      let answer = await Deadline.answer(within: left) { await checker.isLocal(record) }
      try Task.checkCancellation()  // a cancelled scan gives up its last check: not tried
      if answer == nil, let deadline, ContinuousClock.now >= deadline { break }
      result.checked += 1
      tried[record.id] = .now
      guard let answer else {
        result.unanswered += 1
        result.timedOut += 1
        inARow += 1
        if inARow >= Self.maxConsecutiveTimeouts {
          result.gaveUp = true
          break
        }
        continue
      }
      inARow = 0
      switch answer {
      case true?: local.append(record.id); result.local += 1
      case false?: iCloud.append(record.id); result.iCloud += 1
      case nil: result.unanswered += 1
      }
      if local.count + iCloud.count >= Self.saveEvery {
        result.changed += try await save(local: local, iCloud: iCloud)
        local = []; iCloud = []
      }
    }
    result.changed += try await save(local: local, iCloud: iCloud)
    return result
  }

  private func save(local: [String], iCloud: [String]) async throws -> Int {
    try await repositories.setOriginalLocal(local, local: true) + repositories.setOriginalLocal(iCloud, local: false)
  }
}
