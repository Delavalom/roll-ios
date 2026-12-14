import Testing

import Dither

/// Reference numbers come from the design mockup's renderer (research 2026-12-13, `dither/dither.js`), so the Swift
/// port draws the same picture.
struct DitherTests {
  @Test func bayerThresholdsAreTheClassic8x8Order() {
    let ranks = Dither.bayer.map { row in row.map { Int($0 * 64 - 0.5) } }
    #expect(ranks[0] == [0, 32, 8, 40, 2, 34, 10, 42])
    #expect(ranks[1] == [48, 16, 56, 24, 50, 18, 58, 26])
    #expect(ranks[4] == [3, 35, 11, 43, 1, 33, 9, 41])
    #expect(ranks.flatMap { $0 }.sorted() == Array(0..<64))
    #expect(Dither.bayer[0][0] == 0.5 / 64)
  }

  @Test func thresholdsTileEveryEightCells() {
    #expect(Dither.threshold(column: 9, row: 12) == Dither.bayer[4][1])
  }

  @Test(arguments: [
    (0.0, 0.0, 0.0, 0.5781522585586989),
    (120.0, 40.0, 0.5, 0.7220124649903212),
    (388.0, 276.0, 1.6, 0.3033985455375548),
  ])
  func waveFieldMatchesTheMockup(x: Double, y: Double, t: Double, expected: Double) {
    #expect(abs(WaveField(seed: 4).value(x: x, y: y, t: t) - expected) < 1e-9)
  }

  @Test(arguments: [(0.2, 1.0), (0.0, 0.3651389932381662), (0.4, 0.6782563931324268), (0.9, 0.0)])
  func sweepMaskIsABandBehindTheFront(height: Double, expected: Double) {
    #expect(abs(Dither.sweepMask(height: height, progress: 0.4) - expected) < 1e-9)
  }

  @Test func theBandStartsBelowTheAreaSoNothingShowsAtFirst() {
    for step in 0...100 {
      #expect(Dither.sweepMask(height: Double(step) / 100, progress: 0) == 0)
    }
  }

  @Test func aDimCellStaysDarkAndABrightOneTakesTheBrightestColour() {
    #expect(Dither.shade(value: 0.05, column: 0, row: 0, shades: 4) == nil)
    #expect(Dither.shade(value: 0.75, column: 0, row: 0, shades: 4) == 3)
    #expect(Dither.shade(value: 0.2, column: 0, row: 0, shades: 4) == 1)
    // The same value lights some cells of the matrix and not others: that's the dither.
    #expect(Dither.shade(value: 0.2, column: 1, row: 0, shades: 4) == nil)
  }

  @Test func oneRunRisesThenStops() {
    #expect(DitherRun.progress(at: 0) == 0)
    let steps = stride(from: 0.0, through: DitherRun.duration, by: DitherRun.duration / 32).map(DitherRun.progress)
    #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 <= $1 })
    #expect(DitherRun.progress(at: DitherRun.duration) == DitherRun.rest)
    #expect(DitherRun.progress(at: 60) == DitherRun.rest)
  }

  @Test func oneRunDissolvesToNothing() {
    #expect(DitherRun.density(at: 0) == DitherRun.peakDensity)
    #expect(DitherRun.density(at: DitherRun.duration) == 0)
    #expect(Dither.shade(value: DitherRun.density(at: DitherRun.duration), column: 0, row: 0, shades: 4) == nil)
  }
}
