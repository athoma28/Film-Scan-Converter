import AppKit
import FilmScanEngine
import FilmScanPreviewRenderer
import Testing

@testable import FilmScanConverterMac

@Suite("Quick edits publish before full refinement", .serialized)
@MainActor
struct QuickEditPreviewTests {
  @Test(
    "An immediate gesture release keeps its final interactive preview", arguments: [false, true])
  func immediateReleasePublishesBeforeRefinement(detailed: Bool) async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let model = try await loadedModel(fixture)
    let gate = QuickEditCompletionGate()
    model.previewRenderCompletionHook = { await gate.hold($0) }
    defer {
      gate.releaseAll()
      model.previewRenderCompletionHook = nil
      model.closeAllScans()
    }
    if detailed { setDetailedDemand(model) }
    let baseline = model.parameters
    let corrections = model.previewCorrectionCount
    let trace = PreviewInteractionTrace()
    model.previewInteractionTrace = trace

    quickEdit(model, exposure: 0.4)
    try await waitUntil { gate.arrivals.count == 1 }
    gate.release(0)
    try await waitUntil { gate.arrivals.count == 2 }
    let interactive = try #require(trace.events.last { $0.stage == .modelPublished })
    #expect(detailed ? interactive.hasDetail == true : interactive.usesProxy == true)
    #expect(model.publishedPreviewParameters == model.parameters)
    #expect(model.isRendering)
    #expect(model.previewImage?.size == NSSize(width: 320, height: 240))
    if detailed {
      #expect(model.previewDetail != nil)
    } else {
      #expect(try #require(model.previewImage.flatMap(PreviewBitmap.cgImage)).width == 160)
    }
    gate.release(1)
    try await settled(model)
    #expect(model.previewCorrectionCount == corrections + 2)
    try expectExactFinalRaster(model)
    try await model.flushSettings()
    #expect(
      try fixture.store.loadState().settingsByPath[fixture.urls[0].path]?
        .photoAdjustments.exposureEV == 0.4)
    #expect(model.undoActionName == "Exposure")
    model.previewRenderCompletionHook = nil
    model.undo()
    try await settled(model)
    #expect(model.parameters == baseline)
    #expect(!model.canUndo)
  }

  @Test("Repeated quick edits keep one active render and only the latest pending edit")
  func repeatedDiscreteEditsCoalesce() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let model = try await loadedModel(fixture)
    let gate = QuickEditCompletionGate()
    model.previewRenderCompletionHook = { await gate.hold($0) }
    defer {
      gate.releaseAll()
      model.previewRenderCompletionHook = nil
      model.closeAllScans()
    }
    let corrections = model.previewCorrectionCount
    quickEdit(model, exposure: 0.1)
    try await waitUntil { gate.arrivals.count == 1 }
    for exposure in [0.2, 0.3, 0.4] { quickEdit(model, exposure: exposure) }
    #expect(gate.arrivals.count == 1)
    gate.release(0)
    try await waitUntil { gate.arrivals.count == 2 }
    #expect(model.publishedPreviewParameters?.photoAdjustments.exposureEV == 0.1)
    #expect(gate.arrivals[1].photoAdjustments.exposureEV == 0.4)
    gate.release(1)
    try await waitUntil { gate.arrivals.count == 3 }
    #expect(model.publishedPreviewParameters?.photoAdjustments.exposureEV == 0.4)
    #expect(try #require(model.previewImage.flatMap(PreviewBitmap.cgImage)).width == 160)
    gate.release(2)
    try await settled(model)
    #expect(gate.arrivals.count == 3)
    #expect(model.previewCorrectionCount == corrections + 3)
    try expectExactFinalRaster(model)
  }

  @Test("A new drag during full refinement owns its next release")
  func newGestureDuringRefinementDoesNotRefinePrematurely() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let model = try await loadedModel(fixture)
    let gate = QuickEditCompletionGate()
    model.previewRenderCompletionHook = { await gate.hold($0) }
    defer {
      gate.releaseAll()
      model.previewRenderCompletionHook = nil
      model.closeAllScans()
    }
    let corrections = model.previewCorrectionCount
    quickEdit(model, exposure: 0.1)
    try await waitUntil { gate.arrivals.count == 1 }
    gate.release(0)
    try await waitUntil { gate.arrivals.count == 2 }
    model.beginEditingGesture(named: "Exposure")
    model.setExposureEV(0.2)
    gate.release(1)
    try await waitUntil { gate.arrivals.count == 3 }
    gate.release(2)
    try await waitUntil { !model.isRendering }
    #expect(gate.arrivals.count == 3)
    #expect(model.publishedPreviewParameters?.photoAdjustments.exposureEV == 0.2)
    #expect(try #require(model.previewImage.flatMap(PreviewBitmap.cgImage)).width == 160)
    model.endEditingGesture()
    try await waitUntil { gate.arrivals.count == 4 }
    gate.release(3)
    try await settled(model)
    #expect(model.previewCorrectionCount == corrections + 4)
    try expectExactFinalRaster(model)
  }

  @Test("An unchanged new gesture inherits the previous quick preview's refinement")
  func unchangedGesturePreservesRefinement() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let model = try await loadedModel(fixture)
    let gate = QuickEditCompletionGate()
    model.previewRenderCompletionHook = { await gate.hold($0) }
    defer {
      gate.releaseAll()
      model.previewRenderCompletionHook = nil
      model.closeAllScans()
    }
    quickEdit(model, exposure: 0.4)
    try await waitUntil { gate.arrivals.count == 1 }
    model.beginEditingGesture(named: "Exposure")
    gate.release(0)
    try await waitUntil { !model.isRendering }
    #expect(gate.arrivals.count == 1)
    #expect(try #require(model.previewImage.flatMap(PreviewBitmap.cgImage)).width == 160)
    model.endEditingGesture()
    try await waitUntil { gate.arrivals.count == 2 }
    gate.release(1)
    try await settled(model)
    try expectExactFinalRaster(model)
  }

  @Test(
    "Context changes discard the quick frame and supersede its deferred refinement",
    arguments: ["comparison", "geometry", "source"])
  func changedContextRejectsDeferredFrame(change: String) async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let model = try await loadedModel(fixture)
    let gate = QuickEditCompletionGate()
    model.previewRenderCompletionHook = { await gate.hold($0) }
    defer {
      gate.releaseAll()
      model.previewRenderCompletionHook = nil
      model.closeAllScans()
    }
    let published = model.renderStats.displayedRenders
    quickEdit(model, exposure: 0.4)
    try await waitUntil { gate.arrivals.count == 1 }
    switch change {
    case "comparison": model.showOriginal = true
    case "geometry": model.rotateClockwise()
    default:
      model.selection = fixture.urls[1]
      model.loadSelection()
      try await waitUntil { !model.isLoading }
    }
    gate.release(0)
    try await waitUntil { gate.arrivals.count == 2 }
    #expect(model.renderStats.displayedRenders == published)
    gate.release(1)
    try await settled(model)
    #expect(gate.arrivals.count == 2)
    #expect(model.renderStats.displayedRenders == published + 1)
    try expectExactFinalRaster(model)
  }

  @Test("Closing scans cancels deferred refinement and releases the model")
  func closingCancelsDeferredRefinement() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    var model: AppModel? = try await loadedModel(fixture)
    weak var releasedModel = model
    let gate = QuickEditCompletionGate()
    defer { gate.releaseAll() }
    model?.previewRenderCompletionHook = { await gate.hold($0) }
    quickEdit(try #require(model), exposure: 0.4)
    try await waitUntil { gate.arrivals.count == 1 }
    model?.closeAllScans()
    gate.release(0)
    try await waitUntil { model?.isRendering == false }
    #expect(gate.arrivals.count == 1)
    #expect(model?.previewImage == nil)
    #expect(model?.previewCachePhysicalBytes == 0)
    model?.previewRenderCompletionHook = nil
    try await model?.flushSettings()
    model = nil
    try await waitUntil { releasedModel == nil }
  }

  private func quickEdit(_ model: AppModel, exposure: Double) {
    model.beginEditingGesture(named: "Exposure")
    model.setExposureEV(exposure)
    model.endEditingGesture()
  }

  private func setDetailedDemand(_ model: AppModel) {
    model.setPreviewRenderDemand(
      PreviewRenderDemand(
        documentSize: CGSize(width: 320, height: 240),
        visibleRect: CGRect(x: 100, y: 80, width: 80, height: 60),
        backingScale: 2, magnification: 1))
  }

  private func loadedModel(_ fixture: Fixture) async throws -> AppModel {
    let model = AppModel(
      profileStore: ProfileStore(
        baseDirectory: fixture.directory.appendingPathComponent("profiles")),
      settingsStore: fixture.store, preferences: fixture.preferences)
    model.rawPreviewSessionDecoder = { url, _ in try Self.session(for: url) }
    model.importFiles(fixture.urls)
    try await settled(model)
    return model
  }

  private func settled(_ model: AppModel) async throws {
    try await waitUntil {
      model.previewSourceKind == .rawFull && model.previewImage != nil
        && !model.isLoading && !model.isRendering && !model.previewBackgroundWorkIsActive
        && model.previewStatisticsRevision == model.publishedRenderRevision
    }
  }

  private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !condition() {
      try #require(ContinuousClock.now < deadline, "Timed out waiting for quick-edit rendering")
      try await Task.sleep(for: .milliseconds(2))
    }
  }

  private func expectExactFinalRaster(_ model: AppModel) throws {
    let source = try #require(model.decodedImage)
    let actual = try #require(model.previewImage.flatMap(PreviewBitmap.cgImage))
    let renderer = try #require(StillPreviewRenderer(image: source, analysisImage: source))
    let expected = try #require(
      renderer.render(parameters: model.parameters, showOriginal: model.showOriginal))
    #expect(model.publishedPreviewParameters == model.parameters)
    #expect(model.previewDetail == nil)
    #expect(actual.width == expected.width && actual.height == expected.height)
    #expect(model.previewImage?.size == NSSize(width: expected.width, height: expected.height))
    try expectPreviewRGBPixelsMatch(
      actual, expected, label: "Quick-edit full refinement", requireOpaque: true)
  }

  nonisolated private static func session(for url: URL) throws -> CachedPreviewSession {
    let width = 320
    let height = 240
    let offset = (Int(url.deletingPathExtension().lastPathComponent) ?? 0) * 5_000
    let source = UInt16Image(
      width: width, height: height, channels: 3,
      pixels: (0..<(width * height * 3)).map {
        UInt16(4_000 + offset + ($0 * 173) % 44_000)
      })
    let proxy = source.resizedToFit(maxDimension: width / 2)
    return CachedPreviewSession(
      sourceKind: .rawFull, displaySource: source, analysisSource: source,
      previewRenderer: try #require(StillPreviewRenderer(image: source)),
      continuousEditSource: proxy,
      continuousEditRenderer: try #require(
        StillPreviewRenderer(image: proxy, analysisImage: source)),
      sourcePixelDimensions: .init(width: width, height: height))
  }

  private struct Fixture {
    let directory: URL
    let urls: [URL]
    let preferences: UserDefaults
    let suiteName: String
    let store: PerFileSettingsStore

    init() throws {
      let fixtureDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("fsc-quick-edits-\(UUID().uuidString)")
      directory = fixtureDirectory
      try FileManager.default.createDirectory(
        at: fixtureDirectory, withIntermediateDirectories: true)
      urls = (0..<2).map { fixtureDirectory.appendingPathComponent("\($0).RAF") }
      for url in urls { try Data().write(to: url) }
      suiteName = "fsc-quick-edits-\(UUID().uuidString)"
      preferences = try #require(UserDefaults(suiteName: suiteName))
      store = PerFileSettingsStore(baseDirectory: directory.appendingPathComponent("settings"))
      let parameters = ProcessingParameters(
        filmType: .slide, photoAdjustments: .init(schemaVersion: 4))
      try store.save(
        .init(
          settingsByPath: Dictionary(uniqueKeysWithValues: urls.map { ($0.path, parameters) }),
          editedPaths: []))
    }

    func cleanUp() {
      preferences.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: directory)
    }
  }
}

@MainActor
private final class QuickEditCompletionGate {
  private(set) var arrivals: [ProcessingParameters] = []
  private var continuations: [Int: CheckedContinuation<Void, Never>] = [:]
  private var isOpen = false

  func hold(_ parameters: ProcessingParameters) async {
    guard !isOpen else { return }
    let index = arrivals.count
    arrivals.append(parameters)
    await withCheckedContinuation { continuations[index] = $0 }
  }

  func release(_ index: Int) {
    continuations.removeValue(forKey: index)?.resume()
  }

  func releaseAll() {
    isOpen = true
    let pending = continuations.values
    continuations.removeAll()
    for continuation in pending { continuation.resume() }
  }
}
