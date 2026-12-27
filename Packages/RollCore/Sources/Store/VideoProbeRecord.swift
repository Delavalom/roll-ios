import Foundation
import GRDB

/// What Squish's probe found out about a local video whose format passed (v9): with the file's size, it lets the planner
/// leave out an HEVC file already about as compact as a squish would make it. nil means the probe couldn't read it. The
/// size isn't here: it's the asset's own (`Repositories+FileSize`), so no plan can use another one than the screens.
public struct VideoProbeFacts: Sendable, Equatable {
  /// The first video track's codec as its four-character code ("hvc1", "avc1", ...).
  public var codec: String?
  /// The video track's nominal frame rate.
  public var fps: Double?

  public init(codec: String? = nil, fps: Double? = nil) {
    self.codec = codec; self.fps = fps
  }

  /// HEVC ('hvc1', 'hev1'). Dolby Vision's 'dvh1'/'dvhe' never get here: the probe refuses them.
  public var isHEVC: Bool { codec == "hvc1" || codec == "hev1" }
}

extension Repositories {
  /// Remembers that `assetId`'s video format passed Squish's probe (not Dolby Vision, ProRes or Apple Log), with the
  /// asset's current `modified` date and what the probe measured; `bytes`, the file's size, goes to the asset. Refused formats
  /// are remembered as squish refusals instead. Unknown ids are ignored; one row per asset.
  public func recordVideoProbePassed(assetId: String, facts: VideoProbeFacts = VideoProbeFacts(),
                                     bytes: Int64? = nil,
                                     at date: Date = Date()) async throws {
    try await database.writer.write { db in
      try db.execute(sql: """
        INSERT OR REPLACE INTO videoProbe (assetId, verdict, modified, probedAt, codec, fps)
        SELECT id, 'squishable', modified, ?, ?, ? FROM asset WHERE id = ?
        """, arguments: [date.timeIntervalSince1970, facts.codec, facts.fps, assetId])
      if let bytes { try Self.setFileBytes(db, id: assetId, bytes: bytes) }
    }
  }

  /// Live videos whose probe passed and that haven't changed since (`modified` unchanged).
  public func passedVideoProbes() async throws -> Set<String> {
    Set(try await videoProbeFacts().keys)
  }

  /// What the probe measured, for the live videos whose probe passed and that haven't changed since.
  public func videoProbeFacts() async throws -> [String: VideoProbeFacts] {
    try await database.writer.read { db in
      let rows = try Row.fetchAll(db, sql: """
        SELECT p.assetId, p.codec, p.fps FROM videoProbe p JOIN asset a ON a.id = p.assetId
        WHERE a.deleted = 0 AND a.modified IS p.modified AND p.verdict = 'squishable'
        """)
      return Dictionary(rows.map { row in
        (row["assetId"] as String, VideoProbeFacts(codec: row["codec"], fps: row["fps"]))
      }, uniquingKeysWith: { first, _ in first })
    }
  }
}
