import Foundation
import Observation
import Overview
import Store

/// "Month by month": which months are done, and which one to offer next. Refreshed with Home (the library changed, back
/// from swiping) and each time a month opens.
@Observable @MainActor
final class MonthsModel {
  /// Newest first.
  private(set) var months: [Months.Month] = []
  /// The first photos of the month Home offers.
  private(set) var fan: [String] = []
  /// Swiped to delete (or to an album) and not applied yet, from any month.
  private(set) var queued = 0

  @ObservationIgnored let repositories: Repositories
  @ObservationIgnored private var running: Task<Void, Never>?
  @ObservationIgnored private var again = false

  init(repositories: Repositories) { self.repositories = repositories }

  var current: Months.Month? { Months.current(months) }

  /// One refresh at a time; calls meanwhile fold into one more.
  func refresh() async {
    again = true
    if let running { return await running.value }
    let task = Task {
      while again {
        again = false
        await load()
      }
      running = nil
    }
    running = task
    await task.value
  }

  private func load() async {
    let source = Months(repositories: repositories)
    guard let loaded = try? await source.load() else { return }
    let first = Months.current(loaded)
    var ids: [String] = []
    if let first { ids = ((try? await source.left(in: first.key)) ?? []).prefix(3).map(\.id) }
    let queue = (try? await repositories.queued(for: SystemSwipefile.monthsId).map(\.assetId)) ?? []
    queued = ((try? await repositories.assets(ids: queue)) ?? []).filter { !$0.deleted }.count
    months = loaded
    fan = ids
  }
}
