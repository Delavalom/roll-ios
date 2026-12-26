import Foundation
import Store

/// Home's scan, kept for the launch: the duplicate groups stay in memory and are made again only when something they're
/// made from changed (`GroupingChanges`); every other change (a decision, where an original is, words, a video probe)
/// only redoes the totals over the slim rows. Making groups reads every feature print (about 3 KB each), the most
/// expensive read in the app.
///
/// Share one between everything that needs groups: concurrent calls wait for one grouping instead of starting theirs.
public actor HomeScan {
  /// While the Indexer works its batches change the groups all the time: they're made again at most this often.
  public static let regroupInterval: Duration = .seconds(45)

  private struct Grouped {
    var library: GroupedLibrary
    /// `GroupingChanges.generation` before the rows were read.
    var generation: UInt64
    var made: ContinuousClock.Instant
  }

  private let repositories: Repositories
  private let scanner: CleanupScanner
  private let group: @Sendable () async throws -> GroupedLibrary
  private let regroupInterval: Duration
  private var changes: Task<GroupingChanges, any Error>?
  private var grouped: Grouped?
  private var grouping: Task<Grouped, any Error>?
  /// How many times the library was grouped.
  public private(set) var groupings = 0

  public init(repositories: Repositories, regroupInterval: Duration = HomeScan.regroupInterval) {
    self.init(repositories: repositories, regroupInterval: regroupInterval,
              group: CleanupScanner(repositories: repositories).grouped)
  }

  /// Tests make `group` fail.
  init(repositories: Repositories, regroupInterval: Duration = HomeScan.regroupInterval,
       group: @escaping @Sendable () async throws -> GroupedLibrary) {
    self.repositories = repositories
    self.regroupInterval = regroupInterval
    self.group = group
    scanner = CleanupScanner(repositories: repositories)
  }

  /// Fresh totals and keepers, over groups that match the Store as of this call. `indexing`: the Indexer is still
  /// working, so groups made less than `regroupInterval` ago are used even if they're behind (photos that left the
  /// library or look different since are dropped either way); the scan after it finishes catches up. If grouping fails, the totals are still
  /// fresh, over the last groups, and the next scan tries again.
  ///
  /// When the groups do match the Store, queued duplicate deletes whose photo is in none of them any more are taken off
  /// (`Repositories.unqueueDuplicates`). That writes decisions only, so it never leads to another grouping.
  ///
  /// `strict`, for planning a delete: throws if the groups can't be made, never uses the last ones.
  public func scan(indexing: Bool = false, strict: Bool = false) async throws -> CleanupSummary {
    let changes = try await observer()
    let made: Grouped
    do {
      made = try await groups(changes, asked: changes.generation, indexing: indexing)
    } catch {
      guard !strict, let grouped else { throw error }
      made = grouped
    }
    let summary = try await scanner.scan(made.library)
    // A failed write isn't worth Home's numbers: the next scan does it.
    _ = try? await repositories.unqueueDuplicates(notIn: summary.groups.map(\.queue), madeAt: made.generation,
                                                  of: changes)
    return summary
  }

  private func groups(_ changes: GroupingChanges, asked: UInt64, indexing: Bool) async throws -> Grouped {
    func usable(_ g: Grouped) -> Bool {
      g.generation >= asked || (indexing && ContinuousClock.now - g.made < regroupInterval)
    }
    if let grouped, usable(grouped) { return grouped }
    // One at a time. A grouping that started before the change we were asked about isn't enough: another follows it.
    while let grouping {
      let joined = try await grouping.value
      if usable(joined) { return joined }
    }
    let task = Task { try await regroup(changes) }
    grouping = task
    return try await task.value
  }

  private func regroup(_ changes: GroupingChanges) async throws -> Grouped {
    defer { grouping = nil }  // before anyone waiting resumes
    let generation = changes.generation  // before the read: a write that lands during it counts as a later change
    let library = try await group()
    groupings += 1
    let fresh = Grouped(library: library, generation: generation, made: .now)
    grouped = fresh
    return fresh
  }

  /// One observer for the life of the scan, registered before the first read (concurrent first calls share it).
  private func observer() async throws -> GroupingChanges {
    if let changes { return try await changes.value }
    let repositories = repositories
    let task = Task { try await repositories.observeGroupingChanges() }
    changes = task
    do { return try await task.value } catch { changes = nil; throw error }
  }
}
