import CoreGraphics
import FilmScanEngine
import Foundation

/// Packs the bounded, single-channel dust mask directly into its display bitmap.
/// Brush refreshes need neither an intermediate normalized UInt16 image nor the
/// candidate count that detection uses for its status message.
enum DustMaskPreview {
  static func makeImage(mask: UInt16Image, parameters: ProcessingParameters) -> CGImage? {
    guard mask.channels == 1, !Task.isCancelled else { return nil }
    let croppedMask =
      parameters.perspectiveCrop.flatMap {
        PerspectiveTransform.crop(
          mask, perspectiveCrop: $0, borderPercent: parameters.borderCrop)
      } ?? parameters.cropRect.flatMap {
        PerspectiveTransform.crop(
          mask, normalizedRect: $0, coordinateSpace: parameters.cropRectCoordinateSpace,
          borderPercent: parameters.borderCrop)
      } ?? mask
    let orientedMask = croppedMask.rotated(
      quarterTurns: parameters.rotation, flipHorizontally: parameters.flip)
    let straightenedMask = PerspectiveTransform.rotate(
      orientedMask, clockwiseDegrees: -parameters.straightenAngle)
    let finalMask =
      parameters.manualCrop.flatMap {
        PerspectiveTransform.crop(straightenedMask, canvasRect: $0)
      } ?? straightenedMask
    guard !Task.isCancelled else { return nil }

    var data = Data(count: finalMask.width * finalMask.height * 4)
    data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
      let destination = bytes.bindMemory(to: UInt8.self)
      finalMask.pixels.withUnsafeBufferPointer { source in
        for index in source.indices {
          let value: UInt8 = source[index] == 0 ? 0 : 255
          let offset = index * 4
          destination[offset] = value
          destination[offset + 1] = value
          destination[offset + 2] = value
          destination[offset + 3] = 255
        }
      }
    }
    guard !Task.isCancelled, let provider = CGDataProvider(data: data as CFData) else { return nil }
    return CGImage(
      width: finalMask.width, height: finalMask.height, bitsPerComponent: 8, bitsPerPixel: 32,
      bytesPerRow: finalMask.width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }
}
