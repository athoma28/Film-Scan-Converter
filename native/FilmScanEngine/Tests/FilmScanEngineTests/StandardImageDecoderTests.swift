import Foundation
import ImageIO
import Testing

@testable import FilmScanEngine

@Suite("Standard image decoding")
struct StandardImageDecoderTests {
  @Test("8-bit PNG decode matches Python cv2 loading and scaling")
  func decode8BitPNG() throws {
    let actual = try StandardImageDecoder.decode(
      FixtureLoader.fixtureURL("decode_png8", file: "input.png")
    )
    let expected = try FixtureLoader.loadExpected("decode_png8")

    #expect(actual == expected)
    #expect(actual.channels == 3)
  }

  @Test("8-bit BMP decode matches Python cv2 loading and scaling")
  func decode8BitBMP() throws {
    let actual = try StandardImageDecoder.decode(
      FixtureLoader.fixtureURL("decode_bmp8", file: "input.bmp")
    )
    let expected = try FixtureLoader.loadExpected("decode_bmp8")

    #expect(actual == expected)
    #expect(actual.channels == 3)
  }

  @Test("8-bit JPEG decode stays within documented Python cv2 tolerance")
  func decode8BitJPEG() throws {
    let actual = try StandardImageDecoder.decode(
      FixtureLoader.fixtureURL("decode_jpeg8", file: "input.jpg")
    )
    let expected = try FixtureLoader.loadExpected("decode_jpeg8")

    #expect(actual.width == expected.width)
    #expect(actual.height == expected.height)
    #expect(actual.channels == expected.channels)
    #expect(maximumDifference(actual.pixels, expected.pixels) <= 2_560)
    #expect(meanDifference(actual.pixels, expected.pixels) <= 512)
  }

  @Test("16-bit TIFF decode matches Python cv2 loading")
  func decode16BitTIFF() throws {
    let actual = try StandardImageDecoder.decode(
      FixtureLoader.fixtureURL("decode_tiff16", file: "input.tiff")
    )
    let expected = try FixtureLoader.loadExpected("decode_tiff16")

    #expect(actual == expected)
    #expect(actual.channels == 3)
  }

  @Test("Preview decode asks ImageIO for a bounded image without changing the full decoder")
  func decodeBoundedPreview() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("fsc-standard-preview-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("large.tiff")
    let source = UInt16Image(
      width: 1_200,
      height: 800,
      channels: 3,
      pixels: [UInt16](repeating: 32_768, count: 1_200 * 800 * 3)
    )
    try source.write(to: url, format: .tiff, parameters: ExportParameters(format: .tiff))

    let decoded = try StandardImageDecoder.decodePreviewWithDimensions(url, maxDimension: 160)
    let preview = decoded.image
    let full = try StandardImageDecoder.decode(url)

    #expect(max(preview.width, preview.height) <= 160)
    #expect(max(preview.width, preview.height) >= 150)
    #expect(preview.channels == 3)
    #expect(full.width == 1_200)
    #expect(full.height == 800)
    #expect(decoded.fullResolutionDimensions == PixelDimensions(width: 1_200, height: 800))
  }

  @Test("Preview and full decode apply the same metadata orientation")
  func decodeMetadataOrientationConsistently() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("fsc-standard-orientation-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("oriented.tiff")
    // Distinct binary colors expose wrong turn direction or mirroring without
    // introducing quantization differences in ImageIO's bounded preview.
    let colors: [[UInt16]] = [
      [0, 0, 0], [.max, 0, 0], [0, .max, 0], [.max, .max, 0],
      [0, 0, .max], [.max, 0, .max], [0, .max, .max], [.max, .max, .max],
    ]
    let source = UInt16Image(
      width: 4, height: 2, channels: 3, pixels: colors.flatMap { $0 })
    let cgImage = try #require(source.makeExportCGImage16())
    let destination = try #require(
      CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil)
    )
    CGImageDestinationAddImage(
      destination,
      cgImage,
      [kCGImagePropertyOrientation: 6] as CFDictionary
    )
    #expect(CGImageDestinationFinalize(destination))

    let preview = try StandardImageDecoder.decodePreview(url, maxDimension: 16)
    let bounded = try StandardImageDecoder.decodePreviewWithDimensions(url, maxDimension: 2)
    let full = try StandardImageDecoder.decode(url)

    #expect(preview.width == 2)
    #expect(preview.height == 4)
    #expect(full.width == preview.width)
    #expect(full.height == preview.height)
    #expect(bounded.image.height == 2)
    #expect(bounded.fullResolutionDimensions == PixelDimensions(width: 2, height: 4))
    // EXIF 6 is a clockwise quarter turn: each source column becomes a row,
    // with the bottom source pixel on the left.
    let expected = UInt16Image(
      width: 2, height: 4, channels: 3,
      pixels: [4, 0, 5, 1, 6, 2, 7, 3].flatMap { colors[$0] })
    #expect(full == expected)
    #expect(preview == expected)
  }

  @Test("8-bit grayscale PNG decode matches Python cv2 loading and scaling")
  func decode8BitGrayscalePNG() throws {
    let actual = try StandardImageDecoder.decode(
      FixtureLoader.fixtureURL("decode_grayscale_png8", file: "input.png")
    )
    let expected = try FixtureLoader.loadExpected("decode_grayscale_png8")

    #expect(actual == expected)
    #expect(actual.channels == 1)
  }

  @Test("RAW extensions do not enter the standard image decoder")
  func rejectRAWExtension() {
    #expect(throws: StandardImageDecoderError.self) {
      try StandardImageDecoder.decode(URL(fileURLWithPath: "/tmp/scan.raf"))
    }
  }

  @Test("Truncated standard images fail cleanly in full and preview decoders")
  func rejectTruncatedImage() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("fsc-truncated-standard-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("truncated.png")
    try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: url)

    #expect(throws: StandardImageDecoderError.self) {
      try StandardImageDecoder.decode(url)
    }
    #expect(throws: StandardImageDecoderError.self) {
      try StandardImageDecoder.decodePreview(url, maxDimension: 256)
    }
  }

  @Test("Engine buffers create preview images without changing dimensions")
  func previewImage() throws {
    let decoded = try StandardImageDecoder.decode(
      FixtureLoader.fixtureURL("decode_png8", file: "input.png")
    )
    let preview = try #require(decoded.makePreviewCGImage())

    #expect(preview.width == decoded.width)
    #expect(preview.height == decoded.height)
  }

  private func maximumDifference(_ lhs: [UInt16], _ rhs: [UInt16]) -> UInt16 {
    zip(lhs, rhs).map { left, right in
      left >= right ? left - right : right - left
    }.max() ?? 0
  }

  private func meanDifference(_ lhs: [UInt16], _ rhs: [UInt16]) -> Double {
    let total = zip(lhs, rhs).reduce(0.0) { result, pair in
      result + Double(pair.0 >= pair.1 ? pair.0 - pair.1 : pair.1 - pair.0)
    }
    return total / Double(lhs.count)
  }
}
