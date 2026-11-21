import FilmScanEngine
import SwiftUI

enum CurveChannel: String, CaseIterable, Identifiable {
  case rgb = "RGB"
  case red = "R"
  case green = "G"
  case blue = "B"

  var id: String { rawValue }

  var accessibilityName: String {
    switch self {
    case .rgb: "RGB"
    case .red: "Red"
    case .green: "Green"
    case .blue: "Blue"
    }
  }

  var color: Color {
    switch self {
    case .rgb: .white
    case .red: .red
    case .green: .green
    case .blue: .blue
    }
  }
}

struct IntegratedCurvesView: View {
  let model: AppModel
  @Environment(\.editingGestureAction) private var editingGestureAction
  @State private var selectedChannel: CurveChannel = .rgb
  @State private var selectedPointIndex: Int? = nil
  @State private var isDraggingPoint = false
  @State private var pointDrag: CurvePointDrag?
  @Namespace private var graphCoordinateSpace

  private var availableChannels: [CurveChannel] {
    model.parameters.filmType.supportsColorCorrections ? CurveChannel.allCases : [.rgb]
  }

  private func channelName(_ channel: CurveChannel) -> String {
    channel == .rgb && !model.parameters.filmType.supportsColorCorrections
      ? "Tone" : channel.accessibilityName
  }

  private let pointRadius: CGFloat = 5
  private let selectedPointRadius: CGFloat = 7

  var body: some View {
    VStack(spacing: 8) {
      channelPicker

      GeometryReader { geometry in
        let graphSize = min(geometry.size.width, geometry.size.height)
        let inset: CGFloat = selectedPointRadius + 2
        let drawRect = CGRect(
          x: (geometry.size.width - graphSize) / 2 + inset,
          y: (geometry.size.height - graphSize) / 2 + inset,
          width: graphSize - inset * 2,
          height: graphSize - inset * 2
        )
        let fullRect = CGRect(
          x: (geometry.size.width - graphSize) / 2,
          y: (geometry.size.height - graphSize) / 2,
          width: graphSize,
          height: graphSize
        )

        ZStack {
          Rectangle()
            .fill(Color(white: 0.20))
            .frame(width: graphSize, height: graphSize)
            .position(x: fullRect.midX, y: fullRect.midY)

          gridLines(drawRect: drawRect)
          diagonal(drawRect: drawRect)
          curvePath(drawRect: drawRect)
          controlPoints(drawRect: drawRect)
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        .coordinateSpace(name: graphCoordinateSpace)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0)
            .onEnded { value in
              if !isDraggingPoint {
                handleGraphTapOrDrag(location: value.startLocation, drawRect: drawRect)
              }
              isDraggingPoint = false
            }
        )
      }
      .id(
        CurveGraphIdentity(
          source: model.selection?.standardizedFileURL.path, channel: selectedChannel)
      )
      .aspectRatio(1, contentMode: .fit)
      .clipShape(RoundedRectangle(cornerRadius: 5))
      .overlay(
        RoundedRectangle(cornerRadius: 5)
          .stroke(.white.opacity(0.1), lineWidth: 1)
      )

      HStack(spacing: 6) {
        pointInfoRow

        Spacer()

        Menu {
          ForEach(availableChannels) { ch in
            Button {
              resetChannel(ch)
            } label: {
              Text("Reset \(ch.rawValue)")
            }
          }
          Button(role: .destructive) {
            Self.resetAllChannels(in: model, editingGestureAction: editingGestureAction)
            selectedChannel = .rgb
            selectedPointIndex = nil
          } label: {
            Text("Reset All Channels")
          }
        } label: {
          Image(systemName: "ellipsis.circle")
            .font(.system(size: 13))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .menuIndicator(.hidden)
        .frame(width: 26, height: 24)
        .help("Reset curves")
        .accessibilityLabel("Reset curves")
      }

      presetButtonsRow
    }
    .onChange(of: model.parameters.filmType) {
      if !availableChannels.contains(selectedChannel) {
        selectedChannel = .rgb
        selectedPointIndex = nil
      }
    }
    .onChange(of: model.selection) {
      finishPointDrag()
      selectedPointIndex = nil
    }
    .onChange(of: selectedChannel) { finishPointDrag() }
    .onDisappear { finishPointDrag() }
  }

  private var channelPicker: some View {
    HStack(spacing: 0) {
      ForEach(availableChannels) { channel in
        Button {
          selectedChannel = channel
          selectedPointIndex = nil
        } label: {
          Text(
            channel == .rgb && !model.parameters.filmType.supportsColorCorrections
              ? "Tone" : channel.rawValue
          )
          .font(.caption)
          .fontWeight(selectedChannel == channel ? .semibold : .regular)
          .foregroundStyle(selectedChannel == channel ? .white : .secondary)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 4)
          .background(
            selectedChannel == channel
              ? channel.color.opacity(channel == .rgb ? 0.25 : 0.45)
              : Color.clear
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(channelName(channel)) curve channel")
        .accessibilityAddTraits(selectedChannel == channel ? .isSelected : [])
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 6))
    .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.13)))
    .overlay(
      RoundedRectangle(cornerRadius: 6)
        .stroke(.white.opacity(0.06), lineWidth: 1)
    )
  }

  private func gridLines(drawRect: CGRect) -> some View {
    Canvas { context, _ in
      for i in 1..<4 {
        let frac = CGFloat(i) / 4.0
        let x = drawRect.minX + drawRect.width * frac
        let y = drawRect.minY + drawRect.height * frac

        var h = Path()
        h.move(to: CGPoint(x: x, y: drawRect.minY))
        h.addLine(to: CGPoint(x: x, y: drawRect.maxY))
        context.stroke(h, with: .color(.white.opacity(0.06)), lineWidth: 0.5)

        var v = Path()
        v.move(to: CGPoint(x: drawRect.minX, y: y))
        v.addLine(to: CGPoint(x: drawRect.maxX, y: y))
        context.stroke(v, with: .color(.white.opacity(0.06)), lineWidth: 0.5)
      }
    }
  }

  private func diagonal(drawRect: CGRect) -> some View {
    Path { path in
      path.move(to: CGPoint(x: drawRect.minX, y: drawRect.maxY))
      path.addLine(to: CGPoint(x: drawRect.maxX, y: drawRect.minY))
    }
    .stroke(.white.opacity(0.12), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
  }

  private func curvePath(drawRect: CGRect) -> some View {
    let sorted = currentControlPoints

    return Path { path in
      guard sorted.count >= 2 else { return }
      let toView = makeViewTransform(drawRect: drawRect)
      let sampleCount = max(64, Int(drawRect.width.rounded()))
      let samples =
        FilmProcessing.curveSamples(
          controlPoints: sorted,
          sampleCount: sampleCount
        ) ?? sorted
      for (index, sample) in samples.enumerated() {
        let point = toView(
          CGPoint(
            x: sample.input,
            y: min(max(sample.output, 0), 1)
          ))
        if index == 0 {
          path.move(to: point)
        } else {
          path.addLine(to: point)
        }
      }
    }
    .stroke(
      selectedChannel.color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
  }

  private func controlPoints(drawRect: CGRect) -> some View {
    let points = currentControlPoints
    let toView = makeViewTransform(drawRect: drawRect)

    return ForEach(Array(points.enumerated()), id: \.offset) { originalIndex, point in
      let viewPt = toView(CGPoint(x: point.input, y: point.output))
      let isEndpoint = abs(point.input) < 0.001 || abs(point.input - 1.0) < 0.001
      let isSelected = selectedPointIndex == originalIndex
      let size: CGFloat = isSelected ? selectedPointRadius * 2 : pointRadius * 2

      ZStack {
        if isSelected {
          Circle()
            .fill(selectedChannel.color.opacity(0.3))
            .frame(width: size + 6, height: size + 6)
        }
        Circle()
          .fill(Color.white)
        Circle()
          .stroke(selectedChannel.color, lineWidth: isSelected ? 2 : 1.5)
          .fill(isEndpoint ? Color.white : Color(white: 0.25))
      }
      .frame(width: size, height: size)
      .padding(5)
      .contentShape(Circle())
      .shadow(color: .black.opacity(0.35), radius: 1, x: 0, y: 0.5)
      .position(viewPt)
      .gesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .named(graphCoordinateSpace))
          .onChanged { value in
            if pointDrag == nil {
              pointDrag = CurvePointDrag(
                point: point, index: originalIndex, channel: selectedChannel,
                source: model.selection?.standardizedFileURL.path)
              editingGestureAction("\(selectedChannel.rawValue) Curve", true)
            }
            isDraggingPoint = true
            selectedPointIndex = originalIndex
            handlePointDrag(value: value, pointIndex: originalIndex, drawRect: drawRect)
          }
          .onEnded { _ in finishPointDrag() }
      )
      .onTapGesture(count: 2) { deletePoint(at: originalIndex) }
      .onTapGesture(count: 1) { selectedPointIndex = originalIndex }
      .help(isEndpoint ? "Drag to change output." : "Drag to adjust. Double-click to remove.")
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(channelName(selectedChannel)) curve point")
      .accessibilityValue(
        "Input \(Int((point.input * 255).rounded())), output \(Int((point.output * 255).rounded()))"
      )
      .accessibilityAddTraits(.isButton)
      .accessibilityAddTraits(isSelected ? .isSelected : [])
      .accessibilityAction { selectedPointIndex = originalIndex }
      .accessibilityAdjustableAction { direction in
        let amount: Double
        switch direction {
        case .increment: amount = 1.0 / 255
        case .decrement: amount = -1.0 / 255
        @unknown default: return
        }
        selectedPointIndex = originalIndex
        updatePointOutput(at: originalIndex, value: point.output + amount)
      }
      .accessibilityActions {
        if !isEndpoint {
          Button("Remove point") { deletePoint(at: originalIndex) }
        }
      }
      .accessibilityHint(
        isEndpoint
          ? "Select to edit output. Adjust to change output by one."
          : "Select to edit input and output. Adjust to change output by one.")
    }
  }

  @ViewBuilder
  private var pointInfoRow: some View {
    let points = currentControlPoints
    if let idx = selectedPointIndex, idx < points.count {
      let pt = points[idx]
      HStack(spacing: 6) {
        labeledField(
          "In",
          title: "Input",
          value: Binding(
            get: { pt.input * 255 },
            set: { updatePointInput(at: idx, value: $0 / 255.0) }
          ),
          isEditable: idx > 0 && idx < points.count - 1
        )
        labeledField(
          "Out",
          title: "Output",
          value: Binding(
            get: { pt.output * 255 },
            set: { updatePointOutput(at: idx, value: $0 / 255.0) }
          )
        )
      }
      .id("\(selectedChannel.rawValue)-\(idx)")
    } else {
      Text("Click point to edit values")
        .font(.caption2)
        .foregroundStyle(.tertiary)
    }
  }

  private func labeledField(
    _ label: String, title: String, value: Binding<Double>, isEditable: Bool = true
  ) -> some View {
    HStack(spacing: 2) {
      Text(label)
        .font(.caption2)
        .foregroundStyle(.secondary)
      AdjustmentValueField(
        title: "\(channelName(selectedChannel)) curve \(title.lowercased())",
        value: value, range: 0...255, valueFormat: "%.0f", step: 1, width: 38
      )
      .disabled(!isEditable)
      .help(isEditable ? "Click to enter an exact value." : "Endpoint input is fixed.")
    }
  }

  private var presetButtonsRow: some View {
    HStack(spacing: 6) {
      compactPresetButton("Linear", systemImage: "line.diagonal") { applyPresetToCurrent(.linear) }
      compactPresetButton("S-Curve", systemImage: "function") {
        applyPresetToCurrent(.mediumContrast)
      }
      compactPresetButton("Strong S", systemImage: "chart.line.uptrend.xyaxis") {
        applyPresetToCurrent(.strongContrast)
      }
    }
  }

  private func compactPresetButton(
    _ title: String, systemImage: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: systemImage).font(.system(size: 9))
        Text(title).font(.caption2)
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
  }

  private enum CurvePreset { case linear, mediumContrast, strongContrast }

  private func applyPresetToCurrent(_ preset: CurvePreset) {
    let pts: [CurvePoint]
    switch preset {
    case .linear:
      pts = [CurvePoint(input: 0, output: 0), CurvePoint(input: 1, output: 1)]
    case .mediumContrast:
      pts = [
        CurvePoint(input: 0, output: 0),
        CurvePoint(input: 0.25, output: 0.17),
        CurvePoint(input: 0.5, output: 0.5),
        CurvePoint(input: 0.75, output: 0.83),
        CurvePoint(input: 1, output: 1),
      ]
    case .strongContrast:
      pts = [
        CurvePoint(input: 0, output: 0),
        CurvePoint(input: 0.30, output: 0.10),
        CurvePoint(input: 0.5, output: 0.5),
        CurvePoint(input: 0.70, output: 0.90),
        CurvePoint(input: 1, output: 1),
      ]
    }
    setControlPoints(pts)
    selectedPointIndex = nil
  }

  private func resetChannel(_ channel: CurveChannel) {
    Self.resetChannel(channel, in: model)
    if selectedChannel == channel { selectedPointIndex = nil }
  }

  /// The menu's complete reset shares the same history gesture as continuous edits.
  static func resetAllChannels(in model: AppModel, editingGestureAction: EditingGestureAction) {
    editingGestureAction("Reset All Curves", true)
    defer { editingGestureAction("Reset All Curves", false) }
    let channels =
      model.parameters.filmType.supportsColorCorrections ? CurveChannel.allCases : [.rgb]
    for channel in channels { resetChannel(channel, in: model) }
  }

  private static func resetChannel(_ channel: CurveChannel, in model: AppModel) {
    let pts = [CurvePoint(input: 0, output: 0), CurvePoint(input: 1, output: 1)]
    setControlPoints(pts, for: channel, in: model)
  }

  private var currentControlPoints: [CurvePoint] {
    let pts: [CurvePoint]
    switch selectedChannel {
    case .rgb: pts = model.parameters.curveControlPoints
    case .red: pts = model.parameters.redCurveControlPoints
    case .green: pts = model.parameters.greenCurveControlPoints
    case .blue: pts = model.parameters.blueCurveControlPoints
    }
    let resolved =
      pts.isEmpty
      ? [CurvePoint(input: 0, output: 0), CurvePoint(input: 1, output: 1)]
      : pts
    return resolved.sorted { $0.input < $1.input }
  }

  private func setControlPoints(_ points: [CurvePoint]) {
    let normalized = points.map {
      CurvePoint(
        input: min(max($0.input, 0), 1),
        output: min(max($0.output, 0), 1)
      )
    }.sorted { $0.input < $1.input }
    Self.setControlPoints(normalized, for: selectedChannel, in: model)
  }

  private static func setControlPoints(
    _ points: [CurvePoint], for channel: CurveChannel, in model: AppModel
  ) {
    switch channel {
    case .rgb: model.setCurveControlPoints(points)
    case .red: model.setRedCurveControlPoints(points)
    case .green: model.setGreenCurveControlPoints(points)
    case .blue: model.setBlueCurveControlPoints(points)
    }
  }

  private func makeViewTransform(drawRect: CGRect) -> (CGPoint) -> CGPoint {
    { pt in
      CGPoint(x: drawRect.minX + pt.x * drawRect.width, y: drawRect.maxY - pt.y * drawRect.height)
    }
  }

  private func makeInverseTransform(drawRect: CGRect) -> (CGPoint) -> CGPoint {
    { pt in
      CGPoint(
        x: min(max((pt.x - drawRect.minX) / drawRect.width, 0), 1),
        y: min(max((drawRect.maxY - pt.y) / drawRect.height, 0), 1)
      )
    }
  }

  private func handleGraphTapOrDrag(location: CGPoint, drawRect: CGRect) {
    let inv = makeInverseTransform(drawRect: drawRect)
    let norm = inv(location)
    let points = currentControlPoints
    let toView = makeViewTransform(drawRect: drawRect)

    let nearExisting = points.enumerated().contains { idx, pt in
      let vpt = toView(CGPoint(x: pt.input, y: pt.output))
      let r = (selectedPointIndex == idx ? selectedPointRadius : pointRadius) + 4
      return hypot(vpt.x - location.x, vpt.y - location.y) < r
    }
    guard !nearExisting else { return }

    let newPoint = CurvePoint(input: norm.x, output: norm.y)
    guard let newPoints = CurveControlGeometry.inserting(newPoint, into: points) else {
      // A curve has one output per input. A click in an occupied input column
      // selects that point instead of adding a hidden duplicate knot.
      selectedPointIndex = points.indices.min {
        abs(points[$0].input - norm.x) < abs(points[$1].input - norm.x)
      }
      return
    }
    setControlPoints(newPoints)
    selectedPointIndex = newPoints.firstIndex(of: newPoint)
  }

  private func handlePointDrag(value: DragGesture.Value, pointIndex: Int, drawRect: CGRect) {
    guard let pointDrag, pointDrag.index == pointIndex,
      pointDrag.channel == selectedChannel,
      pointDrag.source == model.selection?.standardizedFileURL.path,
      drawRect.width > 0, drawRect.height > 0
    else { return }
    let norm = CurveControlGeometry.draggedPoint(
      from: pointDrag.point, translation: value.translation, size: drawRect.size)
    var points = currentControlPoints
    guard pointIndex < points.count else { return }
    let inputRange = CurveControlGeometry.inputRange(at: pointIndex, in: points)
    points[pointIndex] = CurvePoint(
      input: min(max(norm.input, inputRange.lowerBound), inputRange.upperBound),
      output: norm.output)
    setControlPoints(points)
  }

  private func finishPointDrag() {
    if let pointDrag {
      editingGestureAction("\(pointDrag.channel.rawValue) Curve", false)
    }
    pointDrag = nil
    isDraggingPoint = false
  }

  private func deletePoint(at index: Int) {
    var points = currentControlPoints
    guard points.count > 2, index < points.count else { return }
    let pt = points[index]
    if abs(pt.input) < 0.001 || abs(pt.input - 1.0) < 0.001 { return }
    points.remove(at: index)
    setControlPoints(points)
    if selectedPointIndex == index { selectedPointIndex = nil }
  }

  private func updatePointInput(at index: Int, value: Double) {
    var points = currentControlPoints
    guard index < points.count else { return }
    guard index > 0, index < points.count - 1 else { return }
    let range = CurveControlGeometry.inputRange(at: index, in: points)
    points[index] = CurvePoint(
      input: min(max(value, range.lowerBound), range.upperBound),
      output: points[index].output
    )
    setControlPoints(points)
  }

  private func updatePointOutput(at index: Int, value: Double) {
    var points = currentControlPoints
    guard index < points.count else { return }
    points[index] = CurvePoint(
      input: points[index].input,
      output: min(max(value, 0), 1)
    )
    setControlPoints(points)
  }
}

private struct CurvePointDrag {
  let point: CurvePoint
  let index: Int
  let channel: CurveChannel
  let source: String?
}

private struct CurveGraphIdentity: Hashable {
  let source: String?
  let channel: CurveChannel
}

enum CurveControlGeometry {
  static let minimumInputSpacing = 1.0 / 255

  static func inserting(_ point: CurvePoint, into points: [CurvePoint]) -> [CurvePoint]? {
    guard point.input > 0, point.input < 1,
      points.allSatisfy({ abs($0.input - point.input) >= minimumInputSpacing })
    else { return nil }
    return (points + [point]).sorted { $0.input < $1.input }
  }

  static func inputRange(at index: Int, in points: [CurvePoint]) -> ClosedRange<Double> {
    if index == 0 { return 0...0 }
    if index == points.count - 1 { return 1...1 }
    let lower = points[index - 1].input + minimumInputSpacing
    let upper = points[index + 1].input - minimumInputSpacing
    // Old or imported recipes can contain tighter spacing than the editor
    // allows. Preserve that input while still allowing its output to move.
    guard lower <= upper else { return points[index].input...points[index].input }
    return lower...upper
  }

  static func draggedPoint(
    from point: CurvePoint, translation: CGSize, size: CGSize
  ) -> CurvePoint {
    guard size.width > 0, size.height > 0 else { return point }
    return CurvePoint(
      input: min(max(point.input + translation.width / size.width, 0), 1),
      output: min(max(point.output - translation.height / size.height, 0), 1))
  }
}
