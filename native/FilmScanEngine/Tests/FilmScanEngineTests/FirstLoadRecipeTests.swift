import AppKit
import FilmScanEngine
import Foundation
import Testing

@testable import FilmScanConverterMac

@Suite("First-load recipe application", .serialized)
@MainActor
struct FirstLoadRecipeTests {
  enum Application: CaseIterable {
    case recipe, preset, clipboard, reset
  }

  enum InitialState: CaseIterable {
    case unseen, automatic, preservingLook, original
  }

  @Test(
    "Recipes applied before decode preserve pending classification and intentional Original",
    arguments: Application.allCases, InitialState.allCases
  )
  func applyBeforeDecode(application: Application, initialState: InitialState) async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("first-load-recipe-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let input = directory.appendingPathComponent("negative.png")
    let image = UInt16Image(
      width: 8, height: 8, channels: 3,
      pixels: (0..<64).flatMap {
        $0.isMultiple(of: 2) ? [UInt16(9000), 18000, 41000] : [5000, 13000, 34000]
      })
    try image.write(to: input, format: .png, parameters: .init(format: .png))
    let store = PerFileSettingsStore(baseDirectory: directory)
    var initial = ProcessingParameters(photoAdjustments: .init())
    switch initialState {
    case .unseen, .original: break
    case .automatic: initial.pendingFilmBaseInitialization = .automatic
    case .preservingLook: initial.pendingFilmBaseInitialization = .preservingLook
    }
    if initialState != .unseen {
      try store.save(.init(settingsByPath: [input.path: initial], editedPaths: []))
    }
    var recipe = LookRecipe.warm
    recipe.photoAdjustments.exposureEV = 0.63
    recipe.castCleanup = 0.23
    recipe.colorSeparation = 0.71
    if application == .reset {
      recipe = CorrectionSettings(capturing: ProcessingParameters(photoAdjustments: .init())).recipe
    }
    let settings = CorrectionSettings(recipe: recipe)
    let clipboard = CorrectionSettingsClipboard(pasteboard: FirstLoadRecipePasteboard())
    try clipboard.write(settings)
    let model = AppModel(settingsStore: store, settingsClipboard: clipboard, previewMemoryBudget: 1)
    defer { model.closeAllScans() }

    // No suspension between import and the action: the initial decode cannot
    // publish, reproducing a menu action while the first preview is loading.
    model.importFiles([input])
    #expect(model.isLoading)
    #expect(model.previewImage == nil)
    switch application {
    case .recipe: model.applyLookRecipe(recipe)
    case .preset:
      model.applyCorrectionPreset(NamedCorrectionPreset(name: "Saved look", settings: settings))
    case .clipboard: model.pasteCorrectionSettings()
    case .reset: model.resetDevelopAdjustments()
    }
    let shouldClassify = initialState != .original
    #expect(
      model.parameters.pendingFilmBaseInitialization == (shouldClassify ? .preservingLook : nil))
    #expect(model.parameters.photoAdjustments == recipe.photoAdjustments)
    if shouldClassify {
      #expect(model.parameters.filmNegativeParams.densityCastRemovalStrength == recipe.castCleanup)
      #expect(model.parameters.filmNegativeParams.densityUnmixStrength == recipe.colorSeparation)
    }

    try await settled(model)
    try verifyPreview(model)
    #expect(model.parameters.pendingFilmBaseInitialization == nil)
    #expect(FilmBase.resolved(from: model.parameters) == (shouldClassify ? .colorC41 : .original))
    #expect(model.parameters.photoAdjustments == recipe.photoAdjustments)
    if shouldClassify {
      #expect(model.parameters.filmNegativeParams.densityCastRemovalStrength == recipe.castCleanup)
      #expect(model.parameters.filmNegativeParams.densityUnmixStrength == recipe.colorSeparation)
    }
    let applied = model.parameters
    model.undo()
    #expect(model.parameters.pendingFilmBaseInitialization == nil)
    #expect(FilmBase.resolved(from: model.parameters) == (shouldClassify ? .colorC41 : .original))
    #expect(model.parameters.photoAdjustments.exposureEV == 0)
    model.redo()
    if shouldClassify {
      #expect(model.parameters == applied)
    } else {
      #expect(withoutMeasuredMedians(model.parameters) == withoutMeasuredMedians(applied))
    }
    try await settled(model)
    try verifyPreview(model)
    try await model.flushSettings()
    let persisted = try #require(store.loadState().settingsByPath[input.path])
    #expect(persisted == withoutMeasuredMedians(applied))
  }

  @Test(
    "Early geometry keeps automatic classification; explicit Original remains intentional",
    arguments: [false, true])
  func geometryBeforeDecode(chooseOriginal: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("early-geometry-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let input = directory.appendingPathComponent("negative.png")
    let image = UInt16Image(
      width: 8, height: 8, channels: 3,
      pixels: (0..<64).flatMap {
        $0.isMultiple(of: 2) ? [UInt16(9000), 18000, 41000] : [5000, 13000, 34000]
      })
    try image.write(to: input, format: .png, parameters: .init(format: .png))
    let store = PerFileSettingsStore(baseDirectory: directory)
    let model = AppModel(settingsStore: store, previewMemoryBudget: 1)
    defer { model.closeAllScans() }
    model.importFiles([input])
    #expect(model.isLoading)
    #expect(model.parameters.pendingFilmBaseInitialization == .automatic)
    if chooseOriginal { model.setFilmBase(.original) }
    model.rotateClockwise()
    model.toggleFlip()
    model.setDarkThreshold(31)
    model.setLightThreshold(93)
    #expect(model.parameters.pendingFilmBaseInitialization == (chooseOriginal ? nil : .automatic))
    try await settled(model)
    try verifyPreview(model)
    #expect(FilmBase.resolved(from: model.parameters) == (chooseOriginal ? .original : .colorC41))
    #expect(model.parameters.pendingFilmBaseInitialization == nil)
    #expect(model.parameters.rotation == 1)
    #expect(model.parameters.flip)
    #expect(model.parameters.darkThreshold == 31)
    #expect(model.parameters.lightThreshold == 93)
    if !chooseOriginal {
      let expected = FilmBase.automaticallyClassifiedParameters(
        base: ProcessingParameters(photoAdjustments: .init()), image: image)
      #expect(
        CorrectionSettings(capturing: model.parameters) == CorrectionSettings(capturing: expected))
    }
    let applied = model.parameters
    for _ in 0..<4 { model.undo() }
    #expect(model.parameters.rotation == 0)
    #expect(!model.parameters.flip)
    #expect(FilmBase.resolved(from: model.parameters) == (chooseOriginal ? .original : .colorC41))
    for _ in 0..<4 { model.redo() }
    if chooseOriginal {
      #expect(withoutMeasuredMedians(model.parameters) == withoutMeasuredMedians(applied))
    } else {
      #expect(model.parameters == applied)
    }
    try await settled(model)
    try verifyPreview(model)
    try await model.flushSettings()
    #expect(try store.loadState().settingsByPath[input.path] == withoutMeasuredMedians(applied))
  }

  // Source analysis is recomputed on decode, deliberately omitted from saved
  // settings, and absent from edits captured before the first decode completes.
  // Every persisted control and initialization field must still match exactly.
  private func withoutMeasuredMedians(_ parameters: ProcessingParameters) -> ProcessingParameters {
    var result = parameters
    result.filmNegativeParams.measuredMedians = nil
    return result
  }

  private func settled(_ model: AppModel) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while model.previewImage == nil || model.isLoading || model.isRendering {
      try #require(ContinuousClock.now < deadline, "First-load preview did not settle")
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  private func verifyPreview(_ model: AppModel) throws {
    let source = try #require(model.decodedImage)
    let expected = try #require(
      FilmProcessing.correctedPreview(image: source, parameters: model.parameters)
        .makePreviewCGImage())
    let displayed = try #require(model.previewImage)
    let actual = try #require(PreviewBitmap.cgImage(from: displayed))
    try expectPreviewRGBPixelsMatch(actual, expected, tolerance: 2)
  }

}

private final class FirstLoadRecipePasteboard: CorrectionSettingsPasteboard {
  private var data: Data?
  private var text: String?

  func clearContents() -> Int {
    data = nil
    text = nil
    return 0
  }

  func setData(_ data: Data?, forType dataType: NSPasteboard.PasteboardType) -> Bool {
    self.data = data
    return true
  }

  func setString(_ string: String, forType dataType: NSPasteboard.PasteboardType) -> Bool {
    text = string
    return true
  }

  func data(forType dataType: NSPasteboard.PasteboardType) -> Data? { data }
  func string(forType dataType: NSPasteboard.PasteboardType) -> String? { text }
}
