import CoreGraphics
import FilmScanEngine
import Foundation
import Testing

@testable import FilmScanConverterMac

@Suite("Dust overlay bitmap preparation")
struct DustMaskPreviewTests {
  @Test(
    "Direct packing preserves every byte through framing and orientation",
    arguments: [
      "unframed", "rotate", "flip", "straighten", "manual", "detected", "legacy", "perspective",
      "combined",
    ])
  func exactPreviousBitmap(configuration: String) throws {
    let mask = dustPreviewFixture(width: 67, height: 49)
    let parameters = dustPreviewParameters(configuration)
    let expected = try #require(previousDustPreview(mask: mask, parameters: parameters).image)
    let actual = try #require(DustMaskPreview.makeImage(mask: mask, parameters: parameters))
    try expectMatchingDustBitmap(actual, expected)
  }

  @Test(
    "Small masks retain zero and every nonzero UInt16 value",
    arguments: [
      PixelDimensions(width: 1, height: 1), .init(width: 1, height: 13),
      .init(width: 33, height: 1),
    ])
  func smallMasks(dimensions: PixelDimensions) throws {
    let mask = dustPreviewFixture(width: dimensions.width, height: dimensions.height)
    let parameters = ProcessingParameters()
    let actual = try #require(DustMaskPreview.makeImage(mask: mask, parameters: parameters))
    let expected = try #require(previousDustPreview(mask: mask, parameters: parameters).image)
    try expectMatchingDustBitmap(actual, expected)
  }

  @Test("Uniform empty and marked masks remain exact", arguments: [UInt16(0), 1, UInt16.max])
  func uniformMasks(value: UInt16) throws {
    let mask = UInt16Image(
      width: 17, height: 9, channels: 1, pixels: [UInt16](repeating: value, count: 17 * 9))
    let parameters = ProcessingParameters()
    let actual = try #require(DustMaskPreview.makeImage(mask: mask, parameters: parameters))
    let expected = try #require(previousDustPreview(mask: mask, parameters: parameters).image)
    try expectMatchingDustBitmap(actual, expected)
  }
}

@Suite("Dust overlay stage measurement", .serialized)
struct DustMaskPreviewPerformanceTests {
  @Test(
    "Measure exact direct packing against previous overlay preparation",
    .enabled(
      if: ProcessInfo.processInfo.environment["RUN_DUST_OVERLAY_BENCHMARK"] == "1",
      "set RUN_DUST_OVERLAY_BENCHMARK=1 with a release build"))
  func benchmark() throws {
    let mask = dustPreviewFixture(width: 2_048, height: 1_370)
    let expectedCount = mask.pixels.reduce(into: 0) { if $1 != 0 { $0 += 1 } }
    var stages: [DustOverlayStage] = []
    for configuration in ["unframed", "combined"] {
      let parameters = dustPreviewParameters(configuration)
      var baseline: [Double] = []
      var candidate: [Double] = []
      for index in 0..<10 {
        let old: ((image: CGImage?, detected: Int), Double)
        let new: (CGImage?, Double)
        if index.isMultiple(of: 2) {
          old = timedDustPreview { previousDustPreview(mask: mask, parameters: parameters) }
          new = timedDustPreview { DustMaskPreview.makeImage(mask: mask, parameters: parameters) }
        } else {
          new = timedDustPreview { DustMaskPreview.makeImage(mask: mask, parameters: parameters) }
          old = timedDustPreview { previousDustPreview(mask: mask, parameters: parameters) }
        }
        try expectMatchingDustBitmap(try #require(new.0), try #require(old.0.image))
        #expect(old.0.detected == expectedCount)
        baseline.append(old.1)
        candidate.append(new.1)
      }
      stages.append(
        DustOverlayStage(
          configuration: configuration, baselineMilliseconds: baseline,
          candidateMilliseconds: candidate))
    }
    let report = DustOverlayReport(
      createdAt: ISO8601DateFormatter().string(from: Date()),
      operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
      processorCount: ProcessInfo.processInfo.activeProcessorCount,
      sourceRevision: ProcessInfo.processInfo.environment["DUST_OVERLAY_SOURCE_REVISION"],
      sourceFingerprint: ProcessInfo.processInfo.environment["DUST_OVERLAY_SOURCE_FINGERPRINT"],
      binarySHA256: ProcessInfo.processInfo.environment["DUST_OVERLAY_BINARY_SHA256"],
      maskWidth: mask.width, maskHeight: mask.height, stages: stages,
      avoidedUnframedNormalizationBytes: mask.pixels.count * MemoryLayout<UInt16>.stride,
      note:
        "Fixed already-painted 2048 x 1370 single-channel mask. Ten alternating-order pairs per configuration compare previous normalization, RGBA packing and discarded counting with direct binary RGBA packing. Geometry is identical in both arms. Every output bitmap byte and format is checked after timing. Excludes source decode, mask painting, NSImage wrapping, native input, compositor presentation and physical memory. The unframed stage matches the brush canvas; combined geometry exercises a framed mask reveal."
    )
    if let path = ProcessInfo.processInfo.environment["DUST_OVERLAY_BENCHMARK_OUTPUT"] {
      let url = URL(fileURLWithPath: path)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(report).write(to: url)
      print("Dust overlay benchmark: \(url.path)")
    }
    for stage in report.stages {
      print("DUST_OVERLAY \(stage.configuration) baseline: \(stage.baselineMilliseconds) ms")
      print("DUST_OVERLAY \(stage.configuration) candidate: \(stage.candidateMilliseconds) ms")
    }
  }
}

private func dustPreviewFixture(width: Int, height: Int) -> UInt16Image {
  let values: [UInt16] = [0, 0, 0, 1, 127, 255, 256, 1_024, UInt16.max]
  return UInt16Image(
    width: width, height: height, channels: 1,
    pixels: (0..<(width * height)).map { values[($0 * 137) % values.count] })
}

private func dustPreviewParameters(_ configuration: String) -> ProcessingParameters {
  var parameters = ProcessingParameters()
  switch configuration {
  case "rotate": parameters.rotation = -1
  case "flip": parameters.flip = true
  case "straighten": parameters.straightenAngle = 3.5
  case "manual": parameters.manualCrop = .init(x: 0.05, y: 0.12, width: 0.8, height: 0.76)
  case "detected", "legacy":
    parameters.cropRect = .init(centerX: 0.5, centerY: 0.5, width: 0.8, height: 0.7, angle: 7)
    parameters.borderCrop = 1.5
    if configuration == "legacy" { parameters.cropRectCoordinateSpace = .legacyTransposedAxes }
  case "perspective", "combined":
    parameters.perspectiveCrop = .init(
      topLeft: .init(x: 0.15, y: 0.12), topRight: .init(x: 0.8, y: 0.06),
      bottomRight: .init(x: 0.9, y: 0.9), bottomLeft: .init(x: 0.1, y: 0.84))
    parameters.borderCrop = 2
    if configuration == "combined" {
      parameters.rotation = 1
      parameters.flip = true
      parameters.straightenAngle = -2.5
      parameters.manualCrop = .init(x: 0.05, y: 0.12, width: 0.8, height: 0.76)
    }
  default: break
  }
  return parameters
}

/// Exact previous production preparation, including the count discarded during
/// brushing. Keep its normalization separate from the direct-packing candidate.
private func previousDustPreview(
  mask: UInt16Image, parameters: ProcessingParameters
) -> (image: CGImage?, detected: Int) {
  let cropped =
    parameters.perspectiveCrop.flatMap {
      PerspectiveTransform.crop(mask, perspectiveCrop: $0, borderPercent: parameters.borderCrop)
    } ?? parameters.cropRect.flatMap {
      PerspectiveTransform.crop(
        mask, normalizedRect: $0, coordinateSpace: parameters.cropRectCoordinateSpace,
        borderPercent: parameters.borderCrop)
    } ?? mask
  let oriented = cropped.rotated(
    quarterTurns: parameters.rotation, flipHorizontally: parameters.flip)
  let straightened = PerspectiveTransform.rotate(
    oriented, clockwiseDegrees: -parameters.straightenAngle)
  let final =
    parameters.manualCrop.flatMap { PerspectiveTransform.crop(straightened, canvasRect: $0) }
    ?? straightened
  let normalized = UInt16Image(
    width: final.width, height: final.height, channels: mask.channels,
    pixels: final.pixels.map { $0 == 0 ? 0 : UInt16.max })
  let image = normalized.makePreviewCGImage()
  let detected = mask.pixels.reduce(into: 0) { if $1 != 0 { $0 += 1 } }
  return (image, detected)
}

private func expectMatchingDustBitmap(_ actual: CGImage, _ expected: CGImage) throws {
  #expect(actual.width == expected.width && actual.height == expected.height)
  #expect(actual.bytesPerRow == expected.bytesPerRow)
  #expect(actual.bitsPerComponent == expected.bitsPerComponent)
  #expect(actual.bitsPerPixel == expected.bitsPerPixel)
  #expect(actual.bitmapInfo == expected.bitmapInfo)
  #expect(actual.colorSpace?.name == expected.colorSpace?.name)
  #expect(actual.shouldInterpolate == expected.shouldInterpolate)
  #expect(actual.renderingIntent == expected.renderingIntent)
  let actualBytes = try #require(actual.dataProvider?.data as Data?)
  let expectedBytes = try #require(expected.dataProvider?.data as Data?)
  #expect(actualBytes == expectedBytes)
}

private func timedDustPreview<Value>(_ work: () -> Value) -> (Value, Double) {
  let start = ContinuousClock.now
  let result = work()
  let duration = start.duration(to: .now).components
  return (result, Double(duration.seconds) * 1_000 + Double(duration.attoseconds) / 1e15)
}

private struct DustOverlayStage: Codable {
  let configuration: String
  let baselineMilliseconds: [Double]
  let candidateMilliseconds: [Double]
}

private struct DustOverlayReport: Codable {
  let createdAt: String
  let operatingSystem: String
  let processorCount: Int
  let sourceRevision: String?
  let sourceFingerprint: String?
  let binarySHA256: String?
  let maskWidth: Int
  let maskHeight: Int
  let stages: [DustOverlayStage]
  let avoidedUnframedNormalizationBytes: Int
  let note: String
}
