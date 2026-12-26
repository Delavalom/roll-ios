import Commit
import Embedding
import Foundation
@testable import Ranking
import Store
import Testing

/// Guards docs/data-rules/album-truth.md: photos the person answered "Not now" to (or left out) are never offered for
/// that album again, also with a photo below them that Roll can't read. The engine, the inbox and the album's queue
/// run as the app runs them.
struct LivingOfferTests {
  static let query = "screenshots of chats", album = "Chats"

  enum Stuck: CaseIterable { case failedLoads, iCloudOnly }

  final class World {
    let dir: URL, repo: Repositories, vectors: VectorStore, engine: SwipefileEngine
    var inbox = LivingAlbumInbox()
    private var rng = SeededRNG(seed: 11)
    private let near: [Float]

    init() async throws {
      dir = FileManager.default.temporaryDirectory.appendingPathComponent("roll-offer-\(UUID().uuidString)")
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let db = try AppDatabase.inMemory(), embedder = StubEmbedder()
      vectors = try await VectorStore(url: dir.appendingPathComponent("v.egix"), dimensions: embedder.dimensions,
                                      revision: embedder.revision, database: db)
      repo = Repositories(db)
      engine = SwipefileEngine(repositories: repo, vectors: vectors, embedder: embedder)
      near = try await embedder.embed(query: LivingOfferTests.query)
      let old = (0..<200).map { "r\($0)" }
      try await repo.upsertAssets(old.map(Self.asset))
      try await embed(old, matching: false)
      // "Keep this album updated", from here on.
      try await repo.save(AlbumQueue.swipefile(album: album, created: 0))
      try await repo.save(SavedSearchRecord(id: "s", query: LivingOfferTests.query, albumName: album,
                                            swipefileId: AlbumQueue.swipefileId(album: album), createdAt: 0,
                                            lastSeenRowid: try await repo.maxAssetRowid()))
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    static func asset(_ id: String) -> AssetRecord {
      AssetRecord(id: id, mediaType: Preset.imageMediaType, subtypes: 0, created: 1, estBytes: 1)
    }

    func embed(_ ids: [String], matching: Bool = true) async throws {
      let items = ids.map { id in
        let noise = randomUnit(near.count, using: &rng)
        return (id: id, vector: matching ? unitVector(zip(near, noise).map { $0 + 0.45 * $1 }) : noise)
      }
      try await vectors.upsert(items)
      try await repo.markEmbedded(ids: ids)
    }

    /// A new photo Roll can't read, then new matches after it.
    func arrive(stuck: Stuck, matches: [String]) async throws {
      var record = Self.asset("stuck")
      record.cloudOnly = stuck == .iCloudOnly
      try await repo.upsertAssets([record])
      if stuck == .failedLoads { for _ in 0..<3 { try await repo.recordFailedAttempts(ids: ["stuck"]) } }
      try await repo.upsertAssets(matches.map(Self.asset))
      try await embed(matches)
    }

    /// What `LivingAlbumsModel.refresh` does after an indexing pass; the photos then on offer.
    func pass() async throws -> Set<String> {
      let saved = try #require(try await repo.savedSearch(id: "s"))
      inbox.receive(try #require(try await engine.newMatches(for: "s")), for: saved)
      return Set(inbox.item("s")?.ids ?? [])
    }

    /// What `LivingAlbumsModel.resolve` does.
    func answer(shown: Set<String>, picked: [String] = []) async throws {
      let watermark = inbox.resolve("s", shown: Array(shown))
      try await AlbumQueue.resolveOffer(savedSearchId: "s", album: album, shown: Array(shown), picked: picked,
                                        watermark: watermark, repositories: repo)
      inbox = LivingAlbumInbox()  // a relaunch: only the Store remembers
    }
  }

  @Test(arguments: Stuck.allCases) func aDismissedOfferNeverReturnsAboveAPhotoRollCantRead(_ stuck: Stuck) async throws {
    let world = try await World()
    try await world.arrive(stuck: stuck, matches: ["n0", "n1", "n2"])
    var offered = try await world.pass()
    #expect(offered == ["n0", "n1", "n2"])
    var returned = 0
    for _ in 0..<3 {
      try await world.answer(shown: offered)
      offered = try await world.pass()
      returned += offered.isEmpty ? 0 : 1
    }
    print("data-win dismissed-offer came back after \(returned) of 3 dismissals")
    #expect(returned == 0)

    // The photo becomes readable (a retry, a download): it was never considered, so it's offered, alone.
    try await world.repo.resetFailures()
    try await world.embed(["stuck"])
    #expect(try await world.pass() == ["stuck"])
  }

  @Test func photosLeftOutStayLeftOutWhenLaterOnesAreAdded() async throws {
    let world = try await World()
    try await world.arrive(stuck: .failedLoads, matches: ["n0", "n1"])
    try await world.answer(shown: try await world.pass())
    try await world.repo.upsertAssets([World.asset("n2"), World.asset("n3")])
    try await world.embed(["n2", "n3"])
    let offered = try await world.pass()
    #expect(offered == ["n2", "n3"])
    // Adds n2, leaves n3 out.
    let id = try await AlbumQueue.replace(album: Self.album, with: ["n2"], repositories: world.repo)
    try await world.repo.markApplied(swipefileId: id, assetIds: ["n2"])
    try await world.answer(shown: offered, picked: ["n2"])
    #expect(try await world.pass().isEmpty)
    #expect(try await world.repo.decisions(for: id).first { $0.assetId == "n2" }?.applied == true)
  }

  @Test func anOfferComputedBeforeTheAnswerDoesntBringItBack() {
    let saved = SavedSearchRecord(id: "s", query: Self.query, albumName: Self.album, createdAt: 0)
    var inbox = LivingAlbumInbox()
    let offer = LivingAlbum.Offer(ids: ["a", "b"], watermark: 9)
    inbox.receive(offer, for: saved)
    #expect(inbox.resolve("s", shown: ["a", "b"]) == 9)
    inbox.receive(offer, for: saved)
    #expect(inbox.items.isEmpty)
  }

  @Test func photosThatArrivedWhileTheGridWasOpenStayOffered() {
    let saved = SavedSearchRecord(id: "s", query: Self.query, albumName: Self.album, createdAt: 0)
    var inbox = LivingAlbumInbox()
    inbox.receive(LivingAlbum.Offer(ids: ["a"], watermark: 9), for: saved)
    inbox.receive(LivingAlbum.Offer(ids: ["a", "b"], watermark: 12), for: saved)
    #expect(inbox.resolve("s", shown: ["a"]) == nil, "b hasn't been seen: the watermark waits for it")
    #expect(inbox.item("s")?.ids == ["b"])
    #expect(inbox.resolve("s", shown: ["b"]) == 12)
  }
}
