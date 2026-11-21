import CoreGraphics
import FilmScanEngine
import Foundation
import Testing

@testable import FilmScanConverterMac

@Suite("UI preparation work reuse measurements", .serialized)
@MainActor
struct UIWorkReusePerformanceTests {
  @Test(
    "Measure retained strip reveal and mask preparation against repeated source work",
    .enabled(
      if: ProcessInfo.processInfo.environment["RUN_UI_WORK_REUSE_BENCHMARK"] == "1",
      "set RUN_UI_WORK_REUSE_BENCHMARK=1 with a release build"))
  func benchmark() async throws {
    let strip = try await measureStripReuse()
    let source = UInt16Image(
      width: 7_752, height: 5_184, channels: 3,
      pixels: [UInt16](repeating: 30_000, count: 7_752 * 5_184 * 3))
    let existing = AppModel.makeEmptyDustMask(for: source)
    let firstDab = measureDabs(source: source, existing: nil, name: "first-mask-and-dab")
    let laterDab = measureDabs(source: source, existing: existing, name: "existing-mask-and-dab")
    let report = UIWorkReuseReport(
      createdAt: ISO8601DateFormatter().string(from: Date()),
      operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
      processorCount: ProcessInfo.processInfo.activeProcessorCount,
      sourceRevision: ProcessInfo.processInfo.environment["UI_WORK_REUSE_SOURCE_REVISION"],
      sourceFingerprint: ProcessInfo.processInfo.environment["UI_WORK_REUSE_SOURCE_FINGERPRINT"],
      binarySHA256: ProcessInfo.processInfo.environment["UI_WORK_REUSE_BINARY_SHA256"],
      stages: [strip.stage, firstDab, laterDab],
      retainedStripBytes: strip.bytes, retainedStripRenderCalls: strip.calls,
      avoidedRGBResampleBytesPerDab: existing.width * existing.height * 3
        * MemoryLayout<UInt16>.stride,
      note:
        "Fixed already-decoded synthetic sources. Strip baseline is ten fresh complete production CPU calculations; candidate is ten exact-key hide/reveal cycles after one completed strip, including both store updates. Dabs compare the prior resample/mask/painting code with current mask-only preparation and painting, ten alternating-order pairs per stage. All samples are retained and all paired pixels are exact. Decode, mask-overlay packing/display, native pointer input, compositor presentation and process memory are outside these stage measurements."
    )
    if let path = ProcessInfo.processInfo.environment["UI_WORK_REUSE_BENCHMARK_OUTPUT"] {
      let url = URL(fileURLWithPath: path)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(report).write(to: url)
      print("UI work reuse benchmark: \(url.path)")
    }
    for stage in report.stages {
      print("UI_REUSE \(stage.name) baseline: \(stage.baselineMilliseconds) ms")
      print("UI_REUSE \(stage.name) candidate: \(stage.candidateMilliseconds) ms")
    }
  }

  private func measureStripReuse() async throws -> (stage: UIWorkReuseStage, bytes: Int, calls: Int)
  {
    let source = stripSource()
    var parameters = FilmBase.colorC41.applyingInvert(to: ProcessingParameters())
    parameters.manualCrop = .init(x: 0.04, y: 0.03, width: 0.92, height: 0.94)
    parameters.straightenAngle = 1.2
    let request = PresetPreviewRequest(
      key: .init(
        sourceURL: URL(fileURLWithPath: "/ui-reuse-source.tiff"),
        sourceGeneration: 1, parameters: parameters),
      source: source, parameters: parameters, flatField: nil)
    let probe = UIReuseRenderProbe()
    let store = PresetPreviewStore { request in
      probe.increment()
      return PresetPreviewRenderer.render(request)
    }
    store.update(request)
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while store.isRendering {
      try #require(ContinuousClock.now < deadline, "Strip publication timed out")
      try await Task.sleep(for: .milliseconds(1))
    }
    let retained = store.thumbnails
    try #require(retained.count == LookRecipe.factory.count)
    let expectedPixels = try retained.map { try #require($0.image.dataProvider?.data as Data?) }
    var baseline: [Double] = []
    var candidate: [Double] = []
    for _ in 0..<10 {
      let outcome = await Task.detached(priority: .utility) {
        PresetPreviewRenderer.render(request)
      }.value
      guard case .completed(let batch) = outcome else {
        Issue.record("Repeated strip failed or exceeded its budget")
        break
      }
      baseline.append(batch.elapsedMilliseconds)
      let actualPixels = try batch.thumbnails.map {
        try #require($0.image.dataProvider?.data as Data?)
      }
      #expect(actualPixels == expectedPixels)
      let start = ContinuousClock.now
      store.update(nil)
      store.update(request)
      candidate.append(milliseconds(since: start))
      #expect(!store.isRendering)
      #expect(store.thumbnails.map(\.id) == retained.map(\.id))
      for (actual, expected) in zip(store.thumbnails, retained) {
        #expect(actual.image === expected.image)
      }
    }
    #expect(baseline.count == 10 && candidate.count == 10)
    #expect(probe.count == 1)
    return (
      UIWorkReuseStage(
        name: "complete-strip-calculation-versus-retained-reveal", sourceWidth: source.width,
        sourceHeight: source.height, baselineMilliseconds: baseline,
        candidateMilliseconds: candidate),
      retained.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }, probe.count
    )
  }

  private func measureDabs(
    source: UInt16Image, existing: UInt16Image?, name: String
  ) -> UIWorkReuseStage {
    var baseline: [Double] = []
    var candidate: [Double] = []
    for index in 0..<10 {
      let old: (UInt16Image, Double)
      let new: (UInt16Image, Double)
      // Alternate order so every candidate does not inherit the same thermal
      // and allocation position. Comparison happens after both timing scopes.
      if index.isMultiple(of: 2) {
        old = timed { legacyDab(source: source, existing: existing) }
        new = timed { currentDab(source: source, existing: existing) }
      } else {
        new = timed { currentDab(source: source, existing: existing) }
        old = timed { legacyDab(source: source, existing: existing) }
      }
      #expect(old.0 == new.0)
      baseline.append(old.1)
      candidate.append(new.1)
    }
    return UIWorkReuseStage(
      name: name, sourceWidth: source.width, sourceHeight: source.height,
      baselineMilliseconds: baseline, candidateMilliseconds: candidate)
  }

  private func legacyDab(source: UInt16Image, existing: UInt16Image?) -> UInt16Image {
    let bound = source.resizedToFit(maxDimension: AppModel.dustMaskMaxDimension)
    let mask =
      existing
      ?? UInt16Image(
        width: bound.width, height: bound.height, channels: 1,
        pixels: [UInt16](repeating: 0, count: bound.width * bound.height))
    return DustMaskEditing.painting(mask, points: [SIMD2(0.4, 0.5)], radius: 0.02, erasing: false)
  }

  private func currentDab(source: UInt16Image, existing: UInt16Image?) -> UInt16Image {
    let mask = existing ?? AppModel.makeEmptyDustMask(for: source)
    return DustMaskEditing.painting(mask, points: [SIMD2(0.4, 0.5)], radius: 0.02, erasing: false)
  }

  private func timed(_ work: () -> UInt16Image) -> (UInt16Image, Double) {
    let start = ContinuousClock.now
    let result = work()
    return (result, milliseconds(since: start))
  }

  private func milliseconds(since start: ContinuousClock.Instant) -> Double {
    let elapsed = start.duration(to: .now).components
    return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
  }

  private func stripSource() -> UInt16Image {
    let width = 1_200
    let height = 800
    let pixels = (0..<(width * height * 3)).map {
      UInt16(3_000 + ($0 * 137) % 55_000)
    }
    return UInt16Image(width: width, height: height, channels: 3, pixels: pixels)
  }
}

private struct UIWorkReuseStage: Codable {
  let name: String
  let sourceWidth: Int
  let sourceHeight: Int
  let baselineMilliseconds: [Double]
  let candidateMilliseconds: [Double]
}

private struct UIWorkReuseReport: Codable {
  let createdAt: String
  let operatingSystem: String
  let processorCount: Int
  let sourceRevision: String?
  let sourceFingerprint: String?
  let binarySHA256: String?
  let stages: [UIWorkReuseStage]
  let retainedStripBytes: Int
  let retainedStripRenderCalls: Int
  let avoidedRGBResampleBytesPerDab: Int
  let note: String
}

private final class UIReuseRenderProbe: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0
  var count: Int { lock.withLock { value } }
  func increment() { lock.withLock { value += 1 } }
}
