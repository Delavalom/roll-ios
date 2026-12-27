import Commit
import Foundation
import GRDB
import Library
import Overview
import Ranking
@testable import Store
import Synchronization
import Testing
@testable import Squish
import SquishBridge

/// Guards `docs/data-rules/one-size.md`: a photo or video has one size, `asset.estBytes`, whichever screen says it.
struct OneSizeTests {
  static let real: Int64 = 150_000_000

  /// One minute of 1080p, guessed at 75 MB by the bitrate table; its file is 150 MB (20 Mbps).
  static func video(_ id: String = "v", subtypes: Int = 0, modified: Double = 1) -> AssetRecord {
    AssetRecord(id: id, mediaType: 2, subtypes: subtypes, created: 1_000, pixelW: 1920, pixelH: 1080, duration: 60,
                estBytes: SizeEstimator.estimate(mediaType: 2, pixelW: 1920, pixelH: 1080, duration: 60, uti: nil),
                signalsDone: true, modified: modified, source: .full, originalLocal: true)
  }

  final class Probe: VideoFormatProbing {
    let results: [String: VideoProbeResult]
    private let calls = Mutex<[String]>([])
    init(_ results: [String: VideoProbeResult]) { self.results = results }
    var probed: [String] { calls.withLock { $0 } }
    func verdict(for assetID: String) async -> VideoFormatVerdict? { results[assetID]?.verdict }
    func probe(for assetID: String) async -> VideoProbeResult? {
      calls.withLock { $0.append(assetID) }
      return results[assetID]
    }
  }

  static func passing(_ bytes: Int64 = real) -> VideoProbeResult {
    VideoProbeResult(verdict: .squishable, facts: VideoProbeFacts(codec: "avc1", fps: 30), bytes: bytes)
  }

  /// What each place says about the only video in the library.
  static func sizes(_ repo: Repositories) async throws -> [String: Int64] {
    var said: [String: Int64] = [:]
    let home = try await CleanupScanner(repositories: repo).scan()
    said["Home, Big videos"] = home[.bigVideos].bytes
    said["Home, library"] = home.library.bytes
    let pile = Preset.bigVideos.swipefile(created: 0)
    try await repo.save(pile)
    said["swipe card"] = try await SignalDeck(repositories: repo).candidates(for: pile, limit: 1, excluding: []).first?.estBytes
    let months = Months(repositories: repo)
    let month = try #require(try await months.load().first)
    said["month card"] = try await months.left(in: month.key).first?.estBytes
    said["Squish list"] = try await SquishCatalog.load(repositories: repo, keep4K: false).items.first?.estimatedBytes
    try await repo.save(Months.swipefile(created: 0))
    try await repo.record(DecisionRecord(swipefileId: SystemSwipefile.monthsId, assetId: "v", verdict: .action, decidedAt: 1))
    said["delete sheet"] = try await CommitPlanner.load(swipefileIds: [SystemSwipefile.monthsId], repositories: repo,
                                                        isPro: true, quotaRemaining: 0, protecting: []).plan.estBytes
    try await repo.recordApplied([], deletedAssetIds: ["v"])
    said["cleared so far"] = try await repo.cleared().onDevice
    return said
  }

  @Test func everyPlaceSaysTheSizeOfTheFile() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Self.video()])
    #expect(try await repo.asset(id: "v")?.estBytes == 75_000_000, "the guess")
    try await SquishFormatScreen(probe: Probe(["v": Self.passing()]), repositories: repo).run()
    try await repo.upsertAssets([Self.video()])  // the next launch's sync brings the guess again
    let savings = try await CleanupScanner(repositories: repo).scan().bigVideoSavings
    #expect(savings == 117_340_800, "about 117 MB of 150, never more than the video is said to be")
    let said = try await Self.sizes(repo)
    let wrong = said.filter { $0.value != Self.real }.keys.sorted()
    #expect(said.count == 7 && wrong.isEmpty)
    print("one-size: \(wrong.count) of \(said.count) places don't say the file's size")
  }

  /// Dolby Vision, what iPhones film by default, is refused; its size counts all the same.
  @Test func aRefusedVideoIsSizedByItsFile() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Self.video()])
    try await SquishFormatScreen(probe: Probe(["v": VideoProbeResult(verdict: .dolbyVision, bytes: Self.real)]),
                                 repositories: repo).run()
    let catalog = try await SquishCatalog.load(repositories: repo, keep4K: false)
    #expect(catalog.items.isEmpty && catalog.hdrKept.map(\.estimatedBytes) == [Self.real])
    #expect(try await CleanupScanner(repositories: repo).scan()[.bigVideos].bytes == Self.real)
  }

  /// A video refused before Roll kept sizes, and slow motion, which Squish never reads: the size, and nothing else.
  @Test func bigVideosSquishNeverOffersAreSizedToo() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    var cloud = Self.video("cloud", subtypes: SquishCandidates.videoHighFrameRate)
    cloud.originalLocal = false
    try await repo.upsertAssets([Self.video("refused"), cloud,
                                 Self.video("slowmo", subtypes: SquishCandidates.videoHighFrameRate)])
    try await repo.recordSquishRefusal(assetId: "refused", reason: SquishRefusal.hdrVideoKept)
    let probe = Probe(["refused": VideoProbeResult(verdict: .dolbyVision, bytes: 90_000_000), "slowmo": Self.passing()])
    let screen = SquishFormatScreen(probe: probe, repositories: repo)
    #expect(try await screen.screen().changed == false, "neither is offered, so no format is checked")
    let first = try await screen.sizeTheRest()
    #expect(first == SquishFormatScreen.Screening(sized: 2) && first.changed)
    #expect(Set(probe.probed) == ["refused", "slowmo"], "nothing is asked about a video in iCloud")
    #expect(try await repo.assets(ids: ["refused", "slowmo", "cloud"]).map(\.estBytes) == [90_000_000, Self.real, 75_000_000])
    #expect(try await repo.passedVideoProbes().isEmpty)
    #expect(try await SquishCatalog.load(repositories: repo, keep4K: false).items.isEmpty)
    let again = try await SquishFormatScreen(probe: probe, repositories: repo).sizeTheRest()
    #expect(!again.changed && probe.probed.count == 2, "once read, a size isn't read again")
  }

  /// A long screen recording Squish could take but wouldn't make 30% smaller, and a video that passed its format check
  /// without a size: no format check will read either again.
  @Test func bigVideosNoFormatCheckReadsAreSizedToo() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    var recording = Self.video("recording")
    (recording.pixelW, recording.pixelH, recording.duration) = (886, 1920, 100)
    recording.estBytes = SizeEstimator.estimate(mediaType: 2, pixelW: 886, pixelH: 1920, duration: 100, uti: nil)
    #expect(SquishCandidates.isCandidate(recording) && SquishPlanner.offer(for: recording, keep4K: false) == nil)
    try await repo.upsertAssets([recording, Self.video("passed")])
    try await repo.recordVideoProbePassed(assetId: "passed", facts: VideoProbeFacts(codec: "avc1", fps: 30), bytes: nil)
    let screen = SquishFormatScreen(probe: Probe(["recording": Self.passing(), "passed": Self.passing()]), repositories: repo)
    #expect(try await screen.screen().changed == false)
    #expect(try await screen.sizeTheRest().sized == 2)
    #expect(try await repo.assets(ids: ["recording", "passed"]).map(\.estBytes) == [Self.real, Self.real])
  }

  /// Reading a size isn't a format check: a refusal that lapses (a favourite) is checked again in the same launch.
  @Test func aVideoReadForItsSizeStillHasItsFormatChecked() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Self.video()])
    try await repo.recordSquishRefusal(assetId: "v", reason: SquishRefusal.hdrVideoKept)
    let screen = SquishFormatScreen(probe: Probe(["v": VideoProbeResult(verdict: .dolbyVision, bytes: Self.real)]),
                                    repositories: repo)
    #expect(try await screen.sizeTheRest().sized == 1)
    try await repo.upsertAssets([Self.video(modified: 2)])
    #expect(try await SquishCatalog.load(repositories: repo, keep4K: false).items.map(\.assetID) == ["v"])
    #expect(try await screen.run() == 1)
    #expect(try await SquishCatalog.load(repositories: repo, keep4K: false).items.isEmpty)
  }

  /// The copy a squish made is a file Roll wrote: its size is known before the library reports it.
  @Test func aSquishedCopyIsSizedByItsFile() async throws {
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([Self.video("original")])
    try await repo.journalBegin(assetID: "original", originalBytes: Self.real, newBytes: 33_000_000)
    try await repo.journalNoteNewAsset(assetID: "original", newAssetID: "copy")
    try await repo.upsertAssets([Self.video("copy")])
    #expect(try await repo.asset(id: "copy")?.estBytes == 33_000_000)
    try await repo.updateTypes([(id: "copy", uti: "public.mpeg-4", estBytes: 75_000_000)])
    try await repo.pruneJournal(olderThan: .distantFuture)
    try await repo.upsertAssets([Self.video("copy", modified: 9)])
    #expect(try await repo.asset(id: "copy")?.estBytes == 33_000_000, "and no guess comes back")
  }

  /// Favouriting a video lapses what the probe found, not its size. A short 4K clip must still be offered then, or
  /// nothing would probe it again.
  @Test func aLapsedProbeKeepsTheSizeAndTheOffer() async throws {
    func clip(_ modified: Double) -> AssetRecord {
      AssetRecord(id: "v", mediaType: 2, subtypes: 0, created: 1, pixelW: 3840, pixelH: 2160, duration: 10,
                  estBytes: 56_250_000, signalsDone: true, modified: modified, source: .full, originalLocal: true)
    }
    let repo = Repositories(try AppDatabase.inMemory())
    try await repo.upsertAssets([clip(1)])
    let result = VideoProbeResult(verdict: .squishable, facts: VideoProbeFacts(codec: "hvc1", fps: 30), bytes: 28_375_000)
    try await SquishFormatScreen(probe: Probe(["v": result]), repositories: repo).run()
    try await repo.upsertAssets([clip(2)])
    #expect(try await repo.videoProbeFacts().isEmpty)
    #expect(try await SquishCatalog.load(repositories: repo, keep4K: false).items.map(\.estimatedBytes) == [28_375_000])
    try await SquishFormatScreen(probe: Probe(["v": result]), repositories: repo).run()
    #expect(try await repo.passedVideoProbes() == ["v"])
  }

  /// v14 carries over what earlier versions had read, and only that.
  @Test func v14BringsTheSizesAlreadyRead() async throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v13")
    try await queue.write { db in
      try db.execute(sql: """
        INSERT INTO asset (id, mediaType, subtypes, estBytes, deleted) VALUES
          ('probed', 2, 0, 75, 0), ('unread', 2, 0, 75, 0), ('copy', 2, 0, 75, 0), ('dropped', 2, 0, 75, 0), ('gone', 2, 0, 75, 1);
        INSERT INTO videoProbe (assetId, verdict, probedAt, codec, bytes, fps) VALUES
          ('probed', 'squishable', 1, 'avc1', 150, 30), ('unread', 'squishable', 1, 'avc1', NULL, 30),
          ('gone', 'squishable', 1, 'avc1', 150, 30);
        INSERT INTO squishJournal (assetID, newAssetID, state, createdAt, updatedAt, originalBytes, newBytes) VALUES
          ('a', 'copy', 'committed', 1, 1, 150, 33), ('b', 'dropped', 'discarded', 1, 1, 150, 33);
        """)
    }
    let repo = Repositories(try AppDatabase(queue))
    let rows = try await repo.assets(ids: ["probed", "unread", "copy", "dropped", "gone"])
    #expect(rows.map(\.estBytes) == [150, 75, 33, 75, 75])
    #expect(rows.map(\.fileBytes) == [150, nil, 33, nil, nil])
    #expect(try await repo.videoProbeFacts() == ["probed": VideoProbeFacts(codec: "avc1", fps: 30),
                                                 "unread": VideoProbeFacts(codec: "avc1", fps: 30)])
  }
}
