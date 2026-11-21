import AppKit
import CoreGraphics
import SwiftUI
import Testing

@testable import FilmScanConverterMac

@Suite("Color wheel pointer geometry")
struct ColorWheelGeometryTests {
  @Test(
    "Complete grading wheels preserve hue, radial saturation, and marker placement",
    arguments: [70, 110])
  @MainActor
  func renderedHueDirection(width: Int) throws {
    // Match the inspector's 120-point control height at compact and roomy widths.
    // Opposite markers let us locate the actual rendered marker independently
    // of ColorWheelGeometry, while the underlying wheel remains identical.
    let right = try renderWheel(width: width, hue: 0)
    let left = try renderWheel(width: width, hue: 180)
    let bounds = try coloredDiskBounds(right)
    #expect(abs(bounds.width - bounds.height) <= 4)
    #expect(bounds.width >= (width == 70 ? 66 : 78))
    #expect(bounds.width <= CGFloat(width))
    let center = CGPoint(x: bounds.midX, y: bounds.midY)
    let radius = min(bounds.width, bounds.height) / 2
    func sample(_ dx: CGFloat, _ dy: CGFloat) throws -> NSColor {
      try color(right, at: CGPoint(x: center.x + dx * radius, y: center.y + dy * radius))
    }
    let east = try sample(0.78, 0)
    let north = try sample(0, -0.78)
    let west = try sample(-0.78, 0)
    let south = try sample(0, 0.78)
    #expect(east.redComponent > east.greenComponent + 0.25)
    #expect(east.redComponent > east.blueComponent + 0.25)
    #expect(north.greenComponent > north.blueComponent + 0.25)
    #expect(west.greenComponent > west.redComponent + 0.25)
    #expect(west.blueComponent > west.redComponent + 0.25)
    #expect(south.blueComponent > south.greenComponent + 0.25)
    let middle = try sample(0, 0)
    #expect(min(middle.redComponent, middle.greenComponent, middle.blueComponent) > 0.9)
    let inner = try sample(0, -0.25)
    #expect(chroma(north) > chroma(inner) + 0.15)

    // Half strength travels halfway from the disk center to the marker ring,
    // which is inset seven points to keep the visible marker inside the wheel.
    for (isRight, sign) in [(true, CGFloat(1)), (false, CGFloat(-1))] {
      let marker = try markerCenter(right, comparedWith: left, disk: bounds, rightHalf: isRight)
      #expect(abs(marker.x - (center.x + sign * (radius - 7) / 2)) < 2)
      #expect(abs(marker.y - center.y) < 1.5)
      // Attribute each difference to its requested hue; absolute differences
      // alone would also pass if production swapped the two marker positions.
      let selected = try color(isRight ? right : left, at: marker)
      let unselected = try color(isRight ? left : right, at: marker)
      #expect(min(selected.redComponent, selected.greenComponent, selected.blueComponent) > 0.9)
      #expect(chroma(selected) < 0.05)
      #expect(chroma(unselected) > 0.15)
    }
  }

  @MainActor
  private func renderWheel(width: Int, hue: Double) throws -> NSBitmapImageRep {
    let renderer = ImageRenderer(
      content: ColorWheelControl(title: "Midtones", hue: hue, strength: 0.5) { _, _ in
        Issue.record("Rendering a wheel must not invoke its editing callback")
      }
      .frame(width: CGFloat(width), height: 120)
      .environment(\.colorScheme, .dark)
      .background(Color.black))
    renderer.scale = 2
    let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    try #require(bitmap.pixelsWide == width * 2 && bitmap.pixelsHigh == 240)
    if let path = ProcessInfo.processInfo.environment["FSC_COLOR_WHEEL_CAPTURE_DIRECTORY"] {
      let directory = URL(fileURLWithPath: path, isDirectory: true)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let png = try #require(bitmap.representation(using: .png, properties: [:]))
      try png.write(to: directory.appendingPathComponent("wheel-\(width)-hue-\(Int(hue)).png"))
    }
    return bitmap
  }

  private func color(_ bitmap: NSBitmapImageRep, at point: CGPoint) throws -> NSColor {
    let x = Int((point.x * 2).rounded(.down))
    let y = Int((point.y * 2).rounded(.down))
    try #require(x >= 0 && x < bitmap.pixelsWide && y >= 0 && y < bitmap.pixelsHigh)
    return try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
  }

  private func chroma(_ color: NSColor) -> CGFloat {
    max(color.redComponent, color.greenComponent, color.blueComponent)
      - min(color.redComponent, color.greenComponent, color.blueComponent)
  }

  private func coloredDiskBounds(_ bitmap: NSBitmapImageRep) throws -> CGRect {
    var bounds = CGRect.null
    for y in 0..<bitmap.pixelsHigh {
      for x in 0..<bitmap.pixelsWide {
        let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
        if chroma(color) > 0.12 {
          bounds = bounds.union(
            CGRect(x: CGFloat(x) / 2, y: CGFloat(y) / 2, width: 0.5, height: 0.5))
        }
      }
    }
    try #require(!bounds.isNull, "The production control did not render a colored wheel")
    return bounds
  }

  private func markerCenter(
    _ first: NSBitmapImageRep, comparedWith second: NSBitmapImageRep, disk: CGRect, rightHalf: Bool
  ) throws -> CGPoint {
    var weight: CGFloat = 0
    var weightedX: CGFloat = 0
    var weightedY: CGFloat = 0
    for y in Int(disk.minY * 2)..<Int(disk.maxY * 2) {
      for x in Int(disk.minX * 2)..<Int(disk.maxX * 2) {
        let point = CGPoint(x: (CGFloat(x) + 0.5) / 2, y: (CGFloat(y) + 0.5) / 2)
        guard rightHalf ? point.x > disk.midX + 3 : point.x < disk.midX - 3 else { continue }
        let a = try color(first, at: point)
        let b = try color(second, at: point)
        let difference =
          abs(a.redComponent - b.redComponent)
          + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent)
        guard difference > 0.15 else { continue }
        weight += difference
        weightedX += point.x * difference
        weightedY += point.y * difference
      }
    }
    try #require(
      weight > 10, "The production marker did not move to the requested half of the wheel")
    return CGPoint(x: weightedX / weight, y: weightedY / weight)
  }

  @Test("Clicking the displayed marker preserves hue and strength at every wheel size")
  func markerRoundTrip() {
    let center = CGPoint(x: 70, y: 90)
    for radius in [20.0, 35.0, 60.0] {
      for hue in [0.0, 45.0, 90.0, 180.0, 270.0, 359.0] {
        for strength in [0.1, 0.5, 1.0] {
          let marker = ColorWheelGeometry.markerPosition(
            hue: hue, strength: strength, center: center, radius: radius)
          let value = ColorWheelGeometry.value(
            at: marker, center: center, radius: radius, currentHue: hue)
          #expect(abs(value.hue - hue) < 1e-9)
          #expect(abs(value.strength - strength) < 1e-9)
        }
      }
    }
  }

  @Test("The center clears strength while retaining the chosen hue")
  func centerRetainsHue() {
    let center = CGPoint(x: 40, y: 40)
    let value = ColorWheelGeometry.value(
      at: center, center: center, radius: 40, currentHue: 237)
    #expect(value.hue == 237)
    #expect(value.strength == 0)
  }

  @Test("Cardinal markers and pointer values use independent screen-coordinate expectations")
  func cardinalCoordinates() {
    let center = CGPoint(x: 70, y: 90)
    // A radius of 47 leaves 40 points of marker travel. Half strength must
    // therefore move 20 points, irrespective of the inverse implementation.
    let cases: [(Double, CGPoint)] = [
      (0, CGPoint(x: 90, y: 90)),
      (90, CGPoint(x: 70, y: 70)),
      (180, CGPoint(x: 50, y: 90)),
      (270, CGPoint(x: 70, y: 110)),
    ]
    for (hue, expectedPoint) in cases {
      let marker = ColorWheelGeometry.markerPosition(
        hue: hue, strength: 0.5, center: center, radius: 47)
      #expect(abs(marker.x - expectedPoint.x) < 1e-9)
      #expect(abs(marker.y - expectedPoint.y) < 1e-9)
      let value = ColorWheelGeometry.value(
        at: expectedPoint, center: center, radius: 47, currentHue: 237)
      #expect(abs(value.hue - hue) < 1e-9)
      #expect(abs(value.strength - 0.5) < 1e-9)
    }
  }

  @Test("Pointer travel saturates at the marker ring and stays bounded outside it")
  func strengthBounds() {
    let center = CGPoint(x: 40, y: 40)
    for x in [73.0, 80.0, 400.0] {
      let value = ColorWheelGeometry.value(
        at: CGPoint(x: x, y: 40), center: center, radius: 40, currentHue: 120)
      #expect(value.hue == 0)
      #expect(value.strength == 1)
    }
    let undersized = ColorWheelGeometry.value(
      at: .zero, center: center, radius: 5, currentHue: 120)
    #expect(undersized.hue == 120)
    #expect(undersized.strength == 0)
  }
}
