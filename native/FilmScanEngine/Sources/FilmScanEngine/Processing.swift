import Dispatch
import Foundation

/// Hands out each correction band index exactly once, in increasing order.
final class CorrectionBandCursor: @unchecked Sendable {
  private let lock = NSLock()
  private let count: Int
  private var next = 0

  init(count: Int) {
    self.count = count
  }

  func claim() -> Int? {
    lock.lock()
    defer { lock.unlock() }
    guard next < count else { return nil }
    next += 1
    return next - 1
  }
}

public enum FilmProcessing {
  static let correctionParallelPixelThreshold = 100_000

  public static func correctedPreview(
    image: UInt16Image,
    parameters: ProcessingParameters,
    flatField: UInt16Image? = nil
  ) -> UInt16Image {
    if parameters.photoAdjustments.usesPhotographicTone {
      return correctedPhotographicPreview(
        image: image, parameters: parameters, flatField: flatField)
    }
    if parameters.densityPipelineEnabled,
      parameters.densityBaseDensity != nil,
      parameters.filmType == .colourNegative
        || parameters.filmType == .blackAndWhiteNegative,
      parameters.filmNegativeParams.rendering == .powerLaw
    {
      return correctedPreviewDensity(
        image: image,
        parameters: parameters,
        flatField: flatField
      )
    }
    return correctedPreviewPowerLaw(image: image, parameters: parameters)
  }

  static func correctedPreviewPowerLaw(
    image: UInt16Image,
    parameters: ProcessingParameters,
    useNaturalMonochromeLookup: Bool = true,
    preparedGeometry: UInt16Image? = nil,
    densityAnalysis: DensityPrintAnalysis? = nil
  ) -> UInt16Image {
    var working = preparedGeometry ?? prepareGeometry(image: image, parameters: parameters)
    let sensorSource = working
    guard parameters.filmType != .cropOnly else {
      return working
    }

    // Geometry must run on scan values before compiling/applying point operations.
    if useNaturalMonochromeLookup,
      NaturalMonochromeLookupCache.shouldUse(image: working, parameters: parameters)
    {
      return NaturalMonochromeLookupCache.shared.apply(image: working, parameters: parameters)
    }

    var usedLinearColorSeam = false
    var usedLinearToneSeam = false
    if parameters.filmType == .blackAndWhiteNegative {
      if parameters.filmNegativeParams.enabled {
        switch parameters.filmNegativeParams.rendering {
        case .calibratedMonochrome:
          working = FilmNegativeProcessing.applyCalibratedMonochromeInversion(
            image: working,
            params: parameters.filmNegativeParams
          )
          if parameters.photoAdjustments.hasToneAdjustment {
            working = applySemanticLinearAdjustmentsToDisplayImage(
              working,
              parameters: parameters.photoAdjustments
            )
            usedLinearToneSeam = true
          }
        case .powerLaw, .calibratedColor, .densityPrint:
          if parameters.photoAdjustments.hasToneAdjustment {
            working = adjustedPowerLaw(image: working, parameters: parameters, applyColor: false)
            usedLinearToneSeam = true
          } else {
            working = FilmNegativeProcessing.applyFusedPowerLawInversion(
              image: working, params: parameters.filmNegativeParams
            )
          }
          working = grayscale(working, inverted: false)
        }
      } else {
        working = grayscale(working, inverted: true)
      }
    } else if parameters.filmType == .colourNegative {
      if parameters.filmNegativeParams.enabled {
        let needsDyeMixing = !parameters.filmDyeMixing.isNeutral
        let needsLinearSeam =
          needsDyeMixing
          || parameters.photoAdjustments.hasColorAdjustment
          || parameters.photoAdjustments.hasToneAdjustment
        switch parameters.filmNegativeParams.rendering {
        case .calibratedColor:
          working = FilmNegativeProcessing.applyCalibratedColorInversion(
            image: working,
            params: parameters.filmNegativeParams
          )
          if needsLinearSeam {
            working = applySemanticLinearAdjustmentsToDisplayImage(
              working,
              parameters: parameters.photoAdjustments,
              dyeMixing: needsDyeMixing ? parameters.filmDyeMixing : nil,
              applyColorAdjustments: parameters.photoAdjustments.hasColorAdjustment
            )
            usedLinearToneSeam = parameters.photoAdjustments.hasToneAdjustment
            usedLinearColorSeam = parameters.photoAdjustments.hasColorAdjustment
          }
        case .densityPrint:
          if let densityAnalysis {
            working = DensityPrintProcessing.apply(image: working, analysis: densityAnalysis)
          } else {
            let analysis = DensityPrintProcessing.analyze(
              image: working,
              profile: DensityPrintProcessing.resolvedProfile(from: parameters.filmNegativeParams),
              paper: DensityPrintProcessing.resolvedPaper(for: parameters))
            working = DensityPrintProcessing.apply(image: working, analysis: analysis)
          }
          if needsLinearSeam {
            working = applySemanticLinearAdjustmentsToDisplayImage(
              working,
              parameters: parameters.photoAdjustments,
              dyeMixing: needsDyeMixing ? parameters.filmDyeMixing : nil,
              applyColorAdjustments: parameters.photoAdjustments.hasColorAdjustment
            )
            usedLinearToneSeam = parameters.photoAdjustments.hasToneAdjustment
            usedLinearColorSeam = parameters.photoAdjustments.hasColorAdjustment
          }
        case .powerLaw, .calibratedMonochrome:
          if needsLinearSeam {
            working = adjustedPowerLaw(image: working, parameters: parameters, applyColor: true)
            usedLinearToneSeam = parameters.photoAdjustments.hasToneAdjustment
            usedLinearColorSeam = parameters.photoAdjustments.hasColorAdjustment
          } else {
            working = FilmNegativeProcessing.applyFusedPowerLawInversion(
              image: working, params: parameters.filmNegativeParams
            )
          }
        }
      } else {
        working = inverted(working)
        let needsDyeMixing = !parameters.filmDyeMixing.isNeutral
        if needsDyeMixing || parameters.photoAdjustments.hasToneAdjustment {
          working = applySemanticLinearAdjustmentsToDisplayImage(
            working,
            parameters: parameters.photoAdjustments,
            dyeMixing: needsDyeMixing ? parameters.filmDyeMixing : nil
          )
          usedLinearToneSeam = parameters.photoAdjustments.hasToneAdjustment
        }
      }
    }

    working = applyDisplayPointAdjustments(
      image: working,
      parameters: parameters,
      usedLinearColorSeam: usedLinearColorSeam,
      usedLinearToneSeam: usedLinearToneSeam
    )
    preserveSensorBlack(source: sensorSource, output: &working, parameters: parameters)
    return working
  }

  static func prepareGeometry(
    image: UInt16Image, parameters: ProcessingParameters, sourceRepairs: Bool = true
  ) -> UInt16Image {
    let source =
      sourceRepairs ? DustRepair.apply(to: image, strokes: parameters.dustRepairs) : image
    let cropped = applyAutomaticCrop(to: source, parameters: parameters)
    var working = cropped.rotated(
      quarterTurns: parameters.rotation,
      flipHorizontally: parameters.flip
    )
    working = PerspectiveTransform.rotate(
      working, clockwiseDegrees: -parameters.straightenAngle)
    working =
      parameters.manualCrop.flatMap {
        PerspectiveTransform.crop(working, canvasRect: $0)
      } ?? working
    return working
  }

  /// Shared by ordinary rendering and the exact Natural B&W table compiler.
  /// This stage has no geometry, inversion, or source-dependent zero-light mask.
  static func applyDisplayPointAdjustments(
    image: UInt16Image,
    parameters: ProcessingParameters,
    usedLinearColorSeam: Bool = false,
    usedLinearToneSeam: Bool = false
  ) -> UInt16Image {
    var working = image
    var usedLinearToneSeam = usedLinearToneSeam
    if parameters.photoAdjustments.hasToneAdjustment && !usedLinearToneSeam {
      working = applySemanticLinearAdjustmentsToDisplayImage(
        working,
        parameters: parameters.photoAdjustments
      )
      usedLinearToneSeam = true
    }

    let adjustWhiteBalance =
      parameters.filmType.supportsColorCorrections && working.channels == 3 && !usedLinearColorSeam
      && (parameters.temperature != 0 || parameters.tint != 0)
    let adjustExposure =
      !usedLinearToneSeam
      && (parameters.gamma != 0 || parameters.shadows != 0 || parameters.highlights != 0)
    let adjustCurves =
      parameters.curveEnabled
      || (working.channels == 3 && parameters.filmType.supportsColorCorrections
        && (parameters.redCurveEnabled || parameters.greenCurveEnabled
          || parameters.blueCurveEnabled))
    let adjustColorWheels =
      parameters.filmType.supportsColorCorrections && working.channels == 3
      && (!parameters.highlightWheel.isNeutral
        || !parameters.midtoneWheel.isNeutral || !parameters.shadowWheel.isNeutral)
    let adjustSaturation =
      parameters.filmType.supportsColorCorrections && working.channels == 3 && !usedLinearColorSeam
      && parameters.saturation != 100
    guard
      adjustWhiteBalance || adjustExposure || adjustCurves || adjustColorWheels
        || adjustSaturation
    else {
      return working
    }

    let pixelCount = working.width * working.height
    let channels = working.channels

    if channels == 1 {
      let values =
        adjustExposure
        ? exposure(
          image: working.pixels.map(Double.init),
          gamma: parameters.gamma,
          shadows: parameters.shadows,
          highlights: parameters.highlights
        )
        : working.pixels.map(Double.init)
      let overallLUT =
        parameters.curveEnabled
        ? buildCurveLUT(controlPoints: parameters.curveControlPoints) : nil
      let output = UInt16Image(
        width: working.width,
        height: working.height,
        channels: channels,
        pixels: values.map {
          let encoded = UInt16(min(max($0, 0), 65535))
          return overallLUT?[Int(encoded)] ?? encoded
        }
      )
      return output
    }

    precondition(channels == 3, "Correction processing requires 1- or 3-channel images")

    let needsCurves = adjustCurves
    let needsColorWheels = adjustColorWheels
    let needsSaturation = adjustSaturation

    let wbB: Float
    let wbG: Float
    let wbR: Float
    if adjustWhiteBalance {
      let tempF = Float(parameters.temperature)
      let tintF = Float(parameters.tint)
      let mult: Float = 200.0
      wbB = 1.0 - tempF / mult + tintF / mult / 2.0
      wbG = 1.0 - tintF / mult
      wbR = 1.0 + tempF / mult + tintF / mult / 2.0
    } else {
      wbB = 1
      wbG = 1
      wbR = 1
    }

    let gammaExponent = adjustExposure ? pow(2.0, -Float(parameters.gamma) / 100.0) : 1
    let shadowsCoeff: Float =
      adjustExposure && parameters.shadows != 0
      ? 4.15e-5 * pow(Float(parameters.shadows), 2) + 0.02185 * Float(parameters.shadows) : 0
    let highlightsCoeff: Float =
      adjustExposure && parameters.highlights != 0
      ? -4.15e-5 * pow(Float(parameters.highlights), 2) + 0.02185 * Float(parameters.highlights) : 0
    let hasExposure = adjustExposure

    let overallLUT =
      parameters.curveEnabled
      ? buildCurveLUT(controlPoints: parameters.curveControlPoints) : nil
    let redLUT =
      parameters.filmType.supportsColorCorrections && parameters.redCurveEnabled
      ? buildCurveLUT(controlPoints: parameters.redCurveControlPoints) : nil
    let greenLUT =
      parameters.filmType.supportsColorCorrections && parameters.greenCurveEnabled
      ? buildCurveLUT(controlPoints: parameters.greenCurveControlPoints) : nil
    let blueLUT =
      parameters.filmType.supportsColorCorrections && parameters.blueCurveEnabled
      ? buildCurveLUT(controlPoints: parameters.blueCurveControlPoints) : nil

    let satFactor = needsSaturation ? Float(parameters.saturation) / 100.0 : 1

    let highlightWheel = parameters.highlightWheel
    let midtoneWheel = parameters.midtoneWheel
    let shadowWheel = parameters.shadowWheel
    let hwPush = Self.wheelRGB(highlightWheel)
    let mwPush = Self.wheelRGB(midtoneWheel)
    let swPush = Self.wheelRGB(shadowWheel)
    let hwActive = !highlightWheel.isNeutral
    let mwActive = !midtoneWheel.isNeutral
    let swActive = !shadowWheel.isNeutral

    var outputPixels = [UInt16](repeating: 0, count: pixelCount * channels)
    let inputPixels = working.pixels

    @Sendable func processPixel(
      _ i: Int,
      output: UnsafeMutablePointer<UInt16>
    ) {
      let base = i * channels
      var b = Float(inputPixels[base])
      var g = Float(inputPixels[base + 1])
      var r = Float(inputPixels[base + 2])

      // White balance
      b *= wbB
      g *= wbG
      r *= wbR

      // Exposure
      if hasExposure {
        var bNorm = min(max(b, 0), 65535) / 65535
        var gNorm = min(max(g, 0), 65535) / 65535
        var rNorm = min(max(r, 0), 65535) / 65535

        if parameters.gamma != 0 {
          bNorm = pow(bNorm, gammaExponent)
          gNorm = pow(gNorm, gammaExponent)
          rNorm = pow(rNorm, gammaExponent)
        }
        if parameters.shadows != 0 {
          let bDelta = min(bNorm - 0.75, 0)
          bNorm = bNorm + shadowsCoeff * bDelta * bDelta * bNorm
          let gDelta = min(gNorm - 0.75, 0)
          gNorm = gNorm + shadowsCoeff * gDelta * gDelta * gNorm
          let rDelta = min(rNorm - 0.75, 0)
          rNorm = rNorm + shadowsCoeff * rDelta * rDelta * rNorm
        }
        if parameters.highlights != 0 {
          let bDelta = max(bNorm - 0.25, 0)
          bNorm = bNorm + highlightsCoeff * bDelta * bDelta * (1 - bNorm)
          let gDelta = max(gNorm - 0.25, 0)
          gNorm = gNorm + highlightsCoeff * gDelta * gDelta * (1 - gNorm)
          let rDelta = max(rNorm - 0.25, 0)
          rNorm = rNorm + highlightsCoeff * rDelta * rDelta * (1 - rNorm)
        }

        b = bNorm * 65535
        g = gNorm * 65535
        r = rNorm * 65535
      }

      // Curves
      if needsCurves {
        let bIdx = UInt16(min(max(b, 0), 65535))
        let gIdx = UInt16(min(max(g, 0), 65535))
        let rIdx = UInt16(min(max(r, 0), 65535))
        r = Float(redLUT?[Int(rIdx)] ?? overallLUT?[Int(rIdx)] ?? rIdx)
        g = Float(greenLUT?[Int(gIdx)] ?? overallLUT?[Int(gIdx)] ?? gIdx)
        b = Float(blueLUT?[Int(bIdx)] ?? overallLUT?[Int(bIdx)] ?? bIdx)
      }

      // Color wheels
      if needsColorWheels {
        let bNorm = min(max(b, 0), 65535) / 65535.0
        let gNorm = min(max(g, 0), 65535) / 65535.0
        let rNorm = min(max(r, 0), 65535) / 65535.0
        let lum: Float = 0.299 * rNorm + 0.587 * gNorm + 0.114 * bNorm
        let lumD = Double(lum)

        let hlMask = highlightMask(lumD)
        let mtMask = midtoneMask(lumD)
        let shMask = shadowMask(lumD)

        let hwR = hwActive && hlMask > 0 ? Float(Double(rNorm) * (1.0 + hwPush.r * hlMask)) : rNorm
        let hwG = hwActive && hlMask > 0 ? Float(Double(gNorm) * (1.0 + hwPush.g * hlMask)) : gNorm
        let hwB = hwActive && hlMask > 0 ? Float(Double(bNorm) * (1.0 + hwPush.b * hlMask)) : bNorm

        let mwR = mwActive && mtMask > 0 ? Float(Double(hwR) * (1.0 + mwPush.r * mtMask)) : hwR
        let mwG = mwActive && mtMask > 0 ? Float(Double(hwG) * (1.0 + mwPush.g * mtMask)) : hwG
        let mwB = mwActive && mtMask > 0 ? Float(Double(hwB) * (1.0 + mwPush.b * mtMask)) : hwB

        let swR = swActive && shMask > 0 ? Float(Double(mwR) * (1.0 + swPush.r * shMask)) : mwR
        let swG = swActive && shMask > 0 ? Float(Double(mwG) * (1.0 + swPush.g * shMask)) : mwG
        let swB = swActive && shMask > 0 ? Float(Double(mwB) * (1.0 + swPush.b * shMask)) : mwB

        let newLum: Float = 0.299 * swR + 0.587 * swG + 0.114 * swB
        let lumRatio = lum / max(newLum, 1e-9)

        r = min(max(swR * lumRatio, 0), 1) * 65535.0
        g = min(max(swG * lumRatio, 0), 1) * 65535.0
        b = min(max(swB * lumRatio, 0), 1) * 65535.0
      }

      // Saturation
      if needsSaturation {
        let bNorm = min(max(b, 0), 65535) / 65535.0
        let gNorm = min(max(g, 0), 65535) / 65535.0
        let rNorm = min(max(r, 0), 65535) / 65535.0
        var (h, s, v) = rgbToHsvFloat32(r: rNorm, g: gNorm, b: bNorm)
        s = min(max(s * satFactor, 0), 1)
        let (r2, g2, b2) = ColorConversion.hsvToRGB(
          hue: h,
          saturation: s,
          value: v
        )
        b = b2 * 65535.0
        g = g2 * 65535.0
        r = r2 * 65535.0
      }

      output[base] = UInt16(min(max(b, 0), 65535))
      output[base + 1] = UInt16(min(max(g, 0), 65535))
      output[base + 2] = UInt16(min(max(r, 0), 65535))
    }

    processCorrectionPixels(
      &outputPixels,
      pixelCount: pixelCount,
      processPixel: processPixel)

    let output = UInt16Image(
      width: working.width,
      height: working.height,
      channels: working.channels,
      pixels: outputPixels
    )
    return output
  }

  public static func correctedPreviewDensity(
    image: UInt16Image,
    parameters: ProcessingParameters,
    flatField: UInt16Image? = nil
  ) -> UInt16Image {
    let repairedImage = DustRepair.apply(to: image, strokes: parameters.dustRepairs)
    let croppedImage = applyAutomaticCrop(to: repairedImage, parameters: parameters)
    let sourceFlatField = flatField.flatMap { field in
      field.channels == image.channels
        ? field.resized(width: image.width, height: image.height)
        : nil
    }
    let croppedFlatField = sourceFlatField.map {
      applyAutomaticCrop(to: $0, parameters: parameters)
    }
    var working = croppedImage.rotated(
      quarterTurns: parameters.rotation,
      flipHorizontally: parameters.flip
    )
    var orientedFlatField = croppedFlatField?.rotated(
      quarterTurns: parameters.rotation,
      flipHorizontally: parameters.flip
    )
    working = PerspectiveTransform.rotate(
      working, clockwiseDegrees: -parameters.straightenAngle)
    orientedFlatField = orientedFlatField.map {
      PerspectiveTransform.rotate($0, clockwiseDegrees: -parameters.straightenAngle)
    }
    if let manualCrop = parameters.manualCrop {
      working = PerspectiveTransform.crop(working, canvasRect: manualCrop) ?? working
      orientedFlatField = orientedFlatField.flatMap {
        PerspectiveTransform.crop($0, canvasRect: manualCrop)
      }
    }
    guard parameters.filmType != .cropOnly else {
      return working
    }

    guard parameters.densityPipelineEnabled,
      let baseDensity = parameters.densityBaseDensity,
      working.channels == 3
    else {
      return working
    }

    let ff = orientedFlatField ?? Self.unityFlatField(for: working)
    var renderReady = FilmNegativeProcessing.densityToRenderReadyLinear(
      image: working,
      flatField: ff,
      baseDensity: baseDensity,
      densityCorrection: parameters.densityCorrection,
      c41Profile: parameters.densityC41Profile
    )
    if parameters.filmType == .colourNegative, !parameters.filmDyeMixing.isNeutral {
      renderReady.applyFilmDyeMixing(parameters.filmDyeMixing)
    }
    if parameters.photoAdjustments.hasToneAdjustment {
      renderReady.applyLinearToneAdjustments(
        parameters.photoAdjustments,
        referenceLuminance: 1
      )
    }
    let usedLinearSeam =
      parameters.filmType == .colourNegative
      && parameters.photoAdjustments.hasColorAdjustment
    if usedLinearSeam {
      renderReady.applyProtectedColorAdjustments(parameters.photoAdjustments)
    }
    var display = FilmNegativeProcessing.renderDisplay(
      sceneLinear: renderReady.pixels,
      parameters: parameters.densityDisplayParams
    )

    if parameters.filmType == .blackAndWhiteNegative {
      let pixelCount = working.width * working.height
      for i in 0..<pixelCount {
        let b = display[i * 3]
        let g = display[i * 3 + 1]
        let r = display[i * 3 + 2]
        let gray = 0.114 * b + 0.587 * g + 0.299 * r
        display[i * 3] = gray
        display[i * 3 + 1] = gray
        display[i * 3 + 2] = gray
      }
    }

    let adjustCurves =
      parameters.curveEnabled
      || (working.channels == 3 && parameters.filmType.supportsColorCorrections
        && (parameters.redCurveEnabled || parameters.greenCurveEnabled
          || parameters.blueCurveEnabled))
    let adjustColorWheels =
      parameters.filmType.supportsColorCorrections && working.channels == 3
      && (!parameters.highlightWheel.isNeutral
        || !parameters.midtoneWheel.isNeutral || !parameters.shadowWheel.isNeutral)
    let adjustSaturation =
      parameters.filmType.supportsColorCorrections && working.channels == 3 && !usedLinearSeam
      && parameters.saturation != 100

    let pixelCount = working.width * working.height
    let channels = working.channels

    let overallLUT =
      parameters.curveEnabled
      ? buildCurveLUT(controlPoints: parameters.curveControlPoints) : nil
    let redLUT =
      parameters.filmType.supportsColorCorrections && parameters.redCurveEnabled
      ? buildCurveLUT(controlPoints: parameters.redCurveControlPoints) : nil
    let greenLUT =
      parameters.filmType.supportsColorCorrections && parameters.greenCurveEnabled
      ? buildCurveLUT(controlPoints: parameters.greenCurveControlPoints) : nil
    let blueLUT =
      parameters.filmType.supportsColorCorrections && parameters.blueCurveEnabled
      ? buildCurveLUT(controlPoints: parameters.blueCurveControlPoints) : nil

    let satFactor = adjustSaturation ? Float(parameters.saturation) / 100.0 : 1
    let highlightWheel = parameters.highlightWheel
    let midtoneWheel = parameters.midtoneWheel
    let shadowWheel = parameters.shadowWheel
    let hwPush = Self.wheelRGB(highlightWheel)
    let mwPush = Self.wheelRGB(midtoneWheel)
    let swPush = Self.wheelRGB(shadowWheel)
    let hwActive = !highlightWheel.isNeutral
    let mwActive = !midtoneWheel.isNeutral
    let swActive = !shadowWheel.isNeutral

    var outputPixels = [UInt16](repeating: 0, count: pixelCount * channels)
    let displayPixels = display

    @Sendable func processPixel(
      _ i: Int,
      output: UnsafeMutablePointer<UInt16>
    ) {
      let base = i * channels
      var b = Float(min(max(displayPixels[base], 0), 1) * 65535)
      var g = Float(min(max(displayPixels[base + 1], 0), 1) * 65535)
      var r = Float(min(max(displayPixels[base + 2], 0), 1) * 65535)

      // Curves
      if adjustCurves {
        let bIdx = UInt16(min(max(b, 0), 65535))
        let gIdx = UInt16(min(max(g, 0), 65535))
        let rIdx = UInt16(min(max(r, 0), 65535))
        r = Float(redLUT?[Int(rIdx)] ?? overallLUT?[Int(rIdx)] ?? rIdx)
        g = Float(greenLUT?[Int(gIdx)] ?? overallLUT?[Int(gIdx)] ?? gIdx)
        b = Float(blueLUT?[Int(bIdx)] ?? overallLUT?[Int(bIdx)] ?? bIdx)
      }

      // Color wheels
      if adjustColorWheels {
        let bNorm = min(max(b, 0), 65535) / 65535.0
        let gNorm = min(max(g, 0), 65535) / 65535.0
        let rNorm = min(max(r, 0), 65535) / 65535.0
        let lum: Float = 0.299 * rNorm + 0.587 * gNorm + 0.114 * bNorm
        let lumD = Double(lum)

        let hlMask = highlightMask(lumD)
        let mtMask = midtoneMask(lumD)
        let shMask = shadowMask(lumD)

        let hwR = hwActive && hlMask > 0 ? Float(Double(rNorm) * (1.0 + hwPush.r * hlMask)) : rNorm
        let hwG = hwActive && hlMask > 0 ? Float(Double(gNorm) * (1.0 + hwPush.g * hlMask)) : gNorm
        let hwB = hwActive && hlMask > 0 ? Float(Double(bNorm) * (1.0 + hwPush.b * hlMask)) : bNorm

        let mwR = mwActive && mtMask > 0 ? Float(Double(hwR) * (1.0 + mwPush.r * mtMask)) : hwR
        let mwG = mwActive && mtMask > 0 ? Float(Double(hwG) * (1.0 + mwPush.g * mtMask)) : hwG
        let mwB = mwActive && mtMask > 0 ? Float(Double(hwB) * (1.0 + mwPush.b * mtMask)) : hwB

        let swR = swActive && shMask > 0 ? Float(Double(mwR) * (1.0 + swPush.r * shMask)) : mwR
        let swG = swActive && shMask > 0 ? Float(Double(mwG) * (1.0 + swPush.g * shMask)) : mwG
        let swB = swActive && shMask > 0 ? Float(Double(mwB) * (1.0 + swPush.b * shMask)) : mwB

        let newLum: Float = 0.299 * swR + 0.587 * swG + 0.114 * swB
        let lumRatio = lum / max(newLum, 1e-9)

        r = min(max(swR * lumRatio, 0), 1) * 65535.0
        g = min(max(swG * lumRatio, 0), 1) * 65535.0
        b = min(max(swB * lumRatio, 0), 1) * 65535.0
      }

      // Saturation
      if adjustSaturation {
        let bNorm = min(max(b, 0), 65535) / 65535.0
        let gNorm = min(max(g, 0), 65535) / 65535.0
        let rNorm = min(max(r, 0), 65535) / 65535.0
        var (h, s, v) = rgbToHsvFloat32(r: rNorm, g: gNorm, b: bNorm)
        s = min(max(s * satFactor, 0), 1)
        let (r2, g2, b2) = ColorConversion.hsvToRGB(
          hue: h,
          saturation: s,
          value: v
        )
        b = b2 * 65535.0
        g = g2 * 65535.0
        r = r2 * 65535.0
      }

      output[base] = UInt16(min(max(b, 0), 65535))
      output[base + 1] = UInt16(min(max(g, 0), 65535))
      output[base + 2] = UInt16(min(max(r, 0), 65535))
    }

    processCorrectionPixels(
      &outputPixels,
      pixelCount: pixelCount,
      processPixel: processPixel)

    var output = UInt16Image(
      width: working.width,
      height: working.height,
      channels: working.channels,
      pixels: outputPixels
    )
    preserveSensorBlack(source: working, output: &output, parameters: parameters)
    return output
  }

  static func processCorrectionPixels<Component: Sendable>(
    _ output: inout [Component],
    pixelCount: Int,
    processPixel: @Sendable (Int, UnsafeMutablePointer<Component>) -> Void
  ) {
    let workerCount = min(8, ProcessInfo.processInfo.activeProcessorCount)
    output.withUnsafeMutableBufferPointer { buffer in
      guard let baseAddress = buffer.baseAddress else { return }
      if pixelCount >= correctionParallelPixelThreshold, workerCount > 1 {
        let sendableBuffer = SendableMutableBuffer(baseAddress)
        let pixelsPerWorker = (pixelCount + workerCount - 1) / workerCount
        DispatchQueue.concurrentPerform(iterations: workerCount) { worker in
          let start = worker * pixelsPerWorker
          let end = min(start + pixelsPerWorker, pixelCount)
          guard start < end else { return }
          for pixelIndex in start..<end {
            processPixel(pixelIndex, sendableBuffer.baseAddress)
          }
        }
      } else {
        for pixelIndex in 0..<pixelCount {
          processPixel(pixelIndex, baseAddress)
        }
      }
    }
  }

  private static func preserveSensorBlack(
    source: UInt16Image,
    output: inout UInt16Image,
    parameters: ProcessingParameters
  ) {
    guard
      parameters.filmType == .colourNegative
        || parameters.filmType == .blackAndWhiteNegative,
      source.channels == 1 || source.channels == 3,
      output.channels == 1 || output.channels == 3,
      source.width == output.width,
      source.height == output.height
    else {
      return
    }

    output.neutralizeInvertedZeroLight(
      from: source,
      threshold: FilmNegativeProcessing.sensorBlackThreshold
    )
  }

  private static func applyAutomaticCrop(
    to image: UInt16Image,
    parameters: ProcessingParameters
  ) -> UInt16Image {
    if let perspectiveCrop = parameters.perspectiveCrop,
      let cropped = PerspectiveTransform.crop(
        image,
        perspectiveCrop: perspectiveCrop,
        borderPercent: parameters.borderCrop
      )
    {
      return cropped
    }
    if let cropRect = parameters.cropRect,
      let cropped = PerspectiveTransform.crop(
        image,
        normalizedRect: cropRect,
        coordinateSpace: parameters.cropRectCoordinateSpace,
        borderPercent: parameters.borderCrop
      )
    {
      return cropped
    }
    return image
  }

  private static func unityFlatField(for image: UInt16Image) -> UInt16Image {
    let count = image.width * image.height * image.channels
    let pixels = [UInt16](repeating: 65535, count: count)
    return UInt16Image(
      width: image.width, height: image.height, channels: image.channels,
      pixels: pixels)
  }

  /// Bound linear scratch independently of sensor size. All operators in this
  /// seam are point operations; global inversion analysis has already run.
  static func applySemanticLinearAdjustmentsToDisplayImage(
    _ image: UInt16Image,
    parameters: PhotoAdjustmentParameters,
    dyeMixing: FilmDyeMixingParameters? = nil,
    applyColorAdjustments: Bool = false
  ) -> UInt16Image {
    mapCorrectionBands(image) { band in
      applySemanticLinearAdjustmentsToDisplayBand(
        band, parameters: parameters, dyeMixing: dyeMixing,
        applyColorAdjustments: applyColorAdjustments)
    }
  }

  static let correctionBandPixelLimit = 131_072

  /// Applies a point operation over bounded row bands. Up to eight workers
  /// claim bands in order and each band is written to its own output rows, so
  /// scheduling cannot change a pixel. Each band holds 1/workers of the
  /// historical band limit. Wide images use fewer workers to keep active bands
  /// within that limit, with a minimum of one row. Workers run a
  /// band through every stage without waiting at a per-stage barrier, and a
  /// slower core claims fewer bands instead of delaying an equal fixed share.
  static func mapCorrectionBands(
    _ image: UInt16Image, transform: @Sendable (UInt16Image) -> UInt16Image
  ) -> UInt16Image {
    guard image.width * image.height > correctionBandPixelLimit else { return transform(image) }
    let workerCount = max(
      1,
      min(8, ProcessInfo.processInfo.activeProcessorCount, correctionBandPixelLimit / image.width))
    let rows = max(1, correctionBandPixelLimit / workerCount / image.width)
    let bandCount = (image.height + rows - 1) / rows
    let width = image.width
    let height = image.height
    let channels = image.channels
    let componentsPerRow = width * channels
    let source = image.pixels
    let cursor = CorrectionBandCursor(count: bandCount)
    let output = [UInt16](unsafeUninitializedCapacity: source.count) { buffer, initialized in
      guard let baseAddress = buffer.baseAddress else {
        initialized = 0
        return
      }
      let destination = SendableMutableBuffer(baseAddress)
      DispatchQueue.concurrentPerform(iterations: min(workerCount, bandCount)) { _ in
        while let band = cursor.claim() {
          let firstRow = band * rows
          let bandHeight = min(rows, height - firstRow)
          let range = (firstRow * componentsPerRow)..<((firstRow + bandHeight) * componentsPerRow)
          let result = transform(
            UInt16Image(
              width: width, height: bandHeight, channels: channels,
              pixels: Array(source[range])))
          precondition(
            result.pixels.count == range.count,
            "Correction bands must preserve dimensions and channel count")
          result.pixels.withUnsafeBufferPointer { pixels in
            guard let pixelAddress = pixels.baseAddress else { return }
            destination.baseAddress.advanced(by: range.lowerBound)
              .initialize(from: pixelAddress, count: range.count)
          }
        }
      }
      initialized = source.count
    }
    return UInt16Image(width: width, height: height, channels: channels, pixels: output)
  }

  private static func adjustedPowerLaw(
    image: UInt16Image, parameters: ProcessingParameters, applyColor: Bool
  ) -> UInt16Image {
    var measuredInversion = parameters.filmNegativeParams
    if measuredInversion.enabled && measuredInversion.measuredMedians == nil {
      measuredInversion.measuredMedians = FilmNegativeProcessing.computeMedians(
        image: image, borderPercent: 20)
    }
    let inversion = measuredInversion
    return mapCorrectionBands(image) { band in
      var linear = FilmNegativeProcessing.powerLawRenderReadyLinear(image: band, params: inversion)
      if applyColor && !parameters.filmDyeMixing.isNeutral {
        linear.applyFilmDyeMixing(parameters.filmDyeMixing)
      }
      if parameters.photoAdjustments.hasToneAdjustment {
        linear.applyLinearToneAdjustments(
          parameters.photoAdjustments,
          referenceLuminance: FilmNegativeProcessing.calibrationTargetFraction)
      }
      if applyColor && parameters.photoAdjustments.hasColorAdjustment {
        linear.applyProtectedColorAdjustments(parameters.photoAdjustments)
      }
      return FilmNegativeProcessing.renderPowerLawDisplay(linear)
    }
  }

  static func applySemanticLinearAdjustmentsToDisplayBand(
    _ image: UInt16Image,
    parameters: PhotoAdjustmentParameters,
    dyeMixing: FilmDyeMixingParameters? = nil,
    applyColorAdjustments: Bool = false
  ) -> UInt16Image {
    guard image.channels == 3 else { return image }
    let inputPixels = image.pixels
    let pixelCount = image.width * image.height
    var linearPixels = [Double](repeating: 0, count: inputPixels.count)

    @Sendable func toLinear(_ pixelIndex: Int, output: UnsafeMutablePointer<Double>) {
      let base = pixelIndex * 3
      let linear = FilmNegativeProcessing.linearSRGBToRec2020(
        red: FilmNegativeProcessing.sRGBToLinear(Double(inputPixels[base + 2]) / 65_535),
        green: FilmNegativeProcessing.sRGBToLinear(Double(inputPixels[base + 1]) / 65_535),
        blue: FilmNegativeProcessing.sRGBToLinear(Double(inputPixels[base]) / 65_535)
      )
      output[base] = linear.blue
      output[base + 1] = linear.green
      output[base + 2] = linear.red
    }

    let workerCount = min(8, ProcessInfo.processInfo.activeProcessorCount)
    linearPixels.withUnsafeMutableBufferPointer { buffer in
      guard let baseAddress = buffer.baseAddress else { return }
      if pixelCount >= correctionParallelPixelThreshold, workerCount > 1 {
        let sendableBuffer = SendableMutableBuffer(baseAddress)
        let pixelsPerWorker = (pixelCount + workerCount - 1) / workerCount
        DispatchQueue.concurrentPerform(iterations: workerCount) { worker in
          let start = worker * pixelsPerWorker
          let end = min(start + pixelsPerWorker, pixelCount)
          guard start < end else { return }
          for pixelIndex in start..<end {
            toLinear(pixelIndex, output: sendableBuffer.baseAddress)
          }
        }
      } else {
        for pixelIndex in 0..<pixelCount {
          toLinear(pixelIndex, output: baseAddress)
        }
      }
    }

    var adjusted = RenderReadyLinearImage(
      width: image.width, height: image.height, pixels: linearPixels
    )
    if let dyeMixing {
      adjusted.applyFilmDyeMixing(dyeMixing)
    }
    if parameters.hasToneAdjustment {
      adjusted.applyLinearToneAdjustments(parameters)
    }
    if applyColorAdjustments {
      adjusted.applyProtectedColorAdjustments(parameters)
    }

    var output = [UInt16](repeating: 0, count: inputPixels.count)
    let adjustedPixels = adjusted.pixels

    @Sendable func toDisplay(_ pixelIndex: Int, output: UnsafeMutablePointer<UInt16>) {
      let base = pixelIndex * 3
      let display = FilmNegativeProcessing.linearRec2020ToSRGB(
        red: adjustedPixels[base + 2],
        green: adjustedPixels[base + 1],
        blue: adjustedPixels[base]
      )
      output[base] = UInt16(
        min(max(FilmNegativeProcessing.linearToSRGB(display.blue) * 65_535, 0), 65_535))
      output[base + 1] = UInt16(
        min(max(FilmNegativeProcessing.linearToSRGB(display.green) * 65_535, 0), 65_535))
      output[base + 2] = UInt16(
        min(max(FilmNegativeProcessing.linearToSRGB(display.red) * 65_535, 0), 65_535))
    }

    processCorrectionPixels(
      &output,
      pixelCount: pixelCount,
      processPixel: toDisplay)

    return UInt16Image(
      width: image.width, height: image.height, channels: image.channels, pixels: output)
  }

  public static func wbAdjustCoeff(
    image: [Double],
    width: Int,
    height: Int,
    channels: Int,
    temp: Int,
    tint: Int
  ) -> [Double] {
    precondition(channels == 3, "White balance requires a 3-channel BGR image")
    guard temp != 0 || tint != 0 else {
      return image
    }

    let tempD = Double(temp)
    let tintD = Double(tint)
    let multiplier = 200.0
    let bCoeff = 1.0 - tempD / multiplier + tintD / multiplier / 2.0
    let gCoeff = 1.0 - tintD / multiplier
    let rCoeff = 1.0 + tempD / multiplier + tintD / multiplier / 2.0

    var result = image
    let pixelCount = width * height
    for i in 0..<pixelCount {
      let base = i * 3
      result[base] *= bCoeff
      result[base + 1] *= gCoeff
      result[base + 2] *= rCoeff
    }
    return result
  }

  public static func satAdjust(
    image: [Double],
    width: Int,
    height: Int,
    channels: Int,
    saturation: Int
  ) -> [Double] {
    precondition(channels == 3, "Saturation adjustment requires a 3-channel BGR image")
    guard saturation != 100 else {
      return image
    }

    let satFactor = Float(saturation) / 100.0
    let pixelCount = width * height
    var result = [Double](repeating: 0, count: pixelCount * 3)

    for i in 0..<pixelCount {
      let base = i * 3
      let r = Float(min(max(0, image[base + 2]), 65535)) / 65535.0
      let g = Float(min(max(0, image[base + 1]), 65535)) / 65535.0
      let b = Float(min(max(0, image[base]), 65535)) / 65535.0

      var (h, s, v) = rgbToHsvFloat32(r: r, g: g, b: b)
      s = min(max(s * satFactor, 0), 1)
      let (r2, g2, b2) = ColorConversion.hsvToRGB(
        hue: h,
        saturation: s,
        value: v
      )

      result[base] = Double(b2) * 65535.0
      result[base + 1] = Double(g2) * 65535.0
      result[base + 2] = Double(r2) * 65535.0
    }
    return result
  }

  public static func exposure(
    image: [Double],
    gamma: Int,
    shadows: Int,
    highlights: Int
  ) -> [Double] {
    let gammaExponent = pow(2.0, -Double(gamma) / 100.0)
    let shadowsCoefficient = 4.15e-5 * pow(Double(shadows), 2) + 0.02185 * Double(shadows)
    let highlightsCoefficient = -4.15e-5 * pow(Double(highlights), 2) + 0.02185 * Double(highlights)

    return image.map { input in
      var value = Float(min(max(input, 0), 65535) / 65535)

      if gamma != 0 {
        value = Float(pow(Double(value), gammaExponent))
      }

      if shadows != 0 {
        let delta = min(Double(value) - 0.75, 0)
        value = Float(Double(value) + shadowsCoefficient * delta * delta * Double(value))
      }

      if highlights != 0 {
        let delta = max(Double(value) - 0.25, 0)
        value = Float(
          Double(value) + highlightsCoefficient * delta * delta * (1 - Double(value))
        )
      }

      value *= 65535
      return Double(value)
    }
  }

  private static func inverted(_ image: UInt16Image) -> UInt16Image {
    UInt16Image(
      width: image.width,
      height: image.height,
      channels: image.channels,
      pixels: image.pixels.map { UInt16.max - $0 }
    )
  }

  private static func grayscale(_ image: UInt16Image, inverted: Bool) -> UInt16Image {
    guard image.channels == 3 else {
      return inverted ? self.inverted(image) : image
    }

    var pixels = [UInt16]()
    pixels.reserveCapacity(image.width * image.height)
    for index in stride(from: 0, to: image.pixels.count, by: 3) {
      let b = UInt64(image.pixels[index])
      let g = UInt64(image.pixels[index + 1])
      let r = UInt64(image.pixels[index + 2])
      let gray = UInt16((1868 * b + 9617 * g + 4899 * r + 8192) >> 14)
      pixels.append(inverted ? UInt16.max - gray : gray)
    }
    return UInt16Image(width: image.width, height: image.height, channels: 1, pixels: pixels)
  }

  public static func applyCurves(
    image: [Double],
    pixelCount: Int,
    channels: Int,
    parameters: ProcessingParameters
  ) -> [Double] {
    let overallLUT =
      parameters.curveEnabled
      ? buildCurveLUT(controlPoints: parameters.curveControlPoints) : nil
    let redLUT =
      parameters.redCurveEnabled
      ? buildCurveLUT(controlPoints: parameters.redCurveControlPoints) : nil
    let greenLUT =
      parameters.greenCurveEnabled
      ? buildCurveLUT(controlPoints: parameters.greenCurveControlPoints) : nil
    let blueLUT =
      parameters.blueCurveEnabled
      ? buildCurveLUT(controlPoints: parameters.blueCurveControlPoints) : nil

    var result = image
    for i in 0..<pixelCount {
      let base = i * channels
      let b = UInt16(min(max(result[base], 0), 65535))
      let g = UInt16(min(max(result[base + 1], 0), 65535))
      let r = UInt16(min(max(result[base + 2], 0), 65535))

      let outR = redLUT?[Int(r)] ?? overallLUT?[Int(r)] ?? r
      let outG = greenLUT?[Int(g)] ?? overallLUT?[Int(g)] ?? g
      let outB = blueLUT?[Int(b)] ?? overallLUT?[Int(b)] ?? b

      result[base + 2] = Double(outR)
      result[base + 1] = Double(outG)
      result[base] = Double(outB)
    }
    return result
  }

  public static func applyColorWheels(
    image: [Double],
    pixelCount: Int,
    channels: Int,
    parameters: ProcessingParameters
  ) -> [Double] {
    var result = image
    let luminanceWeights = LuminanceStandards.bt601
    let hwPush = Self.wheelRGB(parameters.highlightWheel)
    let mwPush = Self.wheelRGB(parameters.midtoneWheel)
    let swPush = Self.wheelRGB(parameters.shadowWheel)
    let hwActive = !parameters.highlightWheel.isNeutral
    let mwActive = !parameters.midtoneWheel.isNeutral
    let swActive = !parameters.shadowWheel.isNeutral

    for i in 0..<pixelCount {
      let base = i * channels
      let b = min(max(result[base], 0), 65535) / 65535.0
      let g = min(max(result[base + 1], 0), 65535) / 65535.0
      let r = min(max(result[base + 2], 0), 65535) / 65535.0

      let luminance =
        luminanceWeights.red * r
        + luminanceWeights.green * g
        + luminanceWeights.blue * b

      let hlMask = highlightMask(luminance)
      let mtMask = midtoneMask(luminance)
      let shMask = shadowMask(luminance)

      let rgb0 = hwActive && hlMask > 0 ? r * (1.0 + hwPush.r * hlMask) : r
      let rgb1 = hwActive && hlMask > 0 ? g * (1.0 + hwPush.g * hlMask) : g
      let rgb2 = hwActive && hlMask > 0 ? b * (1.0 + hwPush.b * hlMask) : b

      let mid0 = mwActive && mtMask > 0 ? rgb0 * (1.0 + mwPush.r * mtMask) : rgb0
      let mid1 = mwActive && mtMask > 0 ? rgb1 * (1.0 + mwPush.g * mtMask) : rgb1
      let mid2 = mwActive && mtMask > 0 ? rgb2 * (1.0 + mwPush.b * mtMask) : rgb2

      let finalR = swActive && shMask > 0 ? mid0 * (1.0 + swPush.r * shMask) : mid0
      let finalG = swActive && shMask > 0 ? mid1 * (1.0 + swPush.g * shMask) : mid1
      let finalB = swActive && shMask > 0 ? mid2 * (1.0 + swPush.b * shMask) : mid2

      let newLuminance =
        luminanceWeights.red * finalR
        + luminanceWeights.green * finalG
        + luminanceWeights.blue * finalB
      let lumRatio = luminance / max(newLuminance, 1e-9)

      result[base + 2] = min(max(finalR * lumRatio, 0), 1) * 65535.0
      result[base + 1] = min(max(finalG * lumRatio, 0), 1) * 65535.0
      result[base] = min(max(finalB * lumRatio, 0), 1) * 65535.0
    }

    return result
  }

  public static func buildCurveLUT(controlPoints: [CurvePoint]) -> [UInt16]? {
    guard let curve = CurveInterpolator(controlPoints: controlPoints) else { return nil }
    var lut = [UInt16](repeating: 0, count: 65536)
    var segmentIndex = 0
    for i in 0..<65536 {
      let x = Double(i) / 65535.0
      let y = curve.value(at: x, segmentIndex: &segmentIndex)
      lut[i] = UInt16(min(max(y * 65535.0, 0), 65535))
    }
    return lut
  }

  /// Evaluates the same shape-preserving cubic used by the render LUT. The
  /// curve editor uses this so its drawn line is the curve that is rendered.
  public static func curveOutput(
    at input: Double,
    controlPoints: [CurvePoint]
  ) -> Double? {
    CurveInterpolator(controlPoints: controlPoints)?.value(at: input)
  }

  public static func curveSamples(
    controlPoints: [CurvePoint],
    sampleCount: Int
  ) -> [CurvePoint]? {
    guard sampleCount > 0,
      let curve = CurveInterpolator(controlPoints: controlPoints)
    else {
      return nil
    }
    var segmentIndex = 0
    var samples: [CurvePoint] = []
    samples.reserveCapacity(sampleCount + 1)
    for sample in 0...sampleCount {
      let input = Double(sample) / Double(sampleCount)
      samples.append(
        CurvePoint(
          input: input,
          output: curve.value(at: input, segmentIndex: &segmentIndex)
        ))
    }
    return samples
  }

  public static func highlightMask(_ luminance: Double) -> Double {
    if luminance <= 0.3 { return 0 }
    if luminance >= 0.7 { return 1 }
    let t = (luminance - 0.3) / 0.4
    return t * t * (3 - 2 * t)
  }

  public static func midtoneMask(_ luminance: Double) -> Double {
    let centered = abs(luminance - 0.5)
    if centered >= 0.5 { return 0 }
    let t = 1.0 - centered * 2.0
    return t * t * (3 - 2 * t)
  }

  public static func shadowMask(_ luminance: Double) -> Double {
    if luminance <= 0.3 { return 1 }
    if luminance >= 0.7 { return 0 }
    let t = (0.7 - luminance) / 0.4
    return t * t * (3 - 2 * t)
  }

  public static func wheelRGB(_ wheel: ColorWheel) -> (r: Double, g: Double, b: Double) {
    guard wheel.strength > 0, wheel.strength <= 1 else {
      return (0, 0, 0)
    }
    let (r, g, b) = ColorConversion.hsvToRGB(
      hue: wheel.hue / 360.0,
      saturation: 1.0,
      value: 1.0
    )
    let pushR = (r * 2.0 - 1.0) * wheel.strength * 0.3
    let pushG = (g * 2.0 - 1.0) * wheel.strength * 0.3
    let pushB = (b * 2.0 - 1.0) * wheel.strength * 0.3
    return (pushR, pushG, pushB)
  }

}

private struct CurveInterpolator {
  private let points: [CurvePoint]
  private let tangents: [Double]

  init?(controlPoints: [CurvePoint]) {
    let sorted =
      controlPoints
      .filter { $0.input.isFinite && $0.output.isFinite }
      .sorted { $0.input < $1.input }
    guard sorted.count >= 2 else { return nil }

    var unique: [CurvePoint] = []
    unique.reserveCapacity(sorted.count)
    for point in sorted {
      if let last = unique.last, abs(last.input - point.input) < 1e-12 {
        unique[unique.count - 1] = point
      } else {
        unique.append(point)
      }
    }
    guard unique.count >= 2 else { return nil }

    points = unique
    let count = unique.count
    var slopes = [Double](repeating: 0, count: count - 1)
    var widths = [Double](repeating: 0, count: count - 1)
    for index in 0..<(count - 1) {
      let width = unique[index + 1].input - unique[index].input
      widths[index] = width
      slopes[index] = (unique[index + 1].output - unique[index].output) / width
    }

    if count == 2 {
      tangents = [slopes[0], slopes[0]]
      return
    }

    var calculated = [Double](repeating: 0, count: count)
    calculated[0] = Self.endpointTangent(
      firstWidth: widths[0], secondWidth: widths[1],
      firstSlope: slopes[0], secondSlope: slopes[1]
    )
    for index in 1..<(count - 1) {
      let previousSlope = slopes[index - 1]
      let nextSlope = slopes[index]
      guard previousSlope != 0, nextSlope != 0,
        previousSlope.sign == nextSlope.sign
      else {
        calculated[index] = 0
        continue
      }
      let firstWeight = 2 * widths[index] + widths[index - 1]
      let secondWeight = widths[index] + 2 * widths[index - 1]
      calculated[index] =
        (firstWeight + secondWeight)
        / (firstWeight / previousSlope + secondWeight / nextSlope)
    }
    calculated[count - 1] = Self.endpointTangent(
      firstWidth: widths[count - 2], secondWidth: widths[count - 3],
      firstSlope: slopes[count - 2], secondSlope: slopes[count - 3]
    )
    tangents = calculated
  }

  func value(at input: Double) -> Double {
    guard input > points[0].input else { return points[0].output }
    guard input < points[points.count - 1].input else { return points[points.count - 1].output }

    var lower = 0
    var upper = points.count - 1
    while lower + 1 < upper {
      let middle = (lower + upper) / 2
      if points[middle].input <= input {
        lower = middle
      } else {
        upper = middle
      }
    }

    return interpolatedValue(at: input, segmentIndex: lower)
  }

  func value(at input: Double, segmentIndex: inout Int) -> Double {
    guard input > points[0].input else { return points[0].output }
    guard input < points[points.count - 1].input else { return points[points.count - 1].output }
    segmentIndex = min(max(segmentIndex, 0), points.count - 2)
    while segmentIndex + 1 < points.count - 1,
      points[segmentIndex + 1].input <= input
    {
      segmentIndex += 1
    }
    return interpolatedValue(at: input, segmentIndex: segmentIndex)
  }

  private func interpolatedValue(at input: Double, segmentIndex: Int) -> Double {
    let start = points[segmentIndex]
    let end = points[segmentIndex + 1]
    let width = end.input - start.input
    let t = (input - start.input) / width
    let t2 = t * t
    let t3 = t2 * t
    let h00 = 2 * t3 - 3 * t2 + 1
    let h10 = t3 - 2 * t2 + t
    let h01 = -2 * t3 + 3 * t2
    let h11 = t3 - t2
    return h00 * start.output + h10 * width * tangents[segmentIndex]
      + h01 * end.output + h11 * width * tangents[segmentIndex + 1]
  }

  private static func endpointTangent(
    firstWidth: Double,
    secondWidth: Double,
    firstSlope: Double,
    secondSlope: Double
  ) -> Double {
    var tangent =
      ((2 * firstWidth + secondWidth) * firstSlope
        - firstWidth * secondSlope) / (firstWidth + secondWidth)
    if tangent.sign != firstSlope.sign {
      tangent = 0
    } else if firstSlope.sign != secondSlope.sign,
      abs(tangent) > abs(3 * firstSlope)
    {
      tangent = 3 * firstSlope
    }
    return tangent
  }
}

private func rgbToHsvFloat32(r: Float, g: Float, b: Float) -> (h: Float, s: Float, v: Float) {
  let mx = max(r, max(g, b))
  let mn = min(r, min(g, b))
  let delta = mx - mn

  let v = mx
  let s = mx > 0 ? delta / mx : 0

  var h: Float = 0
  if delta > 0 {
    if mx == r {
      h = 60.0 * ((g - b) / delta).truncatingRemainder(dividingBy: 6)
    } else if mx == g {
      h = 60.0 * ((b - r) / delta + 2)
    } else {
      h = 60.0 * ((r - g) / delta + 4)
    }
  }
  if h < 0 { h += 360 }

  return (h / 360.0, s, v)
}
