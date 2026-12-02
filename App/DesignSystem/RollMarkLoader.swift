import Foundation

/// Roll mark, busy state: both moving parts are pure functions of one clock, so the loop is seamless by construction.
///
/// - Ring: turns at a constant 200°/s (one turn per 1.8 s), no easing.
/// - Dot: breathes `scale = 1 − dip · (1 − cos(2π t / P)) / 2`, between 0.85 and 1.00, P = 1.8 s.
///   P divides the ring period, so `at(t + loop) == at(t)`, and `at(0)` is the still mark.
///
/// Designed and measured in research `2026-12-02-character-animator-tests/roll-loader-v2` (SPEC.md, LOG.md; approved
/// 2026-12-02). It replaces a dot that shrank 1.0 → 0.7 over 0.9 s and then snapped back. Keep the numbers identical
/// to that `final.html`.
enum RollMarkLoader {
  /// Milliseconds per ring turn (200°/s).
  static let ringPeriod: Double = 1800
  /// Milliseconds per dot breath. Must divide `ringPeriod`.
  static let dotPeriod: Double = 1800
  /// How far the dot shrinks at the bottom of a breath (0.15 → 0.85×).
  static let dotDip: Double = 0.15
  /// The whole loop: the ring period (a multiple of `dotPeriod`).
  static let loop: Double = ringPeriod

  /// The mark's geometry as fractions of its size.
  enum Geometry {
    static let ringDiameter: Double = 0.5
    static let ringLineWidth: Double = 0.075
    static let ringTrim: Double = 0.72
    static let dotDiameter: Double = 0.16
  }

  struct Pose: Equatable {
    /// Ring rotation, degrees, clockwise, in [0, 360).
    var ringDegrees: Double
    /// Dot scale, 0.85…1.00.
    var dotScale: Double
  }

  /// The still mark (Reduce Motion, and the first frame of every loop).
  static let rest = Pose(ringDegrees: 0, dotScale: 1)

  /// Pose at `t` milliseconds since the loader started. Pure: same t, same pose.
  static func at(_ t: Double) -> Pose {
    // Reduce t to one loop first so a long-running loader keeps full Double precision.
    let u = t.truncatingRemainder(dividingBy: loop)
    let ring = (360 * u / ringPeriod).truncatingRemainder(dividingBy: 360)
    let dot = 1 - dotDip * (1 - cos(2 * Double.pi * u / dotPeriod)) / 2
    return Pose(ringDegrees: ring, dotScale: dot)
  }
}
