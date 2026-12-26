import Foundation
import Store

extension Indexer {
  static let forgetEvery: Duration = .seconds(86_400)

  /// Clears what Roll still stores about photos that left the library over 30 days ago
  /// (`Repositories.forgetGonePhotos`). At the end of a full sync, because only then is a photo that came back while
  /// Roll was closed known to be live again: it keeps its analysis. Once a day at most. A failure is logged and tried
  /// again at the next sync; it never fails the sync.
  func forgetGonePhotos() async {
    if let lastForget, ContinuousClock.now - lastForget < Self.forgetEvery { return }
    do {
      _ = try await repo.forgetGonePhotos(goneBefore: Date(timeIntervalSinceNow: -Repositories.goneRetention))
      lastForget = .now
    } catch {
      IndexerLog.logger.error("forgetting photos gone for good failed: \(String(describing: error))")
    }
  }
}
