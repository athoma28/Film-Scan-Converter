import Dispatch
import Foundation

public struct UInt16Image: Equatable, Sendable {
  public let width: Int
  public let height: Int
  public let channels: Int
  public private(set) var pixels: [UInt16]

  public init(width: Int, height: Int, channels: Int, pixels: [UInt16]) {
    precondition(width > 0 && height > 0, "Image dimensions must be positive")
    precondition(channels > 0, "An image must have at least one channel")
    precondition(
      pixels.count == width * height * channels,
      "Pixel count does not match image dimensions"
    )
    self.width = width
    self.height = height
    self.channels = channels
    self.pixels = pixels
  }

  /// Channel-wise complement, used for cheap negative sidebar previews.
  public func inverted() -> UInt16Image {
    UInt16Image(
      width: width,
      height: height,
      channels: channels,
      pixels: pixels.map { UInt16.max &- $0 }
    )
  }

  mutating func neutralizeInvertedZeroLight(from source: UInt16Image, threshold: UInt16) {
    precondition(
      width == source.width && height == source.height,
      "Black-mask source must match the output image dimensions"
    )
    let srcChannels = source.channels
    let dstChannels = channels
    for pixelIndex in 0..<(width * height) {
      let srcBase = pixelIndex * srcChannels
      var sourceMaximum: UInt16 = 0
      for channel in 0..<srcChannels {
        sourceMaximum = max(sourceMaximum, source.pixels[srcBase + channel])
      }
      if sourceMaximum <= threshold {
        let dstBase = pixelIndex * dstChannels
        for channel in 0..<dstChannels {
          pixels[dstBase + channel] = 65535
        }
      }
    }
  }

  public func rotated(quarterTurns: Int, flipHorizontally: Bool = false) -> UInt16Image {
    let normalizedTurns = ((quarterTurns % 4) + 4) % 4
    // Horizontal mirroring is in the rotated output's coordinate space. Fold
    // that coordinate into the source mapping to avoid a second image copy.
    switch (normalizedTurns, flipHorizontally) {
    case (0, false):
      return self
    case (0, true):
      return remapped(width: width, height: height) { x, y in
        (width - 1 - x, y)
      }
    case (1, false):
      return remapped(width: height, height: width) { x, y in
        (y, height - 1 - x)
      }
    case (1, true):
      return remapped(width: height, height: width) { x, y in
        (y, x)
      }
    case (2, false):
      return remapped(width: width, height: height) { x, y in
        (width - 1 - x, height - 1 - y)
      }
    case (2, true):
      return remapped(width: width, height: height) { x, y in
        (x, height - 1 - y)
      }
    case (3, false):
      return remapped(width: height, height: width) { x, y in
        (width - 1 - y, x)
      }
    default:
      return remapped(width: height, height: width) { x, y in
        (width - 1 - y, height - 1 - x)
      }
    }
  }

  public func addingFrame(percent: Int, aspectRatio: AspectRatio? = nil) -> UInt16Image {
    if percent == 0 && aspectRatio == nil {
      return self
    }

    let frameSize = max(1, Int(Double(min(width, height) * percent) / 100.0))
    var top = frameSize
    var bottom = frameSize
    var left = frameSize
    var right = frameSize
    if let aspectRatio {
      // Match the ratio decision and truncation of padding the framed image,
      // but copy the source directly into the final white canvas.
      let framedWidth = width + frameSize + frameSize
      let framedHeight = height + frameSize + frameSize
      let targetRatio = Double(aspectRatio.width) / Double(aspectRatio.height)
      let currentRatio = Double(framedWidth) / Double(framedHeight)
      if currentRatio > targetRatio {
        let newHeight = Int(Double(framedWidth) / targetRatio)
        let total = newHeight - framedHeight
        top += total / 2
        bottom += total - total / 2
      } else {
        let newWidth = Int(Double(framedHeight) * targetRatio)
        let total = newWidth - framedWidth
        left += total / 2
        right += total - total / 2
      }
    }
    return padded(top: top, bottom: bottom, left: left, right: right)
  }

  public func resizedToFit(maxDimension: Int) -> UInt16Image {
    precondition(maxDimension > 0, "Maximum dimension must be positive")
    let largestDimension = max(width, height)
    guard largestDimension > maxDimension else {
      return self
    }

    let scale = Double(maxDimension) / Double(largestDimension)
    let outputWidth = max(1, Int((Double(width) * scale).rounded()))
    let outputHeight = max(1, Int((Double(height) * scale).rounded()))
    return nearestNeighbourResized(width: outputWidth, height: outputHeight)
  }

  public func resized(width outputWidth: Int, height outputHeight: Int) -> UInt16Image {
    precondition(outputWidth > 0 && outputHeight > 0, "Output dimensions must be positive")
    guard outputWidth != width || outputHeight != height else {
      return self
    }
    return nearestNeighbourResized(width: outputWidth, height: outputHeight)
  }

  /// Nearest-neighbour sampling at `min(size - 1, index * size / outputSize)`.
  /// A source column depends only on the output column, so the offsets are
  /// computed once and every output row copies from a single source row.
  private func nearestNeighbourResized(width outputWidth: Int, height outputHeight: Int)
    -> UInt16Image
  {
    let channels = self.channels
    let sourceWidth = width
    let sourceHeight = height
    let columnOffsets = (0..<outputWidth).map {
      min(sourceWidth - 1, $0 * sourceWidth / outputWidth) * channels
    }
    let count = outputWidth * outputHeight * channels
    let output = [UInt16](unsafeUninitializedCapacity: count) { result, initialized in
      pixels.withUnsafeBufferPointer { source in
        guard let sourceAddress = source.baseAddress, let resultAddress = result.baseAddress
        else {
          initialized = 0
          return
        }
        var destination = resultAddress
        for y in 0..<outputHeight {
          let sourceRow =
            sourceAddress + min(sourceHeight - 1, y * sourceHeight / outputHeight) * sourceWidth
            * channels
          if channels == 3 {
            for offset in columnOffsets {
              destination[0] = sourceRow[offset]
              destination[1] = sourceRow[offset + 1]
              destination[2] = sourceRow[offset + 2]
              destination += 3
            }
          } else {
            for offset in columnOffsets {
              for channel in 0..<channels {
                destination[channel] = sourceRow[offset + channel]
              }
              destination += channels
            }
          }
        }
        initialized = count
      }
    }
    return UInt16Image(width: outputWidth, height: outputHeight, channels: channels, pixels: output)
  }

  private func remapped(
    width outputWidth: Int,
    height outputHeight: Int,
    sourceCoordinate: (_ x: Int, _ y: Int) -> (x: Int, y: Int)
  ) -> UInt16Image {
    var output = [UInt16](repeating: 0, count: outputWidth * outputHeight * channels)
    for y in 0..<outputHeight {
      for x in 0..<outputWidth {
        let source = sourceCoordinate(x, y)
        let sourceStart = (source.y * width + source.x) * channels
        let outputStart = (y * outputWidth + x) * channels
        for channel in 0..<channels {
          output[outputStart + channel] = pixels[sourceStart + channel]
        }
      }
    }
    return UInt16Image(width: outputWidth, height: outputHeight, channels: channels, pixels: output)
  }

  private func padded(top: Int, bottom: Int, left: Int, right: Int) -> UInt16Image {
    let outputWidth = width + left + right
    let outputHeight = height + top + bottom
    var output = [UInt16](repeating: .max, count: outputWidth * outputHeight * channels)

    for y in 0..<height {
      let sourceStart = y * width * channels
      let outputStart = ((y + top) * outputWidth + left) * channels
      output.replaceSubrange(
        outputStart..<(outputStart + width * channels),
        with: pixels[sourceStart..<(sourceStart + width * channels)]
      )
    }
    return UInt16Image(width: outputWidth, height: outputHeight, channels: channels, pixels: output)
  }

  package func rgba16Data() -> Data? {
    guard channels == 1 || channels == 3 else {
      return nil
    }

    let pixelCount = width * height
    var data = Data(count: pixelCount * 8)
    let singleChannel = channels == 1
    data.withUnsafeMutableBytes { (rbp: UnsafeMutableRawBufferPointer) in
      guard let baseAddress = rbp.baseAddress?.assumingMemoryBound(to: UInt16.self) else {
        return
      }
      let output = SendableMutableBuffer(baseAddress)
      let workerCount = exportPackingWorkerCount(pixelCount: pixelCount)
      let pixelsPerWorker = (pixelCount + workerCount - 1) / workerCount
      DispatchQueue.concurrentPerform(iterations: workerCount) { worker in
        let start = worker * pixelsPerWorker
        let end = min(start + pixelsPerWorker, pixelCount)
        guard start < end else { return }
        if singleChannel {
          for pixelIndex in start..<end {
            let v = pixels[pixelIndex]
            let destination = pixelIndex * 4
            output.baseAddress[destination] = v
            output.baseAddress[destination + 1] = v
            output.baseAddress[destination + 2] = v
            output.baseAddress[destination + 3] = .max
          }
        } else {
          for pixelIndex in start..<end {
            let source = pixelIndex * 3
            let destination = pixelIndex * 4
            output.baseAddress[destination] = pixels[source + 2]
            output.baseAddress[destination + 1] = pixels[source + 1]
            output.baseAddress[destination + 2] = pixels[source]
            output.baseAddress[destination + 3] = .max
          }
        }
      }
    }
    return data
  }

  package func rgb8Data() -> Data? {
    guard channels == 1 || channels == 3 else {
      return nil
    }

    let pixelCount = width * height
    var data = Data(count: pixelCount * 3)
    let singleChannel = channels == 1
    data.withUnsafeMutableBytes { (rbp: UnsafeMutableRawBufferPointer) in
      guard let baseAddress = rbp.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
        return
      }
      let output = SendableMutableBuffer(baseAddress)
      let workerCount = exportPackingWorkerCount(pixelCount: pixelCount)
      let pixelsPerWorker = (pixelCount + workerCount - 1) / workerCount
      DispatchQueue.concurrentPerform(iterations: workerCount) { worker in
        let start = worker * pixelsPerWorker
        let end = min(start + pixelsPerWorker, pixelCount)
        guard start < end else { return }
        if singleChannel {
          for pixelIndex in start..<end {
            let value = UInt8(truncatingIfNeeded: pixels[pixelIndex] >> 8)
            let destination = pixelIndex * 3
            output.baseAddress[destination] = value
            output.baseAddress[destination + 1] = value
            output.baseAddress[destination + 2] = value
          }
        } else {
          for pixelIndex in start..<end {
            let source = pixelIndex * 3
            let destination = source
            output.baseAddress[destination] = UInt8(truncatingIfNeeded: pixels[source + 2] >> 8)
            output.baseAddress[destination + 1] = UInt8(truncatingIfNeeded: pixels[source + 1] >> 8)
            output.baseAddress[destination + 2] = UInt8(truncatingIfNeeded: pixels[source] >> 8)
          }
        }
      }
    }
    return data
  }

  package func rgb16Data() -> Data? {
    guard channels == 1 || channels == 3 else {
      return nil
    }

    let pixelCount = width * height
    var data = Data(count: pixelCount * 6)
    let singleChannel = channels == 1
    data.withUnsafeMutableBytes { (rbp: UnsafeMutableRawBufferPointer) in
      guard let baseAddress = rbp.baseAddress?.assumingMemoryBound(to: UInt16.self) else {
        return
      }
      let output = SendableMutableBuffer(baseAddress)
      let workerCount = exportPackingWorkerCount(pixelCount: pixelCount)
      let pixelsPerWorker = (pixelCount + workerCount - 1) / workerCount
      DispatchQueue.concurrentPerform(iterations: workerCount) { worker in
        let start = worker * pixelsPerWorker
        let end = min(start + pixelsPerWorker, pixelCount)
        guard start < end else { return }
        if singleChannel {
          for pixelIndex in start..<end {
            let value = pixels[pixelIndex]
            let destination = pixelIndex * 3
            output.baseAddress[destination] = value
            output.baseAddress[destination + 1] = value
            output.baseAddress[destination + 2] = value
          }
        } else {
          for pixelIndex in start..<end {
            let source = pixelIndex * 3
            let destination = source
            output.baseAddress[destination] = pixels[source + 2]
            output.baseAddress[destination + 1] = pixels[source + 1]
            output.baseAddress[destination + 2] = pixels[source]
          }
        }
      }
    }
    return data
  }

  func rgba8Data() -> Data? {
    guard channels == 1 || channels == 3 else {
      return nil
    }

    let pixelCount = width * height
    var data = Data(count: pixelCount * 4)
    let singleChannel = channels == 1
    data.withUnsafeMutableBytes { (rbp: UnsafeMutableRawBufferPointer) in
      let buf = rbp.bindMemory(to: UInt8.self)
      pixels.withUnsafeBufferPointer { src in
        if singleChannel {
          var di = 0
          for i in 0..<pixelCount {
            let v = UInt8(truncatingIfNeeded: src[i] >> 8)
            buf[di] = v
            buf[di + 1] = v
            buf[di + 2] = v
            buf[di + 3] = 255
            di += 4
          }
        } else {
          var si = 0
          var di = 0
          for _ in 0..<pixelCount {
            buf[di] = UInt8(truncatingIfNeeded: src[si + 2] >> 8)
            buf[di + 1] = UInt8(truncatingIfNeeded: src[si + 1] >> 8)
            buf[di + 2] = UInt8(truncatingIfNeeded: src[si] >> 8)
            buf[di + 3] = 255
            si += 3
            di += 4
          }
        }
      }
    }
    return data
  }

  private func exportPackingWorkerCount(pixelCount: Int) -> Int {
    guard pixelCount >= 100_000 else { return 1 }
    return max(1, min(8, ProcessInfo.processInfo.activeProcessorCount))
  }
}
