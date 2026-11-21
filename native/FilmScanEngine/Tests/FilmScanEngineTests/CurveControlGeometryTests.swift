import CoreGraphics
import FilmScanEngine
import Testing

@testable import FilmScanConverterMac

@Suite("Curve editor point geometry")
struct CurveControlGeometryTests {
  private let points = [
    CurvePoint(input: 0, output: 0),
    CurvePoint(input: 0.5, output: 0.6),
    CurvePoint(input: 1, output: 1),
  ]

  @Test("Adding points rejects duplicate and crowded input columns even at different outputs")
  func insertionSpacing() throws {
    for input in [0.0, 0.002, 0.499, 0.5, 0.501, 0.998, 1.0] {
      #expect(
        CurveControlGeometry.inserting(.init(input: input, output: 0.2), into: points) == nil)
    }
    let inserted = try #require(
      CurveControlGeometry.inserting(.init(input: 0.25, output: 0.4), into: points))
    #expect(inserted.map(\.input) == [0, 0.25, 0.5, 1])
    #expect(inserted.map(\.output) == [0, 0.4, 0.6, 1])
    #expect(FilmProcessing.curveOutput(at: 0.25, controlPoints: inserted) == 0.4)
  }

  @Test("Dragging preserves the initial grab offset and converts screen travel to curve values")
  func dragTranslation() {
    let point = CurvePoint(input: 0.4, output: 0.7)
    let size = CGSize(width: 200, height: 200)
    #expect(CurveControlGeometry.draggedPoint(from: point, translation: .zero, size: size) == point)
    let moved = CurveControlGeometry.draggedPoint(
      from: point, translation: CGSize(width: 20, height: 40), size: size)
    #expect(abs(moved.input - 0.5) < 1e-12)
    #expect(abs(moved.output - 0.5) < 1e-12)
    let bounded = CurveControlGeometry.draggedPoint(
      from: point, translation: CGSize(width: -200, height: -200), size: size)
    #expect(bounded == CurvePoint(input: 0, output: 1))
    #expect(
      CurveControlGeometry.draggedPoint(from: point, translation: .zero, size: .zero) == point)
  }

  @Test("Endpoint inputs stay fixed and interior input edits retain a full code of separation")
  func inputBounds() {
    #expect(CurveControlGeometry.inputRange(at: 0, in: points) == 0...0)
    #expect(CurveControlGeometry.inputRange(at: 2, in: points) == 1...1)
    let range = CurveControlGeometry.inputRange(at: 1, in: points)
    #expect(range.lowerBound == 1.0 / 255)
    #expect(range.upperBound == 1 - 1.0 / 255)
  }

  @Test("Tightly packed imported points preserve their input instead of crossing a neighbor")
  func crowdedImportedPoints() {
    let crowded = [
      CurvePoint(input: 0, output: 0),
      CurvePoint(input: 0.499, output: 0.4),
      CurvePoint(input: 0.5, output: 0.6),
      CurvePoint(input: 0.501, output: 0.8),
      CurvePoint(input: 1, output: 1),
    ]
    #expect(CurveControlGeometry.inputRange(at: 2, in: crowded) == 0.5...0.5)
  }
}
