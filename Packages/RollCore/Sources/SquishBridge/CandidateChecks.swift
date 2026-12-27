import Foundation
import Overview
import Store

/// The checks that follow indexing: where the cleanup candidates' originals are, then the formats
/// of local big videos (`SquishFormatScreen`). The app runs them once its type lookups have drained, outside the
/// indexing task (a PhotoKit request that never answers can't hold indexing up; both checks time out), and again when
/// a later indexing loop drains. Keep one for the launch: the scanner and the screen remember what they checked, so a
/// repeat round only checks what's new.
///
/// One round at a time. A call made during a round returns nil and folds into one more round after it, with the
/// latest candidates; the running caller gets the outcome of both.
public actor CandidateChecks {
  public struct Outcome: Sendable, Equatable {
    /// Distinct ids the locality check was given.
    public var candidates = 0
    public var locality = LocalityScanner.Result(checked: 0, local: 0, iCloud: 0, unanswered: 0)
    public var formats = SquishFormatScreen.Screening()
    /// A check threw before its end.
    public var incomplete = false
    public var rounds = 0
    public var elapsed: Duration = .zero

    public init() {}

    /// Whether the Store now says something else (Home's numbers and Squish's list should refresh). A check that
    /// answers what's already stored isn't a change; a format is only probed while none is stored, so each counts.
    /// One that stopped partway may have stored some answers, so it counts too.
    public var changed: Bool { incomplete || locality.changed > 0 || formats.changed }

    mutating func add(_ other: Outcome) {
      candidates = max(candidates, other.candidates)
      locality.checked += other.locality.checked
      locality.local += other.locality.local
      locality.iCloud += other.locality.iCloud
      locality.unanswered += other.locality.unanswered
      locality.timedOut += other.locality.timedOut
      locality.changed += other.locality.changed
      formats.refused += other.formats.refused
      formats.recorded += other.formats.recorded
      formats.timedOut += other.formats.timedOut
      formats.sized += other.formats.sized
      formats.gaveUp = formats.gaveUp || other.formats.gaveUp
      incomplete = incomplete || other.incomplete
      rounds += other.rounds
      elapsed += other.elapsed
    }
  }

  let repositories: Repositories
  let home: HomeScan
  let locality: LocalityScanner
  let formats: SquishFormatScreen
  private var running = false
  /// A call made during a round: its candidates (`.some(nil)`: compute them).
  private var queued: [String]??

  /// `home`: Home's own scan, so candidates computed here reuse (or wait for) its groups; nil makes a separate one.
  public init(repositories: Repositories, home: HomeScan? = nil, locality: LocalityScanner,
              formats: SquishFormatScreen) {
    self.repositories = repositories
    self.home = home ?? HomeScan(repositories: repositories)
    self.locality = locality
    self.formats = formats
  }

  /// `homeCandidates`: Home's latest `CleanupSummary.localityCandidates` (reusing its duplicate groups); nil when Home
  /// hasn't scanned yet, then they're computed with a `HomeScan.scan()`. Squish's items are added either
  /// way. `onChange` is called each time the Store says something new: after the candidates and formats, after
  /// the rest of the library, which can take a minute, then after the other big videos' sizes. Returns nil when folded
  /// into the running round.
  public func run(homeCandidates: [String]?, onChange: @Sendable () async -> Void = {}) async -> Outcome? {
    guard !running else {
      queued = .some(homeCandidates)
      return nil
    }
    running = true
    defer { running = false }
    var total = Outcome()
    var next: [String]?? = .some(homeCandidates)
    while case .some(let candidates) = next {
      next = nil
      total.add(await round(candidates, onChange))
      next = queued  // calls made during the round
      queued = nil
    }
    return total
  }

  private func round(_ homeCandidates: [String]?, _ onChange: @Sendable () async -> Void) async -> Outcome {
    let start = ContinuousClock.now
    var outcome = Outcome()
    outcome.rounds = 1
    let catalog = try? await SquishCatalog.load(repositories: repositories, keep4K: false)
    var ids: [String]
    if let homeCandidates {
      ids = homeCandidates
    } else {
      ids = (try? await home.scan().localityCandidates) ?? []
    }
    ids += catalog?.items.map(\.assetID) ?? []
    outcome.candidates = Set(ids).count
    do { outcome.locality = try await locality.scan(ids, leavingRoom: true) } catch { outcome.incomplete = true }
    // Videos found on this iPhone just now are probed in this round too: the catalog is reloaded then.
    let screened = outcome.locality.local > 0 ? nil : catalog
    do { outcome.formats = try await formats.screen(catalog: screened) } catch { outcome.incomplete = true }
    if outcome.changed { await onChange() }
    var rest = Outcome()
    do { rest.locality = try await locality.scanLibrary(skipping: ids, after: outcome.locality) } catch { rest.incomplete = true }
    if rest.changed { await onChange() }
    // Last: a big video no list asked about (slow motion) may only just have been found on this iPhone.
    if !outcome.formats.gaveUp, !rest.locality.gaveUp {
      let sizes = await sizeTheRest()
      if sizes.changed { await onChange() }
      outcome.add(sizes)
    }
    outcome.add(rest)
    outcome.elapsed = ContinuousClock.now - start
    return outcome
  }

  private func sizeTheRest() async -> Outcome {
    var outcome = Outcome()
    do {
      outcome.formats = try await formats.sizeTheRest()
      // Its real size can make a video worth offering, and then its format has to be checked.
      guard outcome.formats.sized > 0, !outcome.formats.gaveUp else { return outcome }
      var offered = Outcome()
      offered.formats = try await formats.screen()
      outcome.add(offered)
    } catch { outcome.incomplete = true }
    return outcome
  }
}
