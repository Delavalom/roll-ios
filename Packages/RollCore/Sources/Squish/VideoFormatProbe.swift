import AVFoundation
import Foundation
import Store
#if canImport(Photos) && os(iOS)
import Library
import Photos
#endif

/// What a local video's track format says about squishing it, read before the user selects anything. The same check
/// as at export time (`VideoSquisher.unsupportedFormat`: Dolby Vision codecs `dvh1`/`dvhe`/`dvav`/`dva1` or their
/// configuration atoms, ProRes codecs, the Apple Log transfer function).
public enum VideoFormatVerdict: Sendable, Equatable {
  case squishable, dolbyVision, proRes, appleLog

  init(_ unsupported: VideoSquisher.UnsupportedFormat?) {
    switch unsupported {
    case nil: self = .squishable
    case .dolbyVision: self = .dolbyVision
    case .proRes: self = .proRes
    case .appleLog: self = .appleLog
    }
  }

  /// The verdict for every video track of `asset` (the first refusal wins).
  public static func of(_ asset: AVAsset) async throws -> VideoFormatVerdict {
    for track in try await asset.loadTracks(withMediaType: .video) {
      for desc in try await track.load(.formatDescriptions) {
        let verdict = VideoFormatVerdict(VideoSquisher.unsupportedFormat(desc))
        if verdict != .squishable { return verdict }
      }
    }
    return .squishable
  }
}

/// One probe's answer: the format verdict, the file's size and, for a squishable video, what else the file says.
public struct VideoProbeResult: Sendable, Equatable {
  public var verdict: VideoFormatVerdict
  /// nil when nothing was measured.
  public var facts: VideoProbeFacts?
  /// The original file's size, whatever the verdict; nil when it couldn't be read (the asset keeps its guess).
  public var bytes: Int64?
  public init(verdict: VideoFormatVerdict, facts: VideoProbeFacts? = nil, bytes: Int64? = nil) {
    self.verdict = verdict; self.facts = facts; self.bytes = bytes
  }
}

extension VideoProbeFacts {
  /// Reads the first video track's codec and nominal frame rate. Read-only.
  public static func measure(_ asset: AVAsset) async throws -> VideoProbeFacts {
    var facts = VideoProbeFacts()
    if let video = try await asset.loadTracks(withMediaType: .video).first {
      let (descs, fps) = try await video.load(.formatDescriptions, .nominalFrameRate)
      facts.codec = descs.first.map { fourCC(CMFormatDescriptionGetMediaSubType($0)) }
      facts.fps = fps > 0 ? Double(fps) : nil
    }
    return facts
  }

  /// A readable video's size: its file's, otherwise the tracks' data rates over the duration, which the file's own
  /// index gives (within 1.5% of the file on 8 real videos of 119 MB to 7.6 GB). nil when neither says.
  public static func fileBytes(of asset: AVAsset) async throws -> Int64? {
    if let url = (asset as? AVURLAsset)?.url, url.isFileURL,
       let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 { return Int64(size) }
    let (tracks, duration) = try await asset.load(.tracks, .duration)
    var bitsPerSecond = 0.0
    for track in tracks { bitsPerSecond += Double(try await track.load(.estimatedDataRate)) }
    let bytes = bitsPerSecond * duration.seconds / 8
    return bytes.isFinite && bytes >= 1 ? Int64(bytes) : nil
  }

  static func fourCC(_ code: FourCharCode) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
    return String(decoding: bytes, as: UTF8.self)
  }
}

/// Reads a video's format without downloading it.
public protocol VideoFormatProbing: Sendable {
  /// nil when the original isn't on this iPhone (or can't be read): nothing is known then.
  func verdict(for assetID: String) async -> VideoFormatVerdict?
  /// The verdict plus what the file measured. The default measures nothing.
  func probe(for assetID: String) async -> VideoProbeResult?
}

extension VideoFormatProbing {
  public func probe(for assetID: String) async -> VideoProbeResult? {
    await verdict(for: assetID).map { VideoProbeResult(verdict: $0) }
  }
}

#if canImport(Photos) && os(iOS)
/// `VideoFormatProbing` over PhotoKit: the original video, network access off. Read-only.
public struct PhotoKitVideoFormatProbe: VideoFormatProbing {
  public init() {}

  public func verdict(for assetID: String) async -> VideoFormatVerdict? {
    guard let avAsset = await original(of: assetID) else { return nil }
    return try? await VideoFormatVerdict.of(avAsset)
  }

  /// The verdict and the file's size, then (for a squishable video) its codec and frame rate.
  public func probe(for assetID: String) async -> VideoProbeResult? {
    guard let avAsset = await original(of: assetID),
          let verdict = try? await VideoFormatVerdict.of(avAsset), !Task.isCancelled else { return nil }
    let bytes = try? await VideoProbeFacts.fileBytes(of: avAsset)
    guard verdict == .squishable else { return VideoProbeResult(verdict: verdict, bytes: bytes) }
    return VideoProbeResult(verdict: verdict, facts: try? await VideoProbeFacts.measure(avAsset), bytes: bytes)
  }

  /// The local original as an `AVAsset`, or nil (not on this iPhone, not a video, or cancelled).
  private func original(of assetID: String) async -> AVAsset? {
    let options = PHFetchOptions()
    options.includeHiddenAssets = true
    guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: options).firstObject,
          asset.mediaType == .video else { return nil }
    let request = PHVideoRequestOptions()
    request.isNetworkAccessAllowed = false
    request.version = .original
    request.deliveryMode = .highQualityFormat
    // Cancellable (`OneShot`): a caller that gives up (`SquishFormatScreen`'s timeout) cancels the request too.
    let manager = PHImageManager.default()
    let shot = OneShot<AssetBox>(cancelledValue: AssetBox(asset: nil))
    let box = await shot.run { shot in
      let requestID = manager.requestAVAsset(forVideo: asset, options: request) { avAsset, _, _ in
        shot.resolve(AssetBox(asset: avAsset))
      }
      shot.setCancelAction { manager.cancelImageRequest(requestID) }
    }
    guard let avAsset = box.asset, !Task.isCancelled else { return nil }
    return avAsset
  }

  private struct AssetBox: @unchecked Sendable { var asset: AVAsset? }
}
#endif
