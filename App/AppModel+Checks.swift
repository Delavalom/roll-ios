import Foundation
import Indexer
import Monitor
import Overview
import SquishBridge
import Store

/// The work around indexing that runs outside its loop: the opt-in iCloud upgrade, the locality and format checks.
/// Moved out of AppModel.swift unchanged (that file's size limit).
extension AppModel {
  /// The opt-in iCloud upgrade (it downloads full images): watched for its whole run, so it runs only while it's on,
  /// preview rows are left, and the iPhone is on Wi-Fi (not expensive or constrained) and charging. When a condition
  /// fails the Indexer is cancelled and local indexing resumes without the network.
  func refreshUpgrade() {
    guard environment.isLive else { return }
    if upgradeMonitor == nil {
      let indexer = indexer, text = textIndexer
      let supervisor = ICloudUpgradeSupervisor(
        run: { [weak self] in
          #if DEBUG
          QARuntime.shared?.log.write("upgrade_pass", ["state": .string("started")])
          #endif
          // Words only after a finished upgrade: a cancelled one (backgrounded, Wi-Fi or charging lost) must not
          // start a network text pass.
          if (try? await indexer.run(allowNetwork: true, upgradePreviews: true)) != nil {
            _ = try? await text.run(allowNetwork: true)
          }
          await MainActor.run {
            guard let self else { return }
            Task { self.previewCount = (try? await self.repositories.previewAssetCount()) ?? self.previewCount }
            self.bumpLibrary()
          }
        },
        cancel: { [weak self] in
          #if DEBUG
          QARuntime.shared?.log.write("upgrade_pass", ["state": .string("cancelled: Wi-Fi or charging stopped")])
          #endif
          await indexer.cancel()
          await text.cancel()
          await MainActor.run { self?.startIndexing() }  // local work goes on without the network
        })
      upgradeMonitor = ICloudUpgradeMonitor(supervisor: supervisor)
    }
    upgradeMonitor?.refresh(enabled: improveWithICloud, pending: previewCount > 0)
  }

  /// The taste scan's numbers, once the newest photos are analysed: checks where the originals of the biggest candidates
  /// are before adding up (`CandidateChecks.firstLook`: at most 8 s), since nothing has on a fresh install.
  func tasteScanResults() async throws -> CleanupSummary {
    guard environment.isLive else { return try await CleanupScanner(repositories: repositories).scan() }
    let look = try await checks.firstLook()
    #if DEBUG
    let ms = Int(look.elapsed / .milliseconds(1))
    QARuntime.shared?.log.write("first_look", [
      "checked": .int(look.checked), "local": .int(look.local), "formats": .int(look.formats), "ms": .int(ms),
    ])
    #endif
    return look.summary
  }

  /// Home is on screen again: photos kept (or taken back) in a category's pile change its card, and nothing else
  /// signals that.
  func refreshIfKeepsChanged() async {
    guard onboardingComplete, home.hasLoaded, let kept = try? await KeptPhotos.load(repositories),
          kept != home.summary.kept else { return }
    bumpLibrary()
  }

  /// After indexing has drained: checks where the originals of cleanup candidates are (Home's latest candidates, so
  /// its duplicate groups are reused, plus Squish's; not-yet-checked first, largest first, each at most once an hour),
  /// then local big videos' formats, then where the rest of the library's originals are, at utility priority with
  /// network off. Home hears after each part. Unknown counts as iCloud until then. Runs outside `indexTask`; a call during a round makes one more round after it (`CandidateChecks`).
  func startChecks() {
    guard environment.isLive, access.canRead else { return }
    let checks = checks, candidates = home.hasLoaded ? home.summary.localityCandidates : nil
    Task.detached(priority: .utility) { [weak self] in
      let outcome = await checks.run(homeCandidates: candidates) { [weak self] in await self?.bumpLibrary() }
      guard let outcome else { return }  // folded into a running round
      #if DEBUG
      let ms = Int(outcome.elapsed.components.seconds * 1000
                   + outcome.elapsed.components.attoseconds / 1_000_000_000_000_000)
      QARuntime.shared?.log.write("locality_scan", [
        "candidates": .int(outcome.candidates), "checked": .int(outcome.locality.checked),
        "local": .int(outcome.locality.local), "iCloud": .int(outcome.locality.iCloud),
        "changed": .int(outcome.locality.changed),
        "unanswered": .int(outcome.locality.unanswered), "timedOut": .int(outcome.locality.timedOut),
        "formats": .int(outcome.formats.recorded), "rounds": .int(outcome.rounds), "ms": .int(ms),
      ])
      #endif
    }
  }

  /// Probes local big videos' formats so Squish and Home's savings leave Dolby Vision (and ProRes/Log) out.
  func screenSquishFormats() async {
    guard environment.isLive, access == .full || access == .limited else { return }
    // Passes change Home's squish savings too, not only refusals. One that threw may have stored some results.
    let screening = try? await squishScreen.screen()
    if screening?.changed != false { bumpLibrary() }
  }
}
