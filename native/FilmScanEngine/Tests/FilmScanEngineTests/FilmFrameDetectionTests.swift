import FilmScanEngine
import Foundation
import Testing

@Suite("Film picture-frame detection")
struct FilmFrameDetectionTests {
  @Test("Auto Frame excludes sprockets and clear rebate from an aligned scan")
  func pictureArea() throws {
    let width = 320
    let height = 230
    let scan = Self.scan(width: width, height: height) { x, y in
      guard (19...300).contains(x), (8...220).contains(y) else { return 400 }
      if (27...291).contains(x), (29...201).contains(y) {
        return UInt16(11_000 + (x * 49 + y * 53) % 6_000)
      }
      if y < 24 || y > 206, x % 26 < 12 { return 60_000 }
      return 30_000
    }

    let result = try #require(Self.detect(scan))
    #expect(result.perspectiveCrop == nil)
    let rect = ContourDetection.denormalize(result.rect, imageWidth: width, imageHeight: height)
    #expect(abs(rect.angle) < 0.6)
    #expect(abs(rect.centerX - 159) < 2)
    #expect(abs(rect.centerY - 115) < 2)
    #expect(abs(rect.width - 264) < 4)
    #expect(abs(rect.height - 172) < 4)
    let cropped = try #require(PerspectiveTransform.crop(scan, normalizedRect: result.rect))
    #expect(cropped.pixels.allSatisfy { $0 < 20_000 })
  }

  @Test("Auto Frame corrects a four-sided keystone across input sizes", arguments: [331, 1_103])
  func perspectiveWarp(width: Int) throws {
    let height = Int(Double(width) * 0.758)
    let scan = Self.keystonedScan(width: width, height: height)

    let result = try #require(Self.detect(scan, maxDimension: 401))
    let perspective = try #require(result.perspectiveCrop)
    for (actual, expected) in zip(perspective.points, Self.keystonedCorners) {
      #expect(abs(actual.x - expected.x) < 0.018)
      #expect(abs(actual.y - expected.y) < 0.018)
    }

    let cropped = try #require(PerspectiveTransform.crop(scan, perspectiveCrop: perspective))
    #expect(cropped.width > cropped.height)
    let row = cropped.height / 2
    let scanline = stride(from: 4, to: cropped.width - 4, by: 4).map { x in
      cropped.pixels[(row * cropped.width + x) * cropped.channels]
    }
    #expect(scanline.allSatisfy { (10_500...12_500).contains(Int($0)) })
    let topMiddle = cropped.width / 2 * cropped.channels
    let bottomMiddle = ((cropped.height - 1) * cropped.width + cropped.width / 2) * cropped.channels
    #expect(cropped.pixels[topMiddle] < 9_000)
    #expect(cropped.pixels[bottomMiddle] > 13_000)
  }

  @Test("Uniform scans and small foreground details supply no film frame")
  func noFrame() {
    let uniform = Self.scan(width: 180, height: 120) { _, _ in 43_000 }
    let detail = Self.scan(width: 180, height: 120) { x, y in
      (20...48).contains(x) && (25...47).contains(y) ? 43_000 : 500
    }
    #expect(Self.detect(uniform) == nil)
    #expect(Self.detect(detail) == nil)
  }

  @Test("Adjusted thresholds preserve the brightness-mask workflow")
  func adjustedThresholds() throws {
    let scan = Self.scan(width: 180, height: 140) { x, y in
      (22...158).contains(x) && (20...123).contains(y) ? 12_000 : 500
    }
    let threshold = scan.getThreshold(darkThreshold: 10, lightThreshold: 100)
    let expected = try #require(ContourDetection.findOptimalCrop(threshold: threshold))
    let detected = try #require(
      FilmFrameDetection.detect(in: scan, darkThreshold: 10, lightThreshold: 100))
    #expect(detected.rect == expected.rect)
    #expect(detected.threshold == threshold)
    #expect(detected.perspectiveCrop == nil)
  }

  static let keystonedCorners: [SIMD2<Double>] = [
    .init(0.16, 0.14), .init(0.82, 0.21), .init(0.87, 0.85), .init(0.12, 0.79),
  ]

  static func keystonedScan(width: Int = 331, height: Int = 251) -> UInt16Image {
    let points = keystonedCorners.map { (Float($0.x), Float($0.y)) }
    let matrix = PerspectiveTransform.computeHomography(
      srcPoints: points, dstPoints: [(0, 0), (1, 0), (1, 1), (0, 1)])!
    return scan(width: width, height: height) { x, y in
      let u = Float(x) / Float(width - 1)
      let v = Float(y) / Float(height - 1)
      let denominator = matrix[6] * u + matrix[7] * v + matrix[8]
      let normalizedX = (matrix[0] * u + matrix[1] * v + matrix[2]) / denominator
      let normalizedY = (matrix[3] * u + matrix[4] * v + matrix[5]) / denominator
      guard (0...1).contains(normalizedX), (0...1).contains(normalizedY) else { return 500 }
      return UInt16(7_000 + normalizedY * 8_000)
    }
  }

  private static func detect(_ scan: UInt16Image, maxDimension: Int = 2000)
    -> FilmFrameDetection.Result?
  {
    FilmFrameDetection.detect(
      in: scan, darkThreshold: 25, lightThreshold: 100, maxDimension: maxDimension)
  }

  private static func scan(width: Int, height: Int, pixel: (Int, Int) -> UInt16) -> UInt16Image {
    var pixels = [UInt16]()
    pixels.reserveCapacity(width * height * 3)
    for y in 0..<height {
      for x in 0..<width {
        let value = pixel(x, y)
        pixels.append(contentsOf: [value, value, value])
      }
    }
    return UInt16Image(width: width, height: height, channels: 3, pixels: pixels)
  }
}
