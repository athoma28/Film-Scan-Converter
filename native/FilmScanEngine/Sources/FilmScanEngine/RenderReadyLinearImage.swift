import Dispatch
import Foundation

/// An unclamped, scene-linear BGR image shared by inversion front-ends and
/// photographic adjustments. Bounds and gamut handling belong to the final
/// display or export transform, not this buffer.
public struct RenderReadyLinearImage: Equatable, Sendable {
  public static let statisticsSampleLimit = 65_536
  static let parallelPixelThreshold = 100_000

  public let width: Int
  public let height: Int
  public var pixels: [Double]

  public init(width: Int, height: Int, pixels: [Double]) {
    precondition(width >= 0 && height >= 0, "Image dimensions must be nonnegative")
    precondition(
      pixels.count == width * height * 3,
      "Render-ready linear images must contain three-channel BGR pixels"
    )
    self.width = width
    self.height = height
    self.pixels = pixels
  }

  public var pixelCount: Int { width * height }

  /// Slice 4: safe luminance-preserving global tone controls on the shared
  /// unclamped linear seam. Exposure, contrast, highlights, and shadows scale
  /// channels together; brightness adds a neutral working-space offset. The
  /// legacy integer gamma/shadows/highlights path is retained for compatibility
  /// fixtures; these semantic controls are the intended public API.
  public func applyingLinearToneAdjustments(
    _ parameters: PhotoAdjustmentParameters,
    referenceLuminance: Double = 0.18
  ) -> RenderReadyLinearImage {
    var copy = self
    copy.applyLinearToneAdjustments(parameters, referenceLuminance: referenceLuminance)
    return copy
  }

  /// In-place form used by full-resolution processing so an active tone
  /// adjustment does not allocate a second scene-linear frame. The arithmetic
  /// is identical to `applyingLinearToneAdjustments`; per-pixel ranges are
  /// independent, so images above the parallel threshold use bounded workers.
  public mutating func applyLinearToneAdjustments(
    _ parameters: PhotoAdjustmentParameters,
    referenceLuminance: Double = 0.18
  ) {
    if parameters.usesPhotographicTone {
      applyPhotographicTone(PhotographicTone.Prepared(parameters))
      return
    }
    let hasToneAdjustment =
      parameters.exposureEV != 0
      || parameters.brightness != 0
      || parameters.contrast != 0
      || parameters.highlights != 0
      || parameters.shadows != 0
    guard hasToneAdjustment else { return }

    let pivot = min(max(referenceLuminance, 1e-6), 16)
    let exposureGain = exp2(parameters.exposureEV)
    let brightnessOffset = parameters.brightness * pivot
    let contrastGamma = exp2(parameters.contrast)
    let contrastActive = parameters.contrast != 0
    let highlightsActive = parameters.highlights != 0
    let shadowsActive = parameters.shadows != 0
    let highlightsScale = parameters.highlights * 0.8
    let shadowsScale = parameters.shadows * 0.8

    let highlightStart = pivot * 2
    let highlightEnd = pivot * 6
    let shadowEnd = pivot * 2
    let minGain = 0.0005
    let luminanceWeights = LuminanceStandards.rec2020

    let pixelCount = self.pixelCount
    pixels.withUnsafeMutableBufferPointer { buffer in
      guard let baseAddress = buffer.baseAddress else { return }
      let sendable = SendableMutableBuffer(baseAddress)
      Self.forEachPixelInParallel(pixelCount: pixelCount) { pixelIndex in
        let base = pixelIndex * 3
        var b = sendable.baseAddress[base]
        var g = sendable.baseAddress[base + 1]
        var r = sendable.baseAddress[base + 2]

        b *= exposureGain
        g *= exposureGain
        r *= exposureGain

        b += brightnessOffset
        g += brightnessOffset
        r += brightnessOffset

        if contrastActive {
          let luminance =
            luminanceWeights.red * r
            + luminanceWeights.green * g
            + luminanceWeights.blue * b
          if luminance > 0 {
            let normalized = luminance / pivot
            let adjustedLuminance = Self.powClamped(normalized, contrastGamma) * pivot
            let scale = adjustedLuminance / luminance
            b *= scale
            g *= scale
            r *= scale
          }
        }

        if highlightsActive || shadowsActive {
          let luminance =
            luminanceWeights.red * r
            + luminanceWeights.green * g
            + luminanceWeights.blue * b
          if highlightsActive {
            let highlightWeight = ScalarMath.smoothstep(highlightStart, highlightEnd, luminance)
            let highlightGain = max(1 - highlightsScale * highlightWeight, minGain)
            b *= highlightGain
            g *= highlightGain
            r *= highlightGain
          }
          if shadowsActive {
            let shadowWeight = 1 - ScalarMath.smoothstep(0, shadowEnd, luminance)
            let shadowGain = max(1 + shadowsScale * shadowWeight, minGain)
            b *= shadowGain
            g *= shadowGain
            r *= shadowGain
          }
        }

        sendable.baseAddress[base] = b
        sendable.baseAddress[base + 1] = g
        sendable.baseAddress[base + 2] = r
      }
    }
  }

  /// The photographic renderer shares one preparation across all bounded bands.
  mutating func applyPhotographicTone(_ prepared: PhotographicTone.Prepared) {
    let count = pixelCount
    pixels.withUnsafeMutableBufferPointer { buffer in
      guard let address = buffer.baseAddress else { return }
      let output = SendableMutableBuffer(address)
      Self.forEachPixelInParallel(pixelCount: count) { index in
        let i = index * 3
        let value = prepared.apply(
          red: output.baseAddress[i + 2],
          green: output.baseAddress[i + 1], blue: output.baseAddress[i])
        output.baseAddress[i] = value.blue
        output.baseAddress[i + 1] = value.green
        output.baseAddress[i + 2] = value.red
      }
    }
  }

  private static func powClamped(_ base: Double, _ exponent: Double) -> Double {
    let clampedBase = min(max(base, 1e-12), 1e12)
    let result = pow(clampedBase, exponent)
    if !result.isFinite { return clampedBase >= 1 ? 1e12 : 1e-12 }
    return result
  }

  /// Runs an independent per-pixel body over the buffer. Pixel ranges are
  /// disjoint and each output element is written by exactly one worker, so the
  /// parallel path is byte-identical to the serial path. Images below the
  /// threshold stay serial so bounded interactive inputs do not pay dispatch
  /// overhead.
  private static func forEachPixelInParallel(
    pixelCount: Int,
    _ body: @Sendable (Int) -> Void
  ) {
    let workerCount = min(8, ProcessInfo.processInfo.activeProcessorCount)
    if pixelCount >= parallelPixelThreshold, workerCount > 1 {
      let pixelsPerWorker = (pixelCount + workerCount - 1) / workerCount
      DispatchQueue.concurrentPerform(iterations: workerCount) { worker in
        let start = worker * pixelsPerWorker
        let end = min(start + pixelsPerWorker, pixelCount)
        guard start < end else { return }
        for pixelIndex in start..<end {
          body(pixelIndex)
        }
      }
    } else {
      for pixelIndex in 0..<pixelCount {
        body(pixelIndex)
      }
    }
  }

  /// Applies the film-dye crossover correction before photographic tone and
  /// display rendering. The difference form is equivalent to a 3x3 matrix
  /// whose rows sum to one, which preserves neutral values exactly.
  public func applyingFilmDyeMixing(
    _ parameters: FilmDyeMixingParameters
  ) -> RenderReadyLinearImage {
    var adjusted = self
    adjusted.applyFilmDyeMixing(parameters)
    return adjusted
  }

  /// In-place form used by full-resolution processing so an active crossover
  /// correction does not allocate a second scene-linear frame.
  public mutating func applyFilmDyeMixing(
    _ parameters: FilmDyeMixingParameters
  ) {
    let mixing = parameters.clamped()
    guard !mixing.isNeutral else { return }

    let pixelCount = self.pixelCount
    pixels.withUnsafeMutableBufferPointer { buffer in
      guard let baseAddress = buffer.baseAddress else { return }
      let sendable = SendableMutableBuffer(baseAddress)
      Self.forEachPixelInParallel(pixelCount: pixelCount) { pixelIndex in
        let base = pixelIndex * 3
        let blue = sendable.baseAddress[base]
        let green = sendable.baseAddress[base + 1]
        let red = sendable.baseAddress[base + 2]

        sendable.baseAddress[base] =
          blue
          + mixing.blueFromRed * (red - blue)
          + mixing.blueFromGreen * (green - blue)
        sendable.baseAddress[base + 1] =
          green
          + mixing.greenFromRed * (red - green)
          + mixing.greenFromBlue * (blue - green)
        sendable.baseAddress[base + 2] =
          red
          + mixing.redFromGreen * (green - red)
          + mixing.redFromBlue * (blue - red)
      }
    }
  }

  /// Applies the Slice 3 color operators in a linear Rec.2020 opponent model.
  /// Luminance is held constant; chroma changes are attenuated in highlights
  /// and near the gamut boundary, then reduced toward the neutral axis when
  /// needed. The exact-neutral fast path preserves unclamped values bit-for-bit.
  public func applyingProtectedColorAdjustments(
    _ parameters: PhotoAdjustmentParameters
  ) -> RenderReadyLinearImage {
    var copy = self
    copy.applyProtectedColorAdjustments(parameters)
    return copy
  }

  /// In-place form used by full-resolution processing so an active protected
  /// color adjustment does not allocate a second scene-linear frame. The
  /// arithmetic is identical to `applyingProtectedColorAdjustments`.
  public mutating func applyProtectedColorAdjustments(
    _ parameters: PhotoAdjustmentParameters
  ) {
    guard parameters.hasColorAdjustment else { return }
    applyProtectedColorAdjustments(ProtectedColorAdjustment.Prepared(parameters))
  }

  mutating func applyProtectedColorAdjustments(_ prepared: ProtectedColorAdjustment.Prepared) {
    let pixelCount = self.pixelCount
    pixels.withUnsafeMutableBufferPointer { buffer in
      guard let baseAddress = buffer.baseAddress else { return }
      let sendable = SendableMutableBuffer(baseAddress)
      Self.forEachPixelInParallel(pixelCount: pixelCount) { pixelIndex in
        let base = pixelIndex * 3
        let output = prepared.apply(
          blue: sendable.baseAddress[base],
          green: sendable.baseAddress[base + 1],
          red: sendable.baseAddress[base + 2]
        )
        sendable.baseAddress[base] = output.blue
        sendable.baseAddress[base + 1] = output.green
        sendable.baseAddress[base + 2] = output.red
      }
    }
  }

  public func statistics(
    maximumSampleCount: Int = 65_536
  ) -> RenderReadyImageStatistics {
    Self.sampleStatistics(pixelCount: pixelCount, maximumSampleCount: maximumSampleCount) { index in
      let base = index * 3
      return (pixels[base], pixels[base + 1], pixels[base + 2])
    }
  }

  /// Read and convert only the pixels used by the bounded statistics sample.
  /// Sharing the sampler preserves identical ranks and clipping rules for
  /// scene-linear buffers and normalized display-code diagnostics.
  static func sampleStatistics(
    pixelCount: Int,
    maximumSampleCount: Int,
    pixelAt: (Int) -> (blue: Double, green: Double, red: Double)
  ) -> RenderReadyImageStatistics {
    precondition(maximumSampleCount > 0, "Maximum sample count must be positive")
    guard pixelCount > 0 else { return .empty }

    let sampleCount = min(pixelCount, maximumSampleCount, Self.statisticsSampleLimit)
    var luminances: [Double] = []
    var logLuminances: [Double] = []
    luminances.reserveCapacity(sampleCount)
    logLuminances.reserveCapacity(sampleCount)

    var lowClips = [Int](repeating: 0, count: 3)
    var highClips = [Int](repeating: 0, count: 3)
    let logFloor = exp2(-24.0)
    let statisticsBound = exp2(24.0)
    let luminanceWeights = LuminanceStandards.rec2020

    for sampleIndex in 0..<sampleCount {
      let pixelIndex: Int
      if sampleCount == 1 {
        pixelIndex = pixelCount / 2
      } else {
        pixelIndex = sampleIndex * (pixelCount - 1) / (sampleCount - 1)
      }
      let pixel = pixelAt(pixelIndex)
      let blue = ScalarMath.finiteClamped(pixel.blue, bound: statisticsBound)
      let green = ScalarMath.finiteClamped(pixel.green, bound: statisticsBound)
      let red = ScalarMath.finiteClamped(pixel.red, bound: statisticsBound)
      if blue <= 0 { lowClips[0] += 1 }
      if green <= 0 { lowClips[1] += 1 }
      if red <= 0 { lowClips[2] += 1 }
      if blue >= 1 { highClips[0] += 1 }
      if green >= 1 { highClips[1] += 1 }
      if red >= 1 { highClips[2] += 1 }

      // ITU-R BT.2020 linear-light luminance, with the buffer stored as BGR.
      let luminance =
        luminanceWeights.blue * blue
        + luminanceWeights.green * green
        + luminanceWeights.red * red
      luminances.append(luminance)
      logLuminances.append(log2(max(luminance, logFloor)))
    }

    luminances.sort()
    logLuminances.sort()
    let linear = PercentileTriplet(
      p01: ScalarMath.percentile(inSorted: luminances, fraction: 0.01),
      p50: ScalarMath.percentile(inSorted: luminances, fraction: 0.50),
      p99: ScalarMath.percentile(inSorted: luminances, fraction: 0.99)
    )
    let logarithmic = PercentileTriplet(
      p01: ScalarMath.percentile(inSorted: logLuminances, fraction: 0.01),
      p50: ScalarMath.percentile(inSorted: logLuminances, fraction: 0.50),
      p99: ScalarMath.percentile(inSorted: logLuminances, fraction: 0.99)
    )
    let logRange = logarithmic.p99 - logarithmic.p01
    let normalizedMidtone =
      logRange > 0
      ? min(max((logarithmic.p50 - logarithmic.p01) / logRange, 0), 1)
      : 0.5
    let divisor = Double(sampleCount)

    return RenderReadyImageStatistics(
      totalPixelCount: pixelCount,
      sampleCount: sampleCount,
      linearLuminance: linear,
      logLuminance: logarithmic,
      lowClippingRatios: BGRChannelValues(
        blue: Double(lowClips[0]) / divisor,
        green: Double(lowClips[1]) / divisor,
        red: Double(lowClips[2]) / divisor
      ),
      highClippingRatios: BGRChannelValues(
        blue: Double(highClips[0]) / divisor,
        green: Double(highClips[1]) / divisor,
        red: Double(highClips[2]) / divisor
      ),
      normalizedToneReferences: NormalizedToneReferences(
        shadow: 0,
        midtone: normalizedMidtone,
        highlight: 1
      )
    )
  }

}

public enum ProtectedColorAdjustment {
  public static let blueLuminance = LuminanceStandards.rec2020.blue
  public static let greenLuminance = LuminanceStandards.rec2020.green
  public static let redLuminance = LuminanceStandards.rec2020.red
  /// Relative opponent-chroma shift at full temperature or tint. Mid-gray
  /// samples need about this magnitude before a white-balance move is obvious.
  public static let opponentShiftScale = 0.375

  /// Immutable settings for the CPU loop. Pixel-dependent protection and gamut
  /// arithmetic retain the scalar reference's order.
  struct Prepared: Sendable {
    private let finiteBound = exp2(24.0)
    private let recoveryAmount: Double
    private let boundaryTolerance: Double
    private let saturationFactor: Double
    private let vibrance: Double
    private let blueShift: Double
    private let greenShift: Double
    private let redShift: Double
    private let displayShift: (red: Double, green: Double, blue: Double)?

    init(_ parameters: PhotoAdjustmentParameters) {
      recoveryAmount = parameters.warmHueRecovery ?? 0
      boundaryTolerance = parameters.usesPhotographicTone ? 1e-6 : 0
      saturationFactor = exp2(min(max(parameters.saturation, -1), 1))
      vibrance = min(max(parameters.vibrance, -1), 1)
      let temperature = min(max(parameters.temperatureShiftMired / 100, -1), 1)
      let tint = min(max(parameters.tint, -1), 1)
      let temperatureGreen =
        -(ProtectedColorAdjustment.redLuminance - ProtectedColorAdjustment.blueLuminance)
        / ProtectedColorAdjustment.greenLuminance
      let tintGreen =
        -(ProtectedColorAdjustment.redLuminance + ProtectedColorAdjustment.blueLuminance)
        / ProtectedColorAdjustment.greenLuminance
      blueShift = -temperature + tint
      greenShift = temperature * temperatureGreen + tint * tintGreen
      redShift = temperature + tint
      displayShift =
        parameters.usesPhotographicTone && (temperature != 0 || tint != 0)
        ? FilmNegativeProcessing.linearRec2020ToSRGB(
          red: redShift, green: greenShift, blue: blueShift)
        : nil
    }

    func apply(blue: Double, green: Double, red: Double)
      -> (blue: Double, green: Double, red: Double)
    {
      let recovered = WarmHueRecovery.apply(
        blue: ScalarMath.finiteClamped(blue, bound: finiteBound),
        green: ScalarMath.finiteClamped(green, bound: finiteBound),
        red: ScalarMath.finiteClamped(red, bound: finiteBound),
        amount: recoveryAmount,
        boundaryTolerance: boundaryTolerance)
      let b = recovered.blue
      let g = recovered.green
      let r = recovered.red
      let luminance =
        ProtectedColorAdjustment.blueLuminance * b + ProtectedColorAdjustment.greenLuminance * g
        + ProtectedColorAdjustment.redLuminance * r
      guard luminance > 0 else { return (b, g, r) }

      let neutralB = luminance
      let neutralG = luminance
      let neutralR = luminance
      var chromaB = b - neutralB
      var chromaG = g - neutralG
      var chromaR = r - neutralR

      let maximum = max(b, g, r)
      let minimum = min(b, g, r)
      let saturationMetric = min(max((maximum - minimum) / max(abs(maximum), 1e-9), 0), 1)
      let gamutRiskProtection = 1 - 0.75 * ScalarMath.smoothstep(0.75, 1, saturationMetric)
      let highlightProtection = 1 - 0.85 * ScalarMath.smoothstep(0.75, 1.5, luminance)

      let protectedSaturationFactor =
        1
        + (saturationFactor - 1) * gamutRiskProtection * highlightProtection

      let vibranceFactor: Double
      if vibrance >= 0 {
        let selectivity = pow(1 - saturationMetric, 2)
        vibranceFactor = 1 + vibrance * selectivity * gamutRiskProtection * highlightProtection
      } else {
        vibranceFactor = 1 + vibrance * highlightProtection
      }
      let chromaFactor = max(protectedSaturationFactor * vibranceFactor, 0)
      chromaB *= chromaFactor
      chromaG *= chromaFactor
      chromaR *= chromaFactor

      var shiftMagnitude =
        ProtectedColorAdjustment.opponentShiftScale * luminance * highlightProtection
      if let displayShift {
        shiftMagnitude = ProtectedColorAdjustment.protectedWhiteBalanceMagnitude(
          shiftMagnitude, displayShift: displayShift,
          red: neutralR + chromaR, green: neutralG + chromaG, blue: neutralB + chromaB)
      }
      chromaB += blueShift * shiftMagnitude
      chromaG += greenShift * shiftMagnitude
      chromaR += redShift * shiftMagnitude

      let desired = (
        blue: neutralB + chromaB,
        green: neutralG + chromaG,
        red: neutralR + chromaR
      )
      let ceiling = max(1, luminance * 1.5)
      guard !ProtectedColorAdjustment.isInGamut(desired, ceiling: ceiling) else { return desired }

      // The neutral point is guaranteed to be in gamut. Each channel therefore
      // contributes one linear upper bound on movement toward the desired
      // chroma. Taking the minimum is equivalent to the former 24-step binary
      // search, without serial per-pixel iteration on either CPU or GPU.
      var amount = 1.0
      if chromaB < 0 {
        amount = min(amount, luminance / -chromaB)
      } else if chromaB > 0 {
        amount = min(amount, (ceiling - luminance) / chromaB)
      }
      if chromaG < 0 {
        amount = min(amount, luminance / -chromaG)
      } else if chromaG > 0 {
        amount = min(amount, (ceiling - luminance) / chromaG)
      }
      if chromaR < 0 {
        amount = min(amount, luminance / -chromaR)
      } else if chromaR > 0 {
        amount = min(amount, (ceiling - luminance) / chromaR)
      }
      amount = min(max(amount, 0), 1)
      return (
        neutralB + chromaB * amount,
        neutralG + chromaG * amount,
        neutralR + chromaR * amount
      )
    }
  }

  public static func apply(
    blue: Double,
    green: Double,
    red: Double,
    parameters: PhotoAdjustmentParameters
  ) -> (blue: Double, green: Double, red: Double) {
    let finiteBound = exp2(24.0)
    let recovered = WarmHueRecovery.apply(
      blue: ScalarMath.finiteClamped(blue, bound: finiteBound),
      green: ScalarMath.finiteClamped(green, bound: finiteBound),
      red: ScalarMath.finiteClamped(red, bound: finiteBound),
      amount: parameters.warmHueRecovery ?? 0,
      boundaryTolerance: parameters.usesPhotographicTone ? 1e-6 : 0)
    let b = recovered.blue
    let g = recovered.green
    let r = recovered.red
    let luminance = blueLuminance * b + greenLuminance * g + redLuminance * r
    guard luminance > 0 else { return (b, g, r) }

    let neutralB = luminance
    let neutralG = luminance
    let neutralR = luminance
    var chromaB = b - neutralB
    var chromaG = g - neutralG
    var chromaR = r - neutralR

    let maximum = max(b, g, r)
    let minimum = min(b, g, r)
    let saturationMetric = min(max((maximum - minimum) / max(abs(maximum), 1e-9), 0), 1)
    let gamutRiskProtection = 1 - 0.75 * ScalarMath.smoothstep(0.75, 1, saturationMetric)
    let highlightProtection = 1 - 0.85 * ScalarMath.smoothstep(0.75, 1.5, luminance)

    let saturation = min(max(parameters.saturation, -1), 1)
    let saturationFactor = exp2(saturation)
    let protectedSaturationFactor =
      1
      + (saturationFactor - 1) * gamutRiskProtection * highlightProtection

    let vibrance = min(max(parameters.vibrance, -1), 1)
    let vibranceFactor: Double
    if vibrance >= 0 {
      let selectivity = pow(1 - saturationMetric, 2)
      vibranceFactor = 1 + vibrance * selectivity * gamutRiskProtection * highlightProtection
    } else {
      vibranceFactor = 1 + vibrance * highlightProtection
    }
    let chromaFactor = max(protectedSaturationFactor * vibranceFactor, 0)
    chromaB *= chromaFactor
    chromaG *= chromaFactor
    chromaR *= chromaFactor

    let temperature = min(max(parameters.temperatureShiftMired / 100, -1), 1)
    let tint = min(max(parameters.tint, -1), 1)
    var shiftMagnitude = opponentShiftScale * luminance * highlightProtection
    // Both axes have zero Rec.2020 luminance. Positive temperature is warm;
    // positive tint moves from green toward magenta.
    let temperatureGreen = -(redLuminance - blueLuminance) / greenLuminance
    let tintGreen = -(redLuminance + blueLuminance) / greenLuminance
    if parameters.usesPhotographicTone && (temperature != 0 || tint != 0) {
      let direction = FilmNegativeProcessing.linearRec2020ToSRGB(
        red: temperature + tint, green: temperature * temperatureGreen + tint * tintGreen,
        blue: -temperature + tint)
      shiftMagnitude = protectedWhiteBalanceMagnitude(
        shiftMagnitude, displayShift: direction,
        red: neutralR + chromaR, green: neutralG + chromaG, blue: neutralB + chromaB)
    }
    chromaB += (-temperature + tint) * shiftMagnitude
    chromaG += (temperature * temperatureGreen + tint * tintGreen) * shiftMagnitude
    chromaR += (temperature + tint) * shiftMagnitude

    let desired = (
      blue: neutralB + chromaB,
      green: neutralG + chromaG,
      red: neutralR + chromaR
    )
    let ceiling = max(1, luminance * 1.5)
    guard !isInGamut(desired, ceiling: ceiling) else { return desired }

    // The neutral point is guaranteed to be in gamut. Each channel therefore
    // contributes one linear upper bound on movement toward the desired
    // chroma. Taking the minimum is equivalent to the former 24-step binary
    // search, without serial per-pixel iteration on either CPU or GPU.
    var amount = 1.0
    if chromaB < 0 {
      amount = min(amount, luminance / -chromaB)
    } else if chromaB > 0 {
      amount = min(amount, (ceiling - luminance) / chromaB)
    }
    if chromaG < 0 {
      amount = min(amount, luminance / -chromaG)
    } else if chromaG > 0 {
      amount = min(amount, (ceiling - luminance) / chromaG)
    }
    if chromaR < 0 {
      amount = min(amount, luminance / -chromaR)
    } else if chromaR > 0 {
      amount = min(amount, (ceiling - luminance) / chromaR)
    }
    amount = min(max(amount, 0), 1)
    return (
      neutralB + chromaB * amount,
      neutralG + chromaG * amount,
      neutralR + chromaR * amount
    )
  }

  /// A Rec.2020 opponent shift can push linear sRGB below zero even when all
  /// working channels are positive. The negative sRGB encoding then drives
  /// display luma to black. Ease only the requested shift into the available
  /// shadow headroom, preserving its direction, luminance, and over-white values.
  private static func protectedWhiteBalanceMagnitude(
    _ requested: Double, displayShift: (red: Double, green: Double, blue: Double),
    red: Double, green: Double, blue: Double
  ) -> Double {
    let rgb = FilmNegativeProcessing.linearRec2020ToSRGB(red: red, green: green, blue: blue)
    var limit = Double.infinity
    if displayShift.red < 0 { limit = min(limit, rgb.red / -displayShift.red) }
    if displayShift.green < 0 { limit = min(limit, rgb.green / -displayShift.green) }
    if displayShift.blue < 0 { limit = min(limit, rgb.blue / -displayShift.blue) }
    guard limit > 0 else { return 0 }
    let knee = limit * 0.9
    guard requested > knee else { return requested }
    let excess = requested - knee
    let margin = limit - knee
    return knee + margin * (excess / (excess + margin))
  }

  private static func isInGamut(
    _ value: (blue: Double, green: Double, red: Double),
    ceiling: Double
  ) -> Bool {
    value.blue >= 0 && value.green >= 0 && value.red >= 0
      && value.blue <= ceiling && value.green <= ceiling && value.red <= ceiling
  }
}

public struct PercentileTriplet: Equatable, Sendable {
  public let p01: Double
  public let p50: Double
  public let p99: Double

  public init(p01: Double, p50: Double, p99: Double) {
    self.p01 = p01
    self.p50 = p50
    self.p99 = p99
  }
}

public struct NormalizedToneReferences: Equatable, Sendable {
  public let shadow: Double
  public let midtone: Double
  public let highlight: Double

  public init(shadow: Double, midtone: Double, highlight: Double) {
    self.shadow = shadow
    self.midtone = midtone
    self.highlight = highlight
  }
}

public struct RenderReadyImageStatistics: Equatable, Sendable {
  public let totalPixelCount: Int
  public let sampleCount: Int
  public let linearLuminance: PercentileTriplet
  public let logLuminance: PercentileTriplet
  public let lowClippingRatios: BGRChannelValues
  public let highClippingRatios: BGRChannelValues
  public let normalizedToneReferences: NormalizedToneReferences

  public init(
    totalPixelCount: Int,
    sampleCount: Int,
    linearLuminance: PercentileTriplet,
    logLuminance: PercentileTriplet,
    lowClippingRatios: BGRChannelValues,
    highClippingRatios: BGRChannelValues,
    normalizedToneReferences: NormalizedToneReferences
  ) {
    self.totalPixelCount = totalPixelCount
    self.sampleCount = sampleCount
    self.linearLuminance = linearLuminance
    self.logLuminance = logLuminance
    self.lowClippingRatios = lowClippingRatios
    self.highClippingRatios = highClippingRatios
    self.normalizedToneReferences = normalizedToneReferences
  }

  public static let empty = RenderReadyImageStatistics(
    totalPixelCount: 0,
    sampleCount: 0,
    linearLuminance: PercentileTriplet(p01: 0, p50: 0, p99: 0),
    logLuminance: PercentileTriplet(p01: 0, p50: 0, p99: 0),
    lowClippingRatios: BGRChannelValues(blue: 0, green: 0, red: 0),
    highClippingRatios: BGRChannelValues(blue: 0, green: 0, red: 0),
    normalizedToneReferences: NormalizedToneReferences(shadow: 0, midtone: 0.5, highlight: 1)
  )
}
