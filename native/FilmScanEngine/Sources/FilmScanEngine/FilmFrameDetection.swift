import Foundation

/// Detects the exposed picture area in an uncorrected scan.
public enum FilmFrameDetection {
  public struct Result: Sendable {
    public let threshold: UInt16Image
    public let rect: RotatedRect
    public let perspectiveCrop: PerspectiveCrop?
  }

  public static func detect(
    in source: UInt16Image,
    darkThreshold: Int,
    lightThreshold: Int,
    maxDimension: Int = 2000
  ) -> Result? {
    guard source.channels == 3, maxDimension > 0, darkThreshold < lightThreshold else { return nil }
    let image = source.resizedToFit(maxDimension: min(maxDimension, 768))
    let threshold = image.getThreshold(darkThreshold: darkThreshold, lightThreshold: lightThreshold)
    guard !Task.isCancelled else { return nil }

    // Adjusted thresholds explicitly select the brightness-mask workflow.
    if darkThreshold == 25, lightThreshold == 100,
      let corners = pictureCorners(in: image),
      let rect = inscribedRect(corners: corners, width: image.width, height: image.height)
    {
      return Result(
        threshold: threshold, rect: rect,
        perspectiveCrop: perspectiveCrop(corners: corners, width: image.width, height: image.height)
      )
    }

    guard !Task.isCancelled,
      let result = ContourDetection.findOptimalCrop(threshold: threshold),
      (0.12...0.96).contains(result.rect.width * result.rect.height),
      result.rect.width * Double(image.width) > 12,
      result.rect.height * Double(image.height) > 12
    else { return nil }
    return Result(threshold: threshold, rect: result.rect, perspectiveCrop: nil)
  }

  // Coordinates are measured inward from a scan edge, with the tangent increasing
  // left to right or top to bottom. Each depth is measured at the scan midpoint.
  private struct Edge {
    var depth: Double
    var slope: Double
    let score: Double
  }

  private struct Side {
    let outer: Edge?
    let inner: Edge?
    let normalSpan: Double
  }

  private static func pictureCorners(in image: UInt16Image) -> [SIMD2<Double>]? {
    guard min(image.width, image.height) >= 64 else { return nil }
    let luminance: [Float] = (0..<(image.width * image.height)).map { pixel in
      let start = pixel * 3
      let blue = Float(image.pixels[start])
      let green = Float(image.pixels[start + 1])
      let red = Float(image.pixels[start + 2])
      return (0.114 * blue + 0.587 * green + 0.299 * red) / 257
    }
    let top = findEdges(luminance, width: image.width, height: image.height, horizontal: true)
    let right = findEdges(
      luminance, width: image.width, height: image.height, horizontal: false, reversed: true)
    let bottom = findEdges(
      luminance, width: image.width, height: image.height, horizontal: true, reversed: true)
    let left = findEdges(luminance, width: image.width, height: image.height, horizontal: false)
    guard !Task.isCancelled else { return nil }

    let outerWidth = left.normalSpan - (left.outer?.depth ?? 0) - (right.outer?.depth ?? 0)
    let outerHeight = top.normalSpan - (top.outer?.depth ?? 0) - (bottom.outer?.depth ?? 0)
    guard
      let (topEdge, bottomEdge) = pictureEdges(
        top, bottom, alongLongSide: outerWidth >= outerHeight),
      let (leftEdge, rightEdge) = pictureEdges(left, right, alongLongSide: outerHeight > outerWidth)
    else { return nil }

    let cx = left.normalSpan / 2
    let cy = top.normalSpan / 2
    // Intersect independently fitted lines. Measurements are moved one proxy
    // pixel inward so interpolation at the boundary excludes holder and rebate.
    func intersect(_ horizontal: Edge, _ vertical: Edge, bottom: Bool, right: Bool)
      -> SIMD2<Double>
    {
      let dy = bottom ? -1.0 : 1.0
      let dx = right ? -1.0 : 1.0
      let my = dy * horizontal.slope
      let mx = dx * vertical.slope
      let by = dy * (horizontal.depth + 1 - cy)
      let bx = dx * (vertical.depth + 1 - cx)
      let y = (by + my * bx) / (1 - my * mx)
      return SIMD2(cx + bx + mx * y, cy + y)
    }
    let corners = [
      intersect(topEdge, leftEdge, bottom: false, right: false),
      intersect(topEdge, rightEdge, bottom: false, right: true),
      intersect(bottomEdge, rightEdge, bottom: true, right: true),
      intersect(bottomEdge, leftEdge, bottom: true, right: false),
    ]
    guard
      corners.allSatisfy({
        (0...left.normalSpan).contains($0.x) && (0...top.normalSpan).contains($0.y)
      }),
      min(corners[1].x - corners[0].x, corners[2].x - corners[3].x) > left.normalSpan * 0.40,
      min(corners[3].y - corners[0].y, corners[2].y - corners[1].y) > top.normalSpan * 0.40
    else { return nil }
    return corners
  }

  private static func findEdges(
    _ luminance: [Float], width: Int, height: Int,
    horizontal: Bool, reversed: Bool = false
  ) -> Side {
    let count = 45
    let normalSpan = (horizontal ? height : width) - 1
    let tangentSpan = (horizontal ? width : height) - 1
    let center = Double(tangentSpan) / 2
    let tracks: [Int] = (0..<count).map { index in
      let fraction = Double(index) / Double(count - 1)
      let position = Double(tangentSpan) * (0.18 + 0.64 * fraction)
      return Int(position.rounded())
    }
    let offsets = tracks.map { Double($0) - center }
    let stride = normalSpan + 1
    let maxDepth = Int(Double(normalSpan) * 0.32)
    var gradients = [Float](repeating: 0, count: count * stride)
    var darkOutside = [Bool](repeating: false, count: count * stride)
    for (track, tangent) in tracks.enumerated() {
      let values = (0...normalSpan).map { depth in
        let normal = reversed ? normalSpan - depth : depth
        return horizontal
          ? luminance[normal * width + tangent] : luminance[tangent * width + normal]
      }
      for depth in 2..<(normalSpan - 1) {
        let inside = (values[depth + 1] + values[depth + 2]) * 0.5
        let outside = (values[depth - 1] + values[depth - 2]) * 0.5
        let index = track * stride + depth
        gradients[index] = inside - outside
        // A holder or mask is markedly darker than illuminated film. This
        // excludes ordinary positive transitions within the picture.
        darkOutside[index] = outside < max(5, min(38, inside * 0.55))
      }
    }

    var outer: Edge?
    var innerByDepth = [Edge?](repeating: nil, count: maxDepth + 1)
    // Vote for long, similarly signed steps across many independent scan
    // tracks. Capped contrast and per-third support reject isolated holes,
    // block edges in the scene, and a few very bright tracks.
    for slopeStep in -32...32 {
      if Task.isCancelled { break }
      let slope = Double(slopeStep) * 0.01
      let shifts = offsets.map { Int(($0 * slope).rounded()) }
      let start = max(2, 2 - (shifts.min() ?? 0))
      let end = min(maxDepth, normalSpan - 2 - (shifts.max() ?? 0))
      guard start <= end else { continue }
      for depth in start...end {
        var outerScore: Float = 0
        var innerScore: Float = 0
        var outerCount = SIMD3<Int32>(repeating: 0)
        var innerCount = SIMD3<Int32>(repeating: 0)
        for track in 0..<count {
          let index = track * stride + depth + shifts[track]
          let gradient = gradients[index]
          let third = track / (count / 3)
          if gradient >= 3, darkOutside[index] {
            outerScore += min(gradient, 16) + min(gradient, 100) * 0.03
            outerCount[third] += 1
          } else if gradient <= -3 {
            innerScore += min(-gradient, 16) + min(-gradient, 100) * 0.03
            innerCount[third] += 1
          }
        }
        let distancePenalty = 1.5 * Double(depth) / Double(maxDepth)
        func score(_ countByThird: SIMD3<Int32>, contrast: Float) -> Double? {
          let support = countByThird.x + countByThird.y + countByThird.z
          guard support >= 26, min(countByThird.x, countByThird.y, countByThird.z) >= 6 else {
            return nil
          }
          return (Double(contrast) + 4 * Double(support)) / Double(count) - distancePenalty
        }
        if let value = score(outerCount, contrast: outerScore), value > outer?.score ?? 0 {
          outer = Edge(depth: Double(depth), slope: slope, score: value)
        }
        if let value = score(innerCount, contrast: innerScore),
          value > innerByDepth[depth]?.score ?? 0
        {
          innerByDepth[depth] = Edge(depth: Double(depth), slope: slope, score: value)
        }
      }
    }

    let outerEdge = outer.map(refineOuter)
    let innerEdge = innerByDepth.compactMap { $0 }.filter { edge in
      guard let outerEdge else { return edge.depth <= Double(normalSpan) * 0.18 }
      let separation = edge.depth - outerEdge.depth
      let slopeDelta = abs(edge.slope - outerEdge.slope)
      return separation >= 2.5 + slopeDelta * center * 0.64
        && separation <= Double(normalSpan) * 0.17
    }.max { $0.score < $1.score }

    return Side(
      outer: outerEdge,
      inner: innerEdge.map { refine($0, polarity: -1) },
      normalSpan: Double(normalSpan))

    func refineOuter(_ edge: Edge) -> Edge { refine(edge, polarity: 1) }

    func refine(_ edge: Edge, polarity: Float) -> Edge {
      // Refine subpixel depth and slope from contrast centroids on the same
      // tracks. Keep only local support close to the winning line.
      var xSum = 0.0
      var ySum = 0.0
      var xxSum = 0.0
      var xySum = 0.0
      var support = 0.0
      for (track, offset) in offsets.enumerated() {
        let expected = Int((edge.depth + edge.slope * offset).rounded())
        let start = max(2, expected - 2)
        let end = min(normalSpan - 2, expected + 2)
        guard start <= end else { continue }
        var weightedDepth = 0.0
        var weight = 0.0
        for depth in start...end {
          let gradient = gradients[track * stride + depth] * polarity
          let response = Double(max(gradient - 3, 0))
          weightedDepth += Double(depth) * response
          weight += response
        }
        guard weight > 0 else { continue }
        let depth = weightedDepth / weight
        xSum += offset
        ySum += depth
        xxSum += offset * offset
        xySum += offset * depth
        support += 1
      }
      let divisor = support * xxSum - xSum * xSum
      guard divisor > 0 else { return edge }
      let slope = (support * xySum - xSum * ySum) / divisor
      return Edge(depth: (ySum - slope * xSum) / support, slope: slope, score: edge.score)
    }
  }

  private static func pictureEdges(_ first: Side, _ second: Side, alongLongSide: Bool)
    -> (Edge, Edge)?
  {
    // Sprocket rebates run along the long sides. At the short ends the
    // separation between holder and exposed frame is much narrower.
    let maxRebate = first.normalSpan * (alongLongSide ? 0.18 : 0.055)
    func inner(_ side: Side) -> Edge? {
      guard let edge = side.inner,
        edge.depth - (side.outer?.depth ?? 0) <= maxRebate
      else { return nil }
      return edge
    }
    let firstInner = inner(first)
    let secondInner = inner(second)
    if let firstInner, let secondInner {
      return (firstInner, secondInner)
    }
    if !alongLongSide, let near = firstInner ?? first.outer, let far = secondInner ?? second.outer {
      return (near, far)
    }
    if let firstOuter = first.outer, let secondOuter = second.outer {
      return (firstOuter, secondOuter)
    }
    return nil
  }

  private static func longEdgeFirst(_ corners: [SIMD2<Double>]) -> [SIMD2<Double>] {
    let horizontal = distance(corners[0], corners[1]) + distance(corners[3], corners[2])
    let vertical = distance(corners[0], corners[3]) + distance(corners[1], corners[2])
    return horizontal >= vertical ? corners : [corners[1], corners[2], corners[3], corners[0]]
  }

  private static func inscribedRect(corners: [SIMD2<Double>], width: Int, height: Int)
    -> RotatedRect?
  {
    let points = longEdgeFirst(corners)
    let direction = (points[1] - points[0]) + (points[2] - points[3])
    let length = hypot(direction.x, direction.y)
    guard length > 0 else { return nil }
    let tangent = direction / length
    let normal = SIMD2(-tangent.y, tangent.x)
    let x = points.map { $0.x * tangent.x + $0.y * tangent.y }
    let y = points.map { $0.x * normal.x + $0.y * normal.y }
    let left = max(x[0], x[3])
    let right = min(x[1], x[2])
    let top = max(y[0], y[1])
    let bottom = min(y[2], y[3])
    guard right > left, bottom > top else { return nil }
    let center = (left + right) / 2 * tangent + (top + bottom) / 2 * normal
    return ContourDetection.normalizeToUnit(
      RotatedRect(
        centerX: center.x, centerY: center.y, width: right - left, height: bottom - top,
        angle: atan2(tangent.y, tangent.x) * 180 / .pi),
      imageWidth: width, imageHeight: height)
  }

  private static func perspectiveCrop(corners: [SIMD2<Double>], width: Int, height: Int)
    -> PerspectiveCrop?
  {
    let points = longEdgeFirst(corners)
    let top = points[1] - points[0]
    let bottom = points[2] - points[3]
    let left = points[3] - points[0]
    let right = points[2] - points[1]
    func angleDelta(_ first: SIMD2<Double>, _ second: SIMD2<Double>) -> Double {
      abs(atan2(first.x * second.y - first.y * second.x, first.x * second.x + first.y * second.y))
    }
    let parallelError = max(angleDelta(top, bottom), angleDelta(left, right))
    let orthogonalError = abs(angleDelta(top + bottom, left + right) - .pi / 2)
    // A small deviation is expected from slight film curl or pixel sampling.
    // Require roughly two degrees of geometric evidence to activate the warp.
    guard max(parallelError, orthogonalError) >= 0.035 else { return nil }
    let normalized = points.map {
      PerspectiveCrop.Point(x: $0.x / Double(width - 1), y: $0.y / Double(height - 1))
    }
    let crop = PerspectiveCrop(
      topLeft: normalized[0], topRight: normalized[1],
      bottomRight: normalized[2], bottomLeft: normalized[3])
    return crop.isValid ? crop : nil
  }

  private static func distance(_ first: SIMD2<Double>, _ second: SIMD2<Double>) -> Double {
    hypot(first.x - second.x, first.y - second.y)
  }
}
