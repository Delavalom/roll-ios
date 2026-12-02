#if DEBUG
import SwiftUI

// The deck rig's scripted preview: the same 3 s script as the research `final.html` (drag right past the line and
// keep, then a short unsure drag left that springs back), drawn on a 600×640 stage with stand-in cards. DEBUG only.

extension DeckRig {
  struct Card: Equatable {
    var id: String
    var isTop: Bool
    var dx = 0.0, dy = 0.0, y = 0.0, scale = 1.0, degrees = 0.0
  }

  struct ScriptDeck {
    var start: Double, cards: [String], from: Double, ms: Double, to: (Double, Double), hold: Double, exits: Bool
  }

  static let finger = (0.25, 0.1, 0.25, 1.0)
  static let exitCurve = (0.42, 0.0, 1.0, 1.0)  // Roll.Motion.exit = easeIn 0.22 s
  static let exitMs = 220.0, exitTo = 560.0
  static let springResponse = 0.5, springDamping = 0.72  // Roll.Motion.spring
  static let script = [
    ScriptDeck(start: 0, cards: ["A", "B", "C"], from: 200, ms: 600, to: (170, 14), hold: 80, exits: true),
    ScriptDeck(start: 1100, cards: ["B", "C", "D"], from: 1400, ms: 500, to: (-90, -6), hold: 80, exits: false),
  ]
  static let duration = 3000.0

  static func bezier(_ c: (Double, Double, Double, Double), _ x: Double) -> Double {
    if x <= 0 { return 0 }
    if x >= 1 { return 1 }
    var lo = 0.0, hi = 1.0
    for _ in 0..<40 {
      let m = (lo + hi) / 2, bx = 3 * (1 - m) * (1 - m) * m * c.0 + 3 * (1 - m) * m * m * c.2 + m * m * m
      if bx < x { lo = m } else { hi = m }
    }
    let m = (lo + hi) / 2
    return 3 * (1 - m) * (1 - m) * m * c.1 + 3 * (1 - m) * m * m * c.3 + m * m * m
  }

  /// SwiftUI's spring(response:dampingFraction:) from rest at 1 with v0 = 0, going to 0.
  static func spring(_ ms: Double) -> Double {
    let w = 2 * Double.pi / springResponse, z = springDamping, wd = w * (1 - z * z).squareRoot(), s = ms / 1000
    if s <= 0 { return 1 }
    return exp(-z * w * s) * (cos(wd * s) + (z * w / wd) * sin(wd * s))
  }

  /// The scripted drag of one deck at t (ms); nil once the top card has left.
  static func drag(_ d: ScriptDeck, _ t: Double) -> (Double, Double)? {
    if t < d.from { return (0, 0) }
    let u = t - d.from
    if u < d.ms { let k = bezier(finger, u / d.ms); return (d.to.0 * k, d.to.1 * k) }
    if u < d.ms + d.hold { return d.to }
    let r = u - d.ms - d.hold
    if d.exits {
      if r >= exitMs { return nil }
      let k = bezier(exitCurve, r / exitMs)
      return (d.to.0 + ((d.to.0 < 0 ? -1 : 1) * exitTo - d.to.0) * k, d.to.1)
    }
    let k = spring(r)
    return (d.to.0 * k, d.to.1 * k)
  }

  /// What back card i sees at t: the follow-spring lag while the finger drives, then drag + decaying residual once an
  /// explicit animation (exit / release spring) takes over. Fixed 1 ms semi-implicit Euler, as in final.html.
  static func seenDrag(_ d: ScriptDeck, _ i: Int, _ t: Double) -> (Double, Double) {
    let w = 2 / lag[i - 1], tr = d.from + d.ms + d.hold
    let gone = ((d.to.0 < 0 ? -1 : 1) * exitTo, d.to.1)
    func u(_ tt: Double) -> (Double, Double) { drag(d, tt) ?? gone }
    var f = [0.0, 0.0], v = [0.0, 0.0], tt = d.start
    func step(_ dt: Double, _ target: (Double, Double)) {
      let g = [target.0, target.1]
      for k in 0..<2 { v[k] += (w * w * (g[k] - f[k]) - 2 * w * v[k]) * dt; f[k] += v[k] * dt }
    }
    let fingerEnd = min(t, tr)
    while tt + 1 <= fingerEnd { tt += 1; step(0.001, u(tt)) }
    if fingerEnd > tt { step((fingerEnd - tt) / 1000, u(fingerEnd)); tt = fingerEnd }
    if t <= tr { return (f[0], f[1]) }
    let base = u(tr); f = [f[0] - base.0, f[1] - base.1]
    while tt + 1 <= t { tt += 1; step(0.001, (0, 0)) }
    if t > tt { step((t - tt) / 1000, (0, 0)) }
    let now = u(t)
    return (now.0 + f[0], now.1 + f[1])
  }

  /// Pure: [top, 2nd, 3rd] at t (ms).
  static func pose(_ t: Double) -> [Card] {
    var di = 0
    while di + 1 < script.count, t >= script[di + 1].start { di += 1 }
    let d = script[di]
    let gone = ((d.to.0 < 0 ? -1 : 1) * exitTo, d.to.1)
    let top = drag(d, t) ?? gone
    var out = [Card(id: d.cards[0], isTop: true, dx: top.0, dy: top.1, degrees: top.0 / tiltDivisor)]
    for i in 1..<3 {
      let seen = seenDrag(d, i, t)
      let b = back(index: i, drag: CGSize(width: seen.0, height: seen.1))
      out.append(Card(id: d.cards[i], isTop: false, y: b.y, scale: b.scale, degrees: b.degrees))
    }
    return out
  }
}

/// The scripted deck at time t (ms), back cards drawn through `DeckBackEffect` (the app path).
struct DeckRigPreview: View {
  let t: Double

  private static let colors: [String: Color] = [
    "A": Color(red: 0x8F / 255, green: 0xA3 / 255, blue: 0xB8 / 255),
    "B": Color(red: 0xC9 / 255, green: 0xA2 / 255, blue: 0x7A / 255),
    "C": Color(red: 0x9D / 255, green: 0xB5 / 255, blue: 0x9A / 255),
    "D": Color(red: 0xB8 / 255, green: 0x9B / 255, blue: 0xB0 / 255),
  ]

  var body: some View {
    let pose = DeckRig.pose(t)
    let d = DeckRig.script[t >= DeckRig.script[1].start ? 1 : 0]
    ZStack {
      Color.white
      ForEach([2, 1, 0], id: \.self) { i in
        let c = pose[i]
        if c.isTop {
          card(c.id)
            .offset(x: c.dx, y: c.dy)
            .rotationEffect(.degrees(c.degrees), anchor: .bottom)
            .position(x: 300, y: 310)
        } else {
          let seen = DeckRig.seenDrag(d, i, t)
          card(c.id)
            .modifier(DeckBackEffect(drag: CGSize(width: seen.0, height: seen.1), index: i))
            .position(x: 300, y: 310)
        }
      }
    }
    .frame(width: 600, height: 640)
    .clipped()
  }

  private func card(_ id: String) -> some View {
    ZStack {
      RoundedRectangle(cornerRadius: Roll.Radius.deck, style: .continuous).fill(.rollCard)
      RoundedRectangle(cornerRadius: Roll.Radius.deck, style: .continuous)
        .strokeBorder(.rollHairline, lineWidth: Roll.hairlineWidth)
      RoundedRectangle(cornerRadius: Roll.Radius.photo, style: .continuous)
        .fill(Self.colors[id] ?? .gray)
        .frame(width: 338, height: 450)
        .position(x: 175, y: 6 + 225)
    }
    .frame(width: 350, height: 500)
  }
}

#Preview("Deck rig, scrubbable") {
  @Previewable @State var t = 860.0
  VStack {
    DeckRigPreview(t: t).scaleEffect(0.6).frame(width: 360, height: 384)
    Slider(value: $t, in: 0...DeckRig.duration)
  }
  .padding()
}

#Preview("Roll mark, busy") {
  HStack(spacing: Roll.Space.l) {
    RollMark(size: 96, busy: true)
    RollMark(size: 48, busy: true)
    RollMark(size: Roll.Size.avatar, busy: true)
  }
  .padding()
}
#endif
