import CoreGraphics
import SwiftUI

/// The swipe deck's rig: one driver, the top card's drag, and a rule for each card behind it. While the top card is
/// dragged, the two cards behind rise and grow toward the slot above (|drag| / 280), lean a little the other way and
/// trail the finger by about 40 / 80 ms. A swipe's exit carries them all the way into the slot above, so the next card
/// is already in place when the old one is gone.
///
/// Designed and measured in research `2026-12-02-character-animator-tests/roll` (SPEC.md, LOG.md; approved
/// 2026-12-02). Keep these numbers identical to that `final.html`'s `RIG`; the scripted preview is in
/// `DeckRigPreview.swift`.
enum DeckRig {
  /// The top card leans `dx / tiltDivisor` degrees about the bottom centre of its resting frame.
  static let tiltDivisor: Double = 22
  /// A back card's offset and shrink per slot below the top. 20 pt lets each back card peek 8.75 pt below the one in
  /// front (at 10 pt they hid completely behind the top card).
  static let slotY: Double = 20
  static let slotScale: Double = 0.045
  /// |drag| at which each back card has moved up one full slot. The 120 pt commit line gives 0.43; every exit
  /// (560 / 900 pt) passes it, so the back cards arrive before the deck re-indexes.
  static let promotionDistance: Double = 280
  /// The 2nd and 3rd card trail the finger by this much (s): a critically damped follow, ω = 2/τ, i.e.
  /// `.interactiveSpring(response: π·τ, dampingFraction: 1)`. Explicit animations (exit, release) add on top of it.
  static let lag: [Double] = [0.040, 0.080]
  /// Counter-rotation as a share of the top card's lean, faded by (1 − p) so a card is level when it reaches the top.
  static let counter: [Double] = [0.30, 0.18]

  /// The pose of one back card (index 1 = 2nd card, 2 = 3rd) for the drag it sees.
  struct Back: Equatable {
    var y: Double
    var scale: Double
    var degrees: Double
  }

  /// slot = i − p, y = slotY · slot, scale = 1 − slotScale · slot, rot = −k · (dx / 22) · (1 − p).
  static func back(index i: Int, drag: CGSize) -> Back {
    let dx = Double(drag.width), dy = Double(drag.height)
    let p = min(1, (dx * dx + dy * dy).squareRoot() / promotionDistance)
    let slot = Double(i) - p
    return Back(y: slotY * slot, scale: 1 - slotScale * slot,
                degrees: -counter[i - 1] * (dx / tiltDivisor) * (1 - p))
  }

  /// The top card's lean for a drag, in degrees.
  static func topDegrees(_ drag: CGSize) -> Double { Double(drag.width) / tiltDivisor }

  /// The follow spring of back card `index` while a finger drives the drag.
  static func follow(index: Int) -> Animation {
    .interactiveSpring(response: .pi * lag[index - 1], dampingFraction: 1)
  }
}

/// A back card's pose as a GeometryEffect whose animatable value is the *drag*, not the pose. SwiftUI interpolates the
/// driver (spring, exit curve) and the rule runs on every frame, instead of interpolating scale, offset and rotation
/// separately between two end poses.
struct DeckBackEffect: GeometryEffect {
  var drag: CGSize
  let index: Int

  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { AnimatablePair(drag.width, drag.height) }
    set { drag = CGSize(width: newValue.first, height: newValue.second) }
  }

  func effectValue(size: CGSize) -> ProjectionTransform {
    let b = DeckRig.back(index: index, drag: drag)
    // Scale and rotate about the centre, then move down: the same order as .scaleEffect.rotationEffect.offset(y:).
    let t = CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
      .concatenating(CGAffineTransform(scaleX: b.scale, y: b.scale))
      .concatenating(CGAffineTransform(rotationAngle: b.degrees * .pi / 180))
      .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2 + b.y))
    return ProjectionTransform(t)
  }
}
