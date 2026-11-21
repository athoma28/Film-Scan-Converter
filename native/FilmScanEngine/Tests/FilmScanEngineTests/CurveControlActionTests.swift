import FilmScanEngine
import Foundation
import Testing

@testable import FilmScanConverterMac

@Suite("Curve control actions", .serialized)
@MainActor
struct CurveControlActionTests {
  @Test(
    "Reset All restores every available channel in one persisted undo step",
    arguments: [FilmBase.slide, .blackAndWhite])
  func resetAllChannelsUndoTogether(base: FilmBase) async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("fsc-curve-reset-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PerFileSettingsStore(baseDirectory: directory)
    let input = try #require(
      Bundle.module.url(
        forResource: "input", withExtension: "png", subdirectory: "Fixtures/decode_png8"))
    let model = AppModel(settingsStore: store)
    model.importFiles([input])
    try await waitUntil { model.previewImage != nil && !model.isLoading && !model.isRendering }
    model.setFilmBase(base)

    var recipe = LookRecipe.cleanInvert
    recipe.curveEnabled = true
    recipe.curveControlPoints = [.init(input: 0, output: 0.1), .init(input: 1, output: 0.9)]
    recipe.redCurveEnabled = true
    recipe.redCurveControlPoints = [.init(input: 0, output: 0.2), .init(input: 1, output: 0.8)]
    recipe.greenCurveEnabled = true
    recipe.greenCurveControlPoints = [.init(input: 0, output: 0.3), .init(input: 1, output: 0.7)]
    recipe.blueCurveEnabled = true
    recipe.blueCurveControlPoints = [.init(input: 0, output: 0.4), .init(input: 1, output: 0.6)]
    recipe.photoAdjustments.exposureEV = 0.3
    recipe.shadowWheel = .init(hue: 120, strength: 0.25)
    model.applyLookRecipe(recipe)
    let before = model.parameters
    let priorAction = model.undoActionName
    let linear = [CurvePoint(input: 0, output: 0), CurvePoint(input: 1, output: 1)]
    var expected = before
    expected.curveControlPoints = linear
    if base != .blackAndWhite {
      expected.redCurveControlPoints = linear
      expected.greenCurveControlPoints = linear
      expected.blueCurveControlPoints = linear
    }

    let editAction: EditingGestureAction = { name, editing in
      model.editingGestureChanged(name, isEditing: editing)
    }
    IntegratedCurvesView.resetAllChannels(in: model, editingGestureAction: editAction)
    #expect(model.parameters == expected)
    #expect(model.undoActionName == "Reset All Curves")
    let submissions = model.renderStats.submittedSnapshots
    IntegratedCurvesView.resetAllChannels(in: model, editingGestureAction: editAction)
    #expect(model.renderStats.submittedSnapshots == submissions)

    model.undo()
    #expect(model.parameters == before)
    #expect(model.undoActionName == priorAction)
    #expect(model.redoActionName == "Reset All Curves")
    model.redo()
    #expect(model.parameters == expected)
    #expect(!model.canRedo)
    try await waitUntil { !model.isRendering }
    try await model.flushSettings()
    var expectedPersisted = expected
    expectedPersisted.filmNegativeParams.measuredMedians = nil
    #expect(
      try store.loadState().settingsByPath[input.standardizedFileURL.path] == expectedPersisted)
  }

  private func waitUntil(_ ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while !ready() {
      try #require(ContinuousClock.now < deadline)
      try await Task.sleep(for: .milliseconds(10))
    }
  }
}
