import Foundation
import Testing

@testable import FilmScanEngine

@Suite("Python pixel-equivalence fixtures")
struct UInt16ImageTests {
  @Test("Rotation and horizontal flip match Python")
  func rotateAndFlip() throws {
    let fixture = try FixtureLoader.loadCase("rotate_flip")

    let actual = fixture.input.rotated(quarterTurns: 1, flipHorizontally: true)

    #expect(fixture.metadata.stage == "rotate")
    #expect(actual == fixture.expected)
    #expect([actual.height, actual.width, actual.channels] == fixture.metadata.outputShape)
  }

  @Test("Frame and aspect-ratio padding match Python")
  func frameAndAspectRatio() throws {
    let fixture = try FixtureLoader.loadCase("frame_aspect")

    let actual = fixture.input.addingFrame(
      percent: 10,
      aspectRatio: AspectRatio(width: 3, height: 2)
    )

    #expect(fixture.metadata.stage == "add_frame")
    #expect(actual == fixture.expected)
    #expect([actual.height, actual.width, actual.channels] == fixture.metadata.outputShape)
  }

  @Test("Processing parameters round trip through JSON")
  func processingParametersCodable() throws {
    let parameters = ProcessingParameters(
      borderCrop: 2.5,
      flip: true,
      rotation: 3,
      straightenAngle: -4.25,
      filmType: .colourNegative,
      gamma: 25,
      temperature: -10,
      saturation: 120,
      cropRect: RotatedRect(centerX: 0.5, centerY: 0.5, width: 0.8, height: 0.7, angle: 2),
      manualCrop: NormalizedCropRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6)
    )

    let encoded = try JSONEncoder().encode(parameters)
    let decoded = try JSONDecoder().decode(ProcessingParameters.self, from: encoded)

    #expect(decoded == parameters)
  }

  @Test("Processing parameters without a crop coordinate marker migrate as legacy")
  func processingParametersMigratesLegacyCropCoordinates() throws {
    let json = Data(
      #"{"cropRect":{"centerX":0.625,"centerY":0.4,"width":0.75,"height":0.4,"angle":0}}"#.utf8)

    let decoded = try JSONDecoder().decode(ProcessingParameters.self, from: json)

    #expect(decoded.cropRectCoordinateSpace == .legacyTransposedAxes)
  }

  @Test("Film modes expose only corrections that processing applies")
  func filmModeCorrectionCapabilities() {
    #expect(FilmType.cropOnly.supportsToneCorrections == false)
    #expect(FilmType.cropOnly.supportsColorCorrections == false)
    #expect(FilmType.blackAndWhiteNegative.supportsToneCorrections == true)
    #expect(FilmType.blackAndWhiteNegative.supportsColorCorrections == false)
    #expect(FilmType.colourNegative.supportsToneCorrections == true)
    #expect(FilmType.colourNegative.supportsColorCorrections == true)
    #expect(FilmType.slide.supportsToneCorrections == true)
    #expect(FilmType.slide.supportsColorCorrections == true)
  }

  @Test("Preview proxy fits within the requested dimension")
  func previewProxyResize() {
    let image = UInt16Image(
      width: 4,
      height: 2,
      channels: 1,
      pixels: [0, 1, 2, 3, 4, 5, 6, 7]
    )

    let resized = image.resizedToFit(maxDimension: 2)

    #expect(resized.width == 2)
    #expect(resized.height == 1)
    #expect(resized.pixels == [0, 2])
  }

  @Test("Exact resize preserves nearest source samples in every channel", arguments: [1, 3])
  func exactResize(channels: Int) {
    let pixels = (0..<8).flatMap { pixel in
      (0..<channels).map { UInt16(pixel * 10 + $0) }
    }
    let image = UInt16Image(width: 4, height: 2, channels: channels, pixels: pixels)

    let resized = image.resized(width: 2, height: 4)

    let expectedPixels = [0, 2, 0, 2, 4, 6, 4, 6].flatMap { pixel in
      (0..<channels).map { UInt16(pixel * 10 + $0) }
    }
    #expect(
      resized == UInt16Image(width: 2, height: 4, channels: channels, pixels: expectedPixels))
  }

  @Test(
    "Row-copy resize matches per-pixel nearest-neighbour sampling",
    arguments: [
      (997, 613, 3, 256, 157), (613, 997, 1, 41, 67), (31, 17, 3, 64, 33), (9, 7, 2, 4, 11),
      (5, 3, 4, 3, 1), (7_752, 5, 3, 2_048, 2),
    ])
  func rowCopyResize(
    sourceWidth: Int, sourceHeight: Int, channels: Int, outputWidth: Int, outputHeight: Int
  ) {
    let pixels = (0..<(sourceWidth * sourceHeight * channels)).map {
      UInt16(truncatingIfNeeded: $0 &* 2_654_435_761 >> 7)
    }
    let image = UInt16Image(
      width: sourceWidth, height: sourceHeight, channels: channels, pixels: pixels)
    var expected: [UInt16] = []
    for y in 0..<outputHeight {
      for x in 0..<outputWidth {
        let sourceX = min(sourceWidth - 1, x * sourceWidth / outputWidth)
        let sourceY = min(sourceHeight - 1, y * sourceHeight / outputHeight)
        let start = (sourceY * sourceWidth + sourceX) * channels
        expected.append(contentsOf: pixels[start..<(start + channels)])
      }
    }

    #expect(
      image.resized(width: outputWidth, height: outputHeight)
        == UInt16Image(
          width: outputWidth, height: outputHeight, channels: channels, pixels: expected))
    let fitted = image.resizedToFit(maxDimension: max(1, max(sourceWidth, sourceHeight) / 3))
    #expect(fitted == image.resized(width: fitted.width, height: fitted.height))
  }

  @Test("Simple invert complements every channel")
  func invertedComplementsChannels() {
    let image = UInt16Image(
      width: 2,
      height: 1,
      channels: 3,
      pixels: [0, 1, 32_768, 65_535, 65_534, 0]
    )

    #expect(
      image.inverted().pixels == [
        UInt16.max, UInt16.max - 1, UInt16.max - 32_768,
        0, 1, UInt16.max,
      ])
    #expect(image.inverted().inverted() == image)
  }

  @Test("16-bit preview image preserves dimensions and component depth")
  func previewImage16() {
    let image = UInt16Image(width: 1, height: 1, channels: 3, pixels: [1, 2, 3])

    let preview = image.makePreviewCGImage16()

    #expect(preview?.width == 1)
    #expect(preview?.height == 1)
    #expect(preview?.bitsPerComponent == 16)
    #expect(preview?.bitsPerPixel == 64)
    let data = preview?.dataProvider?.data as Data?
    let components = data?.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
    #expect(components == [3, 2, 1, .max])
  }

  @Test("Zero-light neutralization supports single-channel and multi-channel targets")
  func neutralizeInvertedZeroLightChannels() {
    let source3 = UInt16Image(
      width: 2, height: 1, channels: 3,
      pixels: [200, 500, 1000, 200, 500, 2000]
    )
    var target1 = UInt16Image(
      width: 2, height: 1, channels: 1,
      pixels: [12_000, 34_000]
    )
    target1.neutralizeInvertedZeroLight(from: source3, threshold: 1024)
    #expect(target1.pixels == [65535, 34_000])

    var target3 = UInt16Image(
      width: 2, height: 1, channels: 3,
      pixels: [1000, 2000, 3000, 4000, 5000, 6000]
    )
    target3.neutralizeInvertedZeroLight(from: source3, threshold: 1024)
    #expect(target3.pixels == [65535, 65535, 65535, 4000, 5000, 6000])
  }
}
