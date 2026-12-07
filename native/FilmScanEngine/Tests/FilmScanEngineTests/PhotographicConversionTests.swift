import Foundation
import Testing

@testable import FilmScanEngine

@Suite("Parallel photographic conversion")
struct PhotographicConversionTests {
  @Test("Bounded conversion matches serial tiles for every inversion branch and tone version")
  func conversionRetainsExactPixels() {
    let width = 997
    let height = 137
    // Cross both the worker threshold and the scratch-band boundary, including
    // an uneven final band and sensor-black / channel-extreme inputs.
    let pixels = (0..<(width * height * 3)).map { index in
      index % 23 < 3 ? UInt16(0) : UInt16(truncatingIfNeeded: index * 104_729 + 17)
    }
    let image = UInt16Image(width: width, height: height, channels: 3, pixels: pixels)
    var cases = FilmBase.allCases.filter { $0 != .original }.map {
      $0.applyingInvert(to: ProcessingParameters(photoAdjustments: .init()))
    }
    var calibrated = cases[0]
    calibrated.filmNegativeParams = .colourNegative
    cases.append(calibrated)
    var basic = calibrated
    basic.filmNegativeParams.enabled = false
    cases.append(basic)
    var basicMonochrome = cases[2]
    basicMonochrome.filmNegativeParams.enabled = false
    cases.append(basicMonochrome)

    for version in 2...4 {
      for var parameters in cases {
        parameters.photoAdjustments = .init(
          schemaVersion: version, exposureEV: 0.35, brightness: 0.1, contrast: 0.2,
          highlights: -0.15, shadows: 0.25, temperatureShiftMired: 8, tint: -0.1,
          saturation: 0.2, vibrance: 0.1, whites: 0.15, blacks: -0.1)
        let actual = FilmProcessing.correctedPreview(image: image, parameters: parameters)
        var expected: [UInt16] = []
        expected.reserveCapacity(actual.pixels.count)
        // Every tile stays below the parallel threshold. Keep the complete
        // sensor as the analysis authority, just as the production bands do.
        for firstRow in stride(from: 0, to: height, by: 25) {
          let tileHeight = min(25, height - firstRow)
          let first = firstRow * width * 3
          let end = (firstRow + tileHeight) * width * 3
          let tile = UInt16Image(
            width: width, height: tileHeight, channels: 3, pixels: Array(pixels[first..<end]))
          let corrected = FilmProcessing.correctedPhotographicPreview(
            image: image, parameters: parameters, preparedGeometry: tile)
          expected.append(contentsOf: corrected.pixels)
        }
        #expect(actual.width == width)
        #expect(actual.height == height)
        #expect(
          actual.pixels == expected,
          "Tone \(version), \(parameters.filmType), \(parameters.filmNegativeParams)")
      }
    }
  }

  @Test(
    "Scheduled correction bands cover every row once in place",
    arguments: [(20_011, 9, 3), (3, 50_021, 3), (1_031, 211, 1), (7_752, 23, 3)])
  func scheduledBandsMatchWholeImage(width: Int, height: Int, channels: Int) {
    // Pixel values encode their position, so a misplaced, repeated, or
    // skipped band changes the output.
    let pixels = (0..<(width * height * channels)).map {
      UInt16(truncatingIfNeeded: $0 &* 40_503 &+ $0 >> 16)
    }
    let image = UInt16Image(width: width, height: height, channels: channels, pixels: pixels)
    #expect(width * height > FilmProcessing.correctionBandPixelLimit)
    let rows = BandRowCounter()
    let mapped = FilmProcessing.mapCorrectionBands(image) { band in
      // Record on the worker; Testing expectations are checked on the test task.
      rows.add(
        band.height,
        valid: band.width == width && band.channels == channels
          && band.width * band.height <= FilmProcessing.correctionBandPixelLimit)
      return UInt16Image(
        width: band.width, height: band.height, channels: band.channels,
        pixels: band.pixels.map { $0 ^ 0x5A5A })
    }
    #expect(rows.total == height)
    #expect(rows.invalidBands == 0)
    #expect(mapped.width == width && mapped.height == height && mapped.channels == channels)
    #expect(mapped.pixels == pixels.map { $0 ^ 0x5A5A })
  }
}

private final class BandRowCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var rows = 0
  private var invalid = 0

  func add(_ count: Int, valid: Bool) {
    lock.lock()
    rows += count
    if !valid { invalid += 1 }
    lock.unlock()
  }

  var total: Int {
    lock.lock()
    defer { lock.unlock() }
    return rows
  }

  var invalidBands: Int {
    lock.lock()
    defer { lock.unlock() }
    return invalid
  }
}
