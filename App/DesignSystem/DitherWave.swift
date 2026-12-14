import Dither
import SwiftUI

/// Ember's one signature moment, for a cleared pile: square pixels rise from the bottom where the pile was, stop, and
/// dissolve. One run, then nothing is left on screen. Nothing at all under Reduce Motion. It fills the frame it is
/// given and sits behind content; the math is `Dither` in RollCore.
struct DitherWave: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var start = Date.now
  @State private var finished = false

  /// Cell pitch, and the gap between the square pixels.
  private static let cell: CGFloat = 4
  private static let gap: CGFloat = 1
  private static let field = WaveField(seed: 4)

  var body: some View {
    if !reduceMotion, !finished {
      TimelineView(.animation) { timeline in
        let elapsed = timeline.date.timeIntervalSince(start)
        Canvas { context, size in Self.draw(in: context, size: size, elapsed: elapsed) }
      }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .task {
        try? await Task.sleep(for: .seconds(DitherRun.duration))
        finished = true
      }
    }
  }

  private static func draw(in context: GraphicsContext, size: CGSize, elapsed: TimeInterval) {
    guard size.height > 0 else { return }
    let ramp = Roll.Palette.emberRamp
    let progress = DitherRun.progress(at: elapsed)
    let density = DitherRun.density(at: elapsed)
    // One path per colour, so a frame is four fills however many cells are lit.
    var paths = Array(repeating: Path(), count: ramp.count)
    for row in 0..<Int((size.height / cell).rounded(.up)) {
      let y = CGFloat(row) * cell
      let mask = Dither.sweepMask(height: (size.height - y) / size.height, progress: progress)
      if mask <= 0 { continue }
      for column in 0..<Int((size.width / cell).rounded(.up)) {
        let x = CGFloat(column) * cell
        let value = field.value(x: x, y: y, t: elapsed) * mask * density
        if let shade = Dither.shade(value: value, column: column, row: row, shades: ramp.count) {
          paths[shade].addRect(CGRect(x: x, y: y, width: cell - gap, height: cell - gap))
        }
      }
    }
    for (path, color) in zip(paths, ramp) { context.fill(path, with: .color(color)) }
  }
}

#if DEBUG
  #Preview("Dither wave") {
    VStack {
      Spacer()
      DitherWave().frame(height: 300)
    }
    .ignoresSafeArea(edges: .bottom)
    .rollPage()
  }
#endif
