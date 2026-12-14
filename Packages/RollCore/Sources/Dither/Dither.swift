import Foundation

/// The done screen's ordered dither, as pure math: square cells lit by comparing a travelling wave with the Bayer
/// matrix. A port of our own mockup renderer (research 2026-12-13, `dither/dither.js`), sweep mode from the bottom.
/// Drawing lives in the app's `DitherWave`.
public enum Dither {
  /// 8×8 Bayer thresholds in (0, 1), indexed `[row][column]`.
  public static let bayer: [[Double]] = {
    var matrix = [[0, 2], [3, 1]]
    while matrix.count < 8 {
      let n = matrix.count
      matrix = (0..<n * 2).map { y in
        (0..<n * 2).map { x in 4 * matrix[y % n][x % n] + [[0, 2], [3, 1]][y / n][x / n] }
      }
    }
    return matrix.map { row in row.map { (Double($0) + 0.5) / 64 } }
  }()

  public static func threshold(column: Int, row: Int) -> Double { bayer[row % 8][column % 8] }

  /// How strongly a band sweeping up from the bottom covers a cell. `height` is the cell's distance from the bottom
  /// edge as a fraction of the area; `progress` 0...1 carries the band from below the area to past its top.
  public static func sweepMask(height: Double, progress: Double) -> Double {
    let front = progress * 1.5 - 0.25
    let band = 0.22
    return smooth(front - band * 2, front - band, height) * (1 - smooth(front, front + band * 0.6, height))
  }

  /// Which of `shades` colours (faint to bright) a cell takes, or nil when it stays dark. `value` is 0...1.
  public static func shade(value: Double, column: Int, row: Int, shades: Int) -> Int? {
    guard value >= threshold(column: column, row: row) * 0.9 + 0.08 else { return nil }
    return min(shades - 1, Int(pow(value, 0.8) * Double(shades)))
  }

  static func smooth(_ from: Double, _ to: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - from) / (to - from)))
    return t * t * (3 - 2 * t)
  }
}

/// Four travelling sine waves, laid out by `seed`.
public struct WaveField: Sendable {
  private struct Wave: Sendable {
    let kx, ky, speed, phase: Double
  }

  private let waves: [Wave]

  public init(seed: Int) {
    var state = (seed * 9301 + 49297) % 233_280
    func random() -> Double {
      state = (state * 9301 + 49297) % 233_280
      return Double(state) / 233_280
    }
    waves = (0..<4).map { _ in
      let angle = random() * .pi * 2
      return Wave(kx: cos(angle) * (0.018 + random() * 0.03), ky: sin(angle) * (0.018 + random() * 0.03),
                  speed: 0.8 + random() * 1.6, phase: random() * 6.28)
    }
  }

  /// 0...1 at a point (in points) and a time (in seconds).
  public func value(x: Double, y: Double, t: Double) -> Double {
    var sum = 0.0
    for wave in waves { sum += sin(x * wave.kx + y * wave.ky + t * wave.speed + wave.phase) }
    return sum / Double(waves.count) * 0.5 + 0.5
  }
}

/// The one run on the done screen: the band rises, slows to a stop, and dissolves cell by cell.
public enum DitherRun {
  public static let duration: TimeInterval = 1.6
  /// Where the band stops, as sweep progress: still wholly inside the area.
  public static let rest = 0.6
  public static let peakDensity = 0.75

  /// Sweep progress after `elapsed` seconds (cubic ease-out).
  public static func progress(at elapsed: TimeInterval) -> Double {
    let left = 1 - min(1, max(0, elapsed / duration))
    return rest * (1 - left * left * left)
  }

  /// How many cells may light: full while the band travels, down to none by the end.
  public static func density(at elapsed: TimeInterval) -> Double {
    peakDensity * (1 - Dither.smooth(0.55, 1, elapsed / duration))
  }
}
