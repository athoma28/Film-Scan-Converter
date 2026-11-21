@preconcurrency import Darwin
import Foundation
import Testing

@testable import FilmScanEngine

@Suite("Image geometry work reuse", .serialized)
struct ImageGeometryWorkReuseTests {
  @Test("Rotation and flip preserve the two-pass coordinate contract")
  func rotationMatchesIndependentReference() {
    let turns = [Int.min, -9, -8, -7, -4, -1, 0, 1, 2, 3, 4, 7, Int.max]
    for (width, height) in geometryDimensions {
      for channels in [1, 2, 3, 4] {
        let source = geometryImage(width: width, height: height, channels: channels)
        for quarterTurns in turns {
          for flip in [false, true] {
            let actual = source.rotated(quarterTurns: quarterTurns, flipHorizontally: flip)
            let expected = referenceRotation(source, quarterTurns: quarterTurns, flip: flip)
            #expect(actual == expected)
          }
        }
      }
    }
  }

  @Test("Frame and aspect ratio preserve two-pass rounding and white borders")
  func framingMatchesIndependentReference() {
    for (width, height) in geometryDimensions {
      for channels in [1, 2, 3, 4] {
        let source = geometryImage(width: width, height: height, channels: channels)
        for percent in [-10, 0, 1, 2, 10, 25, 100] {
          let frame = max(1, Int(Double(min(width, height) * percent) / 100))
          let ratios: [AspectRatio?] = [
            nil, .init(width: 1, height: 1), .init(width: 3, height: 2),
            .init(width: 2, height: 3), .init(width: 4, height: 3),
            .init(width: 7, height: 2), .init(width: 8, height: 7),
            .init(width: width + frame * 2, height: height + frame * 2),
          ]
          for ratio in ratios {
            let actual = source.addingFrame(percent: percent, aspectRatio: ratio)
            let expected = referenceFrame(source, percent: percent, aspectRatio: ratio)
            #expect(actual == expected)
            let dimensions = ImageGeometry.framedDimensions(
              PixelDimensions(width: width, height: height), framePercent: percent,
              aspectRatio: ratio)
            #expect(actual.width == dimensions.width && actual.height == dimensions.height)
          }
        }
      }
    }
  }

  @Test(
    "Measure production geometry on a deterministic 40 MP source",
    .enabled(
      if: ProcessInfo.processInfo.environment["RUN_IMAGE_GEOMETRY_BENCHMARK"] == "1",
      "set RUN_IMAGE_GEOMETRY_BENCHMARK=1 with a release build"))
  func benchmark() throws {
    let environment = ProcessInfo.processInfo.environment
    let selectedCase = environment["IMAGE_GEOMETRY_CASE"]
    let memoryOnly = environment["IMAGE_GEOMETRY_MODE"] == "memory"
    // A lifetime process peak is comparable only with one case per fresh process.
    try #require(!memoryOnly || selectedCase != nil, "Memory mode requires IMAGE_GEOMETRY_CASE")
    let cases = GeometryBenchmarkCase.allCases.filter {
      selectedCase == nil ? $0.isDefault : $0.rawValue == selectedCase
    }
    try #require(!cases.isEmpty, "Unknown IMAGE_GEOMETRY_CASE")
    var reports: [GeometryStageReport] = []
    for benchmarkCase in cases {
      let source = geometryImage(width: 7_728, height: 5_200, channels: 3)
      let sourceMemory = try geometryMemory()
      // Memory mode never executes the old two-pass implementation. Its exactness
      // guard comes from a separate normal-mode run, identified by the checksum.
      let expected = memoryOnly ? nil : benchmarkCase.reference(source)
      let warmup = try measureGeometrySample(
        source, benchmarkCase: benchmarkCase, expected: expected)
      var samples: [GeometrySample] = []
      for _ in 0..<5 {
        let sample = try measureGeometrySample(
          source, benchmarkCase: benchmarkCase, expected: expected)
        #expect(sample.checksum == warmup.checksum)
        #expect(sample.width == warmup.width && sample.height == warmup.height)
        samples.append(sample)
      }
      let sorted = samples.map(\.milliseconds).sorted()
      reports.append(
        GeometryStageReport(
          name: benchmarkCase.rawValue, sourceWidth: source.width, sourceHeight: source.height,
          channels: source.channels, sourcePhysicalFootprintBytes: sourceMemory.current,
          sourcePeakPhysicalFootprintBytes: sourceMemory.peak,
          warmup: warmup, samples: samples, medianMilliseconds: sorted[2],
          p95Milliseconds: sorted[4]))
    }
    let report = GeometryBenchmarkReport(
      createdAt: ISO8601DateFormatter().string(from: Date()),
      operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
      processorCount: ProcessInfo.processInfo.activeProcessorCount,
      sourceRevision: environment["IMAGE_GEOMETRY_SOURCE_REVISION"],
      sourceFingerprint: environment["IMAGE_GEOMETRY_SOURCE_FINGERPRINT"],
      binarySHA256: environment["IMAGE_GEOMETRY_BINARY_SHA256"],
      mode: memoryOnly ? "memory" : "exact-output",
      stages: reports,
      note:
        "Production UInt16Image geometry only; deterministic already-decoded 7728x5200 RGB16 input. One untimed warmup plus five timed samples; output comparison, checksum and memory sampling are outside timing. Exact-output mode retains an independent old-algorithm result. Memory mode omits that oracle and requires one case per fresh process; compare its checksum with exact-output mode before interpreting memory. Physical and peak footprint include the process, input and live output. No RAW decode, color correction, writer, app publication or screen latency is measured."
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(report)
    if let output = environment["IMAGE_GEOMETRY_BENCHMARK_OUTPUT"] {
      let url = URL(fileURLWithPath: output)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: url)
      print("Image geometry benchmark: \(url.path)")
    } else {
      print("IMAGE_GEOMETRY \(String(decoding: data, as: UTF8.self))")
    }
    for stage in reports {
      print("IMAGE_GEOMETRY \(stage.name): \(stage.samples.map(\.milliseconds)) ms")
    }
  }
}

private let geometryDimensions: [(Int, Int)] = [
  (1, 1), (1, 9), (10, 1), (2, 3), (3, 2), (4, 4), (7, 5), (8, 11), (15, 10),
]

private func geometryImage(width: Int, height: Int, channels: Int) -> UInt16Image {
  var pixels = [UInt16](repeating: 0, count: width * height * channels)
  var state: UInt64 = 0x32BC_F189_1E21_A923
  for index in pixels.indices {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    pixels[index] = UInt16(truncatingIfNeeded: state >> 32)
  }
  return UInt16Image(width: width, height: height, channels: channels, pixels: pixels)
}

// Frozen October 14 two-pass implementations. Do not call production geometry
// helpers here: these are the independent pixel and placement oracles.
private func referenceRotation(_ source: UInt16Image, quarterTurns: Int, flip: Bool) -> UInt16Image
{
  let turns = ((quarterTurns % 4) + 4) % 4
  let rotated: UInt16Image
  switch turns {
  case 0:
    rotated = source
  case 1:
    rotated = referenceRemap(source, width: source.height, height: source.width) { x, y in
      (y, source.height - 1 - x)
    }
  case 2:
    rotated = referenceRemap(source, width: source.width, height: source.height) { x, y in
      (source.width - 1 - x, source.height - 1 - y)
    }
  default:
    rotated = referenceRemap(source, width: source.height, height: source.width) { x, y in
      (source.width - 1 - y, x)
    }
  }
  guard flip else { return rotated }
  return referenceRemap(rotated, width: rotated.width, height: rotated.height) { x, y in
    (rotated.width - 1 - x, y)
  }
}

private func referenceRemap(
  _ source: UInt16Image, width: Int, height: Int,
  coordinate: (Int, Int) -> (Int, Int)
) -> UInt16Image {
  var pixels = [UInt16](repeating: 0, count: width * height * source.channels)
  for y in 0..<height {
    for x in 0..<width {
      let (sourceX, sourceY) = coordinate(x, y)
      for channel in 0..<source.channels {
        pixels[(y * width + x) * source.channels + channel] =
          source.pixels[(sourceY * source.width + sourceX) * source.channels + channel]
      }
    }
  }
  return UInt16Image(width: width, height: height, channels: source.channels, pixels: pixels)
}

private func referenceFrame(
  _ source: UInt16Image, percent: Int, aspectRatio: AspectRatio?
) -> UInt16Image {
  if percent == 0 && aspectRatio == nil { return source }
  let size = max(1, Int(Double(min(source.width, source.height) * percent) / 100.0))
  var framed = referencePad(source, top: size, bottom: size, left: size, right: size)
  guard let aspectRatio else { return framed }
  let target = Double(aspectRatio.width) / Double(aspectRatio.height)
  let current = Double(framed.width) / Double(framed.height)
  if current > target {
    let newHeight = Int(Double(framed.width) / target)
    let total = newHeight - framed.height
    framed = referencePad(framed, top: total / 2, bottom: total - total / 2, left: 0, right: 0)
  } else {
    let newWidth = Int(Double(framed.height) * target)
    let total = newWidth - framed.width
    framed = referencePad(framed, top: 0, bottom: 0, left: total / 2, right: total - total / 2)
  }
  return framed
}

private func referencePad(
  _ source: UInt16Image, top: Int, bottom: Int, left: Int, right: Int
) -> UInt16Image {
  let width = source.width + left + right
  let height = source.height + top + bottom
  var pixels = [UInt16](repeating: .max, count: width * height * source.channels)
  for y in 0..<source.height {
    let sourceStart = y * source.width * source.channels
    let destinationStart = ((y + top) * width + left) * source.channels
    pixels.replaceSubrange(
      destinationStart..<(destinationStart + source.width * source.channels),
      with: source.pixels[sourceStart..<(sourceStart + source.width * source.channels)])
  }
  return UInt16Image(width: width, height: height, channels: source.channels, pixels: pixels)
}

private enum GeometryBenchmarkCase: String, CaseIterable {
  case rotation1Flip = "rotation1-flip"
  case rotation2Flip = "rotation2-flip"
  case rotation3Flip = "rotation3-flip"
  case rotation0Flip = "rotation0-flip"
  case rotation1 = "rotation1"
  case frameSquare = "frame-square-2pct"
  case frameLandscape = "frame-landscape-2pct"
  case frameOnly = "frame-only-2pct"

  var isDefault: Bool { self == .rotation1Flip || self == .frameSquare }

  func production(_ source: UInt16Image) -> UInt16Image {
    switch self {
    case .rotation1Flip: source.rotated(quarterTurns: 1, flipHorizontally: true)
    case .rotation2Flip: source.rotated(quarterTurns: 2, flipHorizontally: true)
    case .rotation3Flip: source.rotated(quarterTurns: 3, flipHorizontally: true)
    case .rotation0Flip: source.rotated(quarterTurns: 0, flipHorizontally: true)
    case .rotation1: source.rotated(quarterTurns: 1)
    case .frameSquare: source.addingFrame(percent: 2, aspectRatio: .init(width: 1, height: 1))
    case .frameLandscape: source.addingFrame(percent: 2, aspectRatio: .init(width: 3, height: 2))
    case .frameOnly: source.addingFrame(percent: 2)
    }
  }

  func reference(_ source: UInt16Image) -> UInt16Image {
    switch self {
    case .rotation1Flip: referenceRotation(source, quarterTurns: 1, flip: true)
    case .rotation2Flip: referenceRotation(source, quarterTurns: 2, flip: true)
    case .rotation3Flip: referenceRotation(source, quarterTurns: 3, flip: true)
    case .rotation0Flip: referenceRotation(source, quarterTurns: 0, flip: true)
    case .rotation1: referenceRotation(source, quarterTurns: 1, flip: false)
    case .frameSquare: referenceFrame(source, percent: 2, aspectRatio: .init(width: 1, height: 1))
    case .frameLandscape:
      referenceFrame(source, percent: 2, aspectRatio: .init(width: 3, height: 2))
    case .frameOnly: referenceFrame(source, percent: 2, aspectRatio: nil)
    }
  }
}

private func measureGeometrySample(
  _ source: UInt16Image, benchmarkCase: GeometryBenchmarkCase, expected: UInt16Image?
) throws -> GeometrySample {
  let start = ContinuousClock.now
  let actual = benchmarkCase.production(source)
  let elapsed = start.duration(to: .now).components
  let milliseconds = Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
  let memory = try geometryMemory()
  if let expected { #expect(actual == expected) }
  // A complete, allocation-free digest keeps outputs observable in memory mode.
  // This is a deterministic regression signature, not a cryptographic digest.
  var checksum: UInt64 = 0xCBF2_9CE4_8422_2325
  for value in actual.pixels {
    checksum = (checksum ^ UInt64(value)) &* 0x100_0000_01B3
  }
  return GeometrySample(
    milliseconds: milliseconds, width: actual.width, height: actual.height,
    checksum: String(checksum, radix: 16), physicalFootprintBytes: memory.current,
    peakPhysicalFootprintBytes: memory.peak)
}

private func geometryMemory() throws -> (current: UInt64, peak: UInt64) {
  var info = task_vm_info_data_t()
  var count = mach_msg_type_number_t(
    MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<Int32>.size)
  let status = withUnsafeMutablePointer(to: &info) { pointer in
    pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
      task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
    }
  }
  try #require(status == KERN_SUCCESS)
  return (UInt64(info.phys_footprint), UInt64(max(0, info.ledger_phys_footprint_peak)))
}

private struct GeometrySample: Codable {
  let milliseconds: Double
  let width: Int
  let height: Int
  let checksum: String
  let physicalFootprintBytes: UInt64
  let peakPhysicalFootprintBytes: UInt64
}

private struct GeometryStageReport: Codable {
  let name: String
  let sourceWidth: Int
  let sourceHeight: Int
  let channels: Int
  let sourcePhysicalFootprintBytes: UInt64
  let sourcePeakPhysicalFootprintBytes: UInt64
  let warmup: GeometrySample
  let samples: [GeometrySample]
  let medianMilliseconds: Double
  let p95Milliseconds: Double
}

private struct GeometryBenchmarkReport: Codable {
  let createdAt: String
  let operatingSystem: String
  let processorCount: Int
  let sourceRevision: String?
  let sourceFingerprint: String?
  let binarySHA256: String?
  let mode: String
  let stages: [GeometryStageReport]
  let note: String
}
