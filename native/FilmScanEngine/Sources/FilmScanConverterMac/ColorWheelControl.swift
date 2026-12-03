import SwiftUI

struct ColorWheelControl: View {
  let title: String
  let hue: Double
  let strength: Double
  let setValue: (Double, Double) -> Void
  @Environment(\.editingGestureAction) private var editingGestureAction

  var body: some View {
    VStack(spacing: 5) {
      Text(title)
        .font(.caption)
        .fontWeight(.medium)

      GeometryReader { geometry in
        let size = min(geometry.size.width, geometry.size.height)
        let radius = size / 2
        let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)

        ZStack {
          Circle()
            .fill(
              AngularGradient(
                colors: ColorWheelGeometry.hueColors,
                center: .center
              )
            )
          Circle()
            .fill(
              RadialGradient(
                colors: [.white, .white.opacity(0)],
                center: .center,
                startRadius: 0,
                endRadius: radius
              )
            )
          Circle()
            .stroke(.white.opacity(0.45), lineWidth: 1)
          Circle()
            .stroke(.black.opacity(0.35), lineWidth: 2)
          Circle()
            .fill(.white)
            .stroke(.black.opacity(0.8), lineWidth: 1.5)
            .shadow(radius: 1)
            .frame(width: 11, height: 11)
            .position(
              ColorWheelGeometry.markerPosition(
                hue: hue, strength: strength, center: center, radius: radius))
        }
        .frame(width: size, height: size)
        .position(x: center.x, y: center.y)
        .contentShape(Circle())
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged {
              editingGestureAction("\(title) Color Wheel", true)
              update(from: $0.location, center: center, radius: radius)
            }
            .onEnded { _ in
              editingGestureAction("\(title) Color Wheel", false)
            }
        )
        .onTapGesture(count: 2) {
          applyValue(hue: hue, strength: 0)
        }
        .help("Drag to choose a color and strength. Double-click to reset strength.")
      }
      .aspectRatio(1, contentMode: .fit)

      Text("\(Int(hue.rounded()))°  \(Int((strength * 100).rounded()))%")
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(title) color wheel")
    .accessibilityValue("\(Int(hue.rounded())) degrees, \(Int((strength * 100).rounded())) percent")
    .accessibilityHint("Adjust to change strength. Use the hue actions to choose a color.")
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: applyValue(hue: hue, strength: min(strength + 0.05, 1))
      case .decrement: applyValue(hue: hue, strength: max(strength - 0.05, 0))
      @unknown default: break
      }
    }
    .accessibilityAction(named: Text("Increase hue by fifteen degrees")) {
      applyValue(hue: (hue + 15).truncatingRemainder(dividingBy: 360), strength: strength)
    }
    .accessibilityAction(named: Text("Decrease hue by fifteen degrees")) {
      applyValue(hue: (hue + 345).truncatingRemainder(dividingBy: 360), strength: strength)
    }
    .accessibilityAction(named: Text("Reset strength")) {
      applyValue(hue: hue, strength: 0)
    }
  }

  private func applyValue(hue nextHue: Double, strength nextStrength: Double) {
    guard nextHue != hue || nextStrength != strength else { return }
    editingGestureAction("\(title) Color Wheel", true)
    setValue(nextHue, nextStrength)
    editingGestureAction("\(title) Color Wheel", false)
  }

  private func update(from point: CGPoint, center: CGPoint, radius: CGFloat) {
    let value = ColorWheelGeometry.value(
      at: point, center: center, radius: radius, currentHue: hue)
    setValue(value.hue, value.strength)
  }
}

enum ColorWheelGeometry {
  /// AngularGradient advances clockwise, while grading hue advances counterclockwise.
  static let hueColors: [Color] = [.red, .purple, .blue, .cyan, .green, .yellow, .red]

  /// Keep the marker inside the ring and use that same travel for pointer input.
  static func markerRadius(for radius: CGFloat) -> CGFloat {
    max(radius - 7, 0)
  }

  static func markerPosition(
    hue: Double, strength: Double, center: CGPoint, radius: CGFloat
  ) -> CGPoint {
    let radians = hue * .pi / 180
    let distance = markerRadius(for: radius) * min(max(strength, 0), 1)
    let horizontal: Double = cos(radians)
    let vertical: Double = sin(radians)
    return CGPoint(
      x: center.x + CGFloat(horizontal) * distance,
      y: center.y - CGFloat(vertical) * distance
    )
  }

  static func value(
    at point: CGPoint, center: CGPoint, radius: CGFloat, currentHue: Double
  ) -> (hue: Double, strength: Double) {
    let travel = markerRadius(for: radius)
    let dx = point.x - center.x
    let dy = center.y - point.y
    let distance = hypot(dx, dy)
    guard travel > 0, distance > 0 else { return (currentHue, 0) }
    var degrees = atan2(dy, dx) * 180 / .pi
    if degrees < 0 {
      degrees += 360
    }
    return (degrees, Double(min(distance / travel, 1)))
  }
}
