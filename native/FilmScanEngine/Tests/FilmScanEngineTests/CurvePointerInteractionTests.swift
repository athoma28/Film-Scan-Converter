import AppKit
import CoreFoundation
import FilmScanEngine
import SwiftUI
import Testing

@testable import FilmScanConverterMac

@Suite("Native curve pointer interaction", .serialized)
@MainActor
struct CurvePointerInteractionTests {
  @Test("Native point drags preserve the grab offset, undo together, and reject stale scan input")
  func nativeCurvePointer() async throws {
    let application = NSApplication.shared
    let previousPolicy = application.activationPolicy()
    try #require(application.setActivationPolicy(.regular))
    defer { application.setActivationPolicy(previousPolicy) }
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 320, height: 410),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.center()
    defer { window.close() }
    // Keep the foreground window and activation policy for both cases. Closing
    // the helper's last window between cases schedules a competing focus change.
    for count in [2, 5] {
      print("CURVE_POINTER_CASE destinationPoints=\(count)")
      do {
        try await exercisePointer(destinationPointCount: count, window: window)
      } catch is ExpectationFailedError {
        // A required assertion already recorded this failure. Exercise the
        // other destination with an independent model and hosting view.
      } catch {
        Issue.record(error, "Curve pointer destination with \(count) points")
      }
    }
  }

  private func exercisePointer(destinationPointCount: Int, window: NSWindow) async throws {
    let application = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("fsc-curve-pointer-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fixture = try #require(
      Bundle.module.url(
        forResource: "input", withExtension: "png", subdirectory: "Fixtures/decode_png8"))
    let first = directory.appendingPathComponent("first.png")
    let second = directory.appendingPathComponent("second.png")
    try FileManager.default.copyItem(at: fixture, to: first)
    try FileManager.default.copyItem(at: fixture, to: second)
    let model = AppModel(settingsStore: PerFileSettingsStore(baseDirectory: directory))
    let dispatchState = CurvePointerDispatchState(caseName: "destination-\(destinationPointCount)")
    {
      model.selection?.lastPathComponent ?? "nil"
    }
    func sendMouse(
      _ kind: NSEvent.EventType, at point: CGPoint, hosting: NSView, window: NSWindow
    ) async throws {
      try await self.sendMouse(
        kind, at: point, hosting: hosting, window: window, state: dispatchState)
    }
    model.importFiles([first, second])
    model.selection = first
    model.loadSelection()
    try await waitUntil("first scan") {
      model.previewImage != nil && !model.isLoading && !model.isRendering
    }
    model.setFilmBase(.slide)
    let points = [
      CurvePoint(input: 0, output: 0), CurvePoint(input: 0.5, output: 0.5),
      CurvePoint(input: 1, output: 1),
    ]
    model.setCurveControlPoints(points)
    let initial = model.parameters
    let hosting = NSHostingView(
      rootView: AnyView(
        IntegratedCurvesView(model: model)
          .environment(\.editingGestureAction) { name, active in
            dispatchState.trace(
              "gesture name=\(name) active=\(active) points=\(model.parameters.curveControlPoints)")
            model.editingGestureChanged(name, isEditing: active)
          }
          .environment(\.adjustmentEditingSource) { model.selection?.standardizedFileURL.path }
          .padding(20)
          .transaction { $0.disablesAnimations = true }))
    hosting.appearance = NSAppearance(named: .darkAqua)
    window.appearance = hosting.appearance
    window.contentView = hosting
    defer {
      dispatchState.isTearingDown = true
      if dispatchState.isMouseDown {
        // Teardown must close an interrupted native sequence before its host
        // disappears, even when the assertion failed before the normal mouse-up.
        if let event = NSEvent.mouseEvent(
          with: .leftMouseUp, location: dispatchState.lastWindowPoint, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 0)
        {
          dispatchState.trace("teardown mouse-up start")
          application.sendEvent(event)
          dispatchState.isMouseDown = false
          application.updateWindows()
          dispatchState.trace("teardown mouse-up end")
        } else {
          Issue.record("Could not construct cleanup mouse-up for interrupted curve drag")
        }
      }
      hosting.rootView = AnyView(EmptyView())
      window.contentView = nil
      model.selection = nil
      model.loadSelection()
    }
    try await prepareForMouseDown(in: window, state: dispatchState)
    let graph = try graphRectangle(
      in: hosting, captureSuffix: "destination-\(destinationPointCount)-initial")
    let drawRect = graph.insetBy(dx: 9, dy: 9)
    let center = CGPoint(x: drawRect.midX, y: drawRect.midY)
    // Grab away from the marker's center. This offset must survive every sample.
    let start = CGPoint(x: center.x + 3, y: center.y + 2)
    let end = CGPoint(x: start.x + 23, y: start.y - 17)
    try await sendMouse(.leftMouseDown, at: start, hosting: hosting, window: window)
    try await settle(hosting, window: window)
    let intermediate = CGPoint(x: start.x + 11, y: start.y - 8)
    try await sendMouse(.leftMouseDragged, at: intermediate, hosting: hosting, window: window)
    try await waitUntil("first curve drag sample") {
      model.parameters.curveControlPoints != points
    }
    let intermediatePoints = model.parameters.curveControlPoints
    try #require(intermediatePoints.count == 3)
    #expect(abs(intermediatePoints[1].input - (0.5 + 11 / drawRect.width)) < 0.006)
    #expect(abs(intermediatePoints[1].output - (0.5 + 8 / drawRect.height)) < 0.006)
    try await sendMouse(.leftMouseDragged, at: end, hosting: hosting, window: window)
    try await waitUntil("second curve drag sample") {
      model.parameters.curveControlPoints != intermediatePoints
    }
    try await sendMouse(.leftMouseUp, at: end, hosting: hosting, window: window)
    try await settle(hosting, window: window)
    let dragged = model.parameters.curveControlPoints
    try #require(dragged.count == 3, "Ending a point drag must not add a graph point")
    #expect(abs(dragged[1].input - (0.5 + 23 / drawRect.width)) < 0.006)
    #expect(abs(dragged[1].output - (0.5 + 17 / drawRect.height)) < 0.006)
    #expect(model.undoActionName == "RGB Curve")
    let finalDragParameters = model.parameters
    model.undo()
    #expect(model.parameters == initial)
    model.redo()
    #expect(model.parameters == finalDragParameters)
    model.undo()
    #expect(model.parameters == initial)
    try await settle(hosting, window: window)

    // First observe the midpoint's selected appearance, then select an endpoint.
    // The occupied-column click must restore that visible selection, not merely
    // leave the point array unchanged while doing nothing.
    let selectionGraph = try graphRectangle(
      in: hosting, captureSuffix: "destination-\(destinationPointCount)-selection-reference")
    let selectionDrawRect = selectionGraph.insetBy(dx: 9, dy: 9)
    let midpoint = CGPoint(x: selectionDrawRect.midX, y: selectionDrawRect.midY)
    let selectedBrightness = try markerBrightness(
      in: hosting, at: midpoint, captureSuffix: "destination-\(destinationPointCount)-selected")
    // Click the graph inside the endpoint's input column and outside its hit
    // target so setup doesn't depend on the marker's single/double-tap timing.
    let firstEndpoint = CGPoint(x: selectionDrawRect.minX - 2, y: selectionDrawRect.maxY - 24)
    try await sendMouse(.leftMouseDown, at: firstEndpoint, hosting: hosting, window: window)
    try await settle(hosting, window: window)
    try await sendMouse(.leftMouseUp, at: firstEndpoint, hosting: hosting, window: window)
    try await settle(hosting, window: window)
    let deselectedGraph = try graphRectangle(
      in: hosting, captureSuffix: "destination-\(destinationPointCount)-endpoint-selection")
    let deselectedMidpoint = CGPoint(x: deselectedGraph.midX, y: deselectedGraph.midY)
    var deselectedBrightness = selectedBrightness
    try await waitUntil(
      "midpoint marker deselection",
      diagnostic: { "selected=\(selectedBrightness) latest=\(deselectedBrightness)" },
      ready: {
        deselectedBrightness = try markerBrightness(
          in: hosting, at: deselectedMidpoint,
          captureSuffix: "destination-\(destinationPointCount)-deselected")
        return selectedBrightness - deselectedBrightness > 0.02
      })
    try #require(
      selectedBrightness - deselectedBrightness > 0.02,
      "Selecting the endpoint must visibly remove the midpoint marker's selection emphasis")
    #expect(model.parameters.curveControlPoints == points)

    // Same input as the midpoint, distinctly different output and outside its
    // hit target: this exercises occupied-column selection rather than point tap.
    let occupiedDrawRect = deselectedGraph.insetBy(dx: 9, dy: 9)
    let occupiedColumn = CGPoint(
      x: occupiedDrawRect.midX, y: occupiedDrawRect.maxY - occupiedDrawRect.height * 0.2)
    try await sendMouse(.leftMouseDown, at: occupiedColumn, hosting: hosting, window: window)
    try await settle(hosting, window: window)
    try await sendMouse(.leftMouseUp, at: occupiedColumn, hosting: hosting, window: window)
    try await settle(hosting, window: window)
    #expect(model.parameters.curveControlPoints == points)
    let reselectedGraph = try graphRectangle(
      in: hosting, captureSuffix: "destination-\(destinationPointCount)-occupied-selection")
    var reselectedBrightness = deselectedBrightness
    try await waitUntil(
      "occupied-column marker selection",
      diagnostic: {
        "selected=\(selectedBrightness) deselected=\(deselectedBrightness) latest=\(reselectedBrightness)"
      },
      ready: {
        reselectedBrightness = try markerBrightness(
          in: hosting, at: CGPoint(x: reselectedGraph.midX, y: reselectedGraph.midY),
          captureSuffix: "destination-\(destinationPointCount)-reselected")
        return abs(reselectedBrightness - selectedBrightness)
          < (selectedBrightness - deselectedBrightness) * 0.25
      })
    #expect(
      abs(reselectedBrightness - selectedBrightness)
        < (selectedBrightness - deselectedBrightness) * 0.25,
      "An occupied-column click must restore the midpoint's selected appearance")

    // Begin at index 3 of A, then switch to B while down. Two destination knots
    // exercise removal of the dragged child; five retain a valid index so an
    // index-bounds check alone cannot reject input belonging to another source.
    let fivePoints = [
      CurvePoint(input: 0, output: 0), CurvePoint(input: 0.25, output: 0.25),
      CurvePoint(input: 0.5, output: 0.5), CurvePoint(input: 0.75, output: 0.75),
      CurvePoint(input: 1, output: 1),
    ]
    model.setCurveControlPoints(fivePoints)
    try await settle(hosting, window: window)
    // Showing the selected point's value fields can change the constrained
    // graph's layout. Resolve the displayed geometry again before each drag.
    let fivePointDrawRect = try graphRectangle(
      in: hosting, captureSuffix: "destination-\(destinationPointCount)-five-points"
    )
    .insetBy(dx: 9, dy: 9)
    let upperPoint = CGPoint(
      x: fivePointDrawRect.minX + fivePointDrawRect.width * 0.75,
      y: fivePointDrawRect.maxY - fivePointDrawRect.height * 0.75)
    try await sendMouse(.leftMouseDown, at: upperPoint, hosting: hosting, window: window)
    try await settle(hosting, window: window)
    try await sendMouse(
      .leftMouseDragged, at: CGPoint(x: upperPoint.x + 10, y: upperPoint.y - 10),
      hosting: hosting, window: window)
    try await waitUntil("second drag begins") { model.parameters.curveControlPoints != fivePoints }
    model.selection = second
    model.loadSelection()
    // The new source must finish loading while the drag is held. Correction
    // renders can be superseded by the destination edits and needn't finish
    // before the stale events reach the replacement curve.
    let loadDeadline = ContinuousClock.now.advanced(by: .seconds(30))
    while model.isLoading {
      try #require(ContinuousClock.now < loadDeadline, "Timed out loading the second scan")
      try await Task.sleep(for: .milliseconds(20))
    }
    try #require(
      model.selection == second && model.previewSourceKind == .standardThumbnail,
      "The destination scan must have a decoded preview source")
    dispatchState.trace("second scan loaded rendering=\(model.isRendering)")
    model.setFilmBase(.slide)
    model.setCurveControlPoints(destinationPointCount == 5 ? fivePoints : [points[0], points[2]])
    let secondBefore = model.parameters
    try #require(secondBefore.curveControlPoints.count == destinationPointCount)
    try await settle(hosting, window: window)
    try await sendMouse(
      .leftMouseDragged, at: CGPoint(x: upperPoint.x + 35, y: upperPoint.y - 30),
      hosting: hosting, window: window)
    try await sendMouse(
      .leftMouseUp, at: CGPoint(x: upperPoint.x + 35, y: upperPoint.y - 30),
      hosting: hosting, window: window)
    try await settle(hosting, window: window)
    #expect(model.parameters == secondBefore)

    let secondDrawRect = try graphRectangle(
      in: hosting, captureSuffix: "destination-\(destinationPointCount)-second-scan"
    )
    .insetBy(dx: 9, dy: 9)
    let endpoint = CGPoint(x: secondDrawRect.minX + 1, y: secondDrawRect.maxY - 1)
    let endpointMoved = CGPoint(x: endpoint.x, y: endpoint.y - 24)
    try await sendMouse(.leftMouseDown, at: endpoint, hosting: hosting, window: window)
    try await settle(hosting, window: window)
    try await sendMouse(.leftMouseDragged, at: endpointMoved, hosting: hosting, window: window)
    try await waitUntil("fresh drag on second scan") {
      model.parameters.curveControlPoints != secondBefore.curveControlPoints
    }
    try await sendMouse(.leftMouseUp, at: endpointMoved, hosting: hosting, window: window)
    try await settle(hosting, window: window)
    #expect(model.parameters.curveControlPoints.count == destinationPointCount)
    #expect(model.parameters.curveControlPoints[0].input == 0)
    #expect(abs(model.parameters.curveControlPoints[0].output - 24 / secondDrawRect.height) < 0.006)
    model.undo()
    #expect(model.parameters == secondBefore)
    try await model.flushSettings()
  }

  /// Locate the production graph in its rendered host, rather than assuming
  /// font-dependent toolbar heights. The neutral graph background occupies
  /// more than half of each interior row and is distinct from the dark panel.
  private func graphRectangle(in hosting: NSView, captureSuffix: String? = nil) throws -> CGRect {
    hosting.layoutSubtreeIfNeeded()
    let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
    if let capturePath = ProcessInfo.processInfo.environment["FSC_CURVE_POINTER_CAPTURE_PATH"],
      let data = bitmap.representation(using: .png, properties: [:])
    {
      let baseURL = URL(fileURLWithPath: capturePath)
      let captureURL =
        captureSuffix.map {
          baseURL.deletingPathExtension().appendingPathExtension("\($0).png")
        } ?? baseURL
      try data.write(to: captureURL)
    }
    // SwiftUI's grayscale is color-managed. Find the dominant neutral shade
    // instead of assuming its encoded bitmap value equals the source literal.
    var shades: [Int: Int] = [:]
    var pixels: [[Int?]] = []
    for y in 0..<bitmap.pixelsHigh {
      var row: [Int?] = []
      for x in 0..<bitmap.pixelsWide {
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
          color.redComponent > 0.1, color.redComponent < 0.6,
          abs(color.redComponent - color.greenComponent) < 0.005,
          abs(color.redComponent - color.blueComponent) < 0.005
        else {
          row.append(nil)
          continue
        }
        let shade = Int((color.redComponent * 255).rounded())
        shades[shade, default: 0] += 1
        row.append(shade)
      }
      pixels.append(row)
    }
    let graphShade = try #require(shades.max { $0.value < $1.value }?.key)
    var matchingRows: [(y: Int, lower: Int, upper: Int)] = []
    for y in 0..<bitmap.pixelsHigh {
      var columns: [Int] = []
      for x in 0..<bitmap.pixelsWide {
        if pixels[y][x] == graphShade { columns.append(x) }
      }
      if columns.count > bitmap.pixelsWide / 2,
        let lower = columns.first, let upper = columns.last
      {
        matchingRows.append((y, lower, upper))
      }
    }
    let first = try #require(matchingRows.first, "Rendered curve graph was not found")
    let last = try #require(matchingRows.last)
    let left = try #require(matchingRows.map(\.lower).min())
    let right = try #require(matchingRows.map(\.upper).max())
    let scaleX = hosting.bounds.width / Double(bitmap.pixelsWide)
    let scaleY = hosting.bounds.height / Double(bitmap.pixelsHigh)
    let rect = CGRect(
      x: Double(left) * scaleX, y: Double(first.y) * scaleY,
      width: Double(right - left + 1) * scaleX, height: Double(last.y - first.y + 1) * scaleY)
    try #require(abs(rect.width - rect.height) < 4, "Curve graph must be square: \(rect)")
    return rect
  }

  /// A local rendered oracle: selected markers have a larger ring and halo.
  /// Compare the same marker across selections so panel colors and other text
  /// cannot satisfy the assertion. Twenty points include its complete halo.
  private func markerBrightness(
    in hosting: NSView, at topLeftPoint: CGPoint, captureSuffix: String
  ) throws -> Double {
    hosting.layoutSubtreeIfNeeded()
    // Cache the full host, just as graphRectangle does. Asking the SwiftUI
    // layer-backed host to cache only a subregion can leave subsequent full
    // captures black; crop the immutable bitmap instead of the hosted view.
    let full = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
    hosting.cacheDisplay(in: hosting.bounds, to: full)
    let scaleX = Double(full.pixelsWide) / hosting.bounds.width
    let scaleY = Double(full.pixelsHigh) / hosting.bounds.height
    let region = CGRect(
      x: (topLeftPoint.x - 10) * scaleX, y: (topLeftPoint.y - 10) * scaleY,
      width: 20 * scaleX, height: 20 * scaleY
    ).integral
    try #require(
      CGRect(x: 0, y: 0, width: full.pixelsWide, height: full.pixelsHigh).contains(region))
    let cropped = try #require(full.cgImage?.cropping(to: region))
    let bitmap = NSBitmapImageRep(cgImage: cropped)
    if let capturePath = ProcessInfo.processInfo.environment["FSC_CURVE_POINTER_CAPTURE_PATH"],
      let png = bitmap.representation(using: .png, properties: [:])
    {
      let url = URL(fileURLWithPath: capturePath).deletingPathExtension()
        .appendingPathExtension("\(captureSuffix).png")
      try png.write(to: url)
    }
    var total = 0.0
    for y in 0..<bitmap.pixelsHigh {
      for x in 0..<bitmap.pixelsWide {
        let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        total += (color.redComponent + color.greenComponent + color.blueComponent) / 3
      }
    }
    return total / Double(bitmap.pixelsWide * bitmap.pixelsHigh)
  }

  private func sendMouse(
    _ kind: NSEvent.EventType, at topLeftPoint: CGPoint, hosting: NSView, window: NSWindow,
    state: CurvePointerDispatchState
  ) async throws {
    let application = NSApplication.shared
    if kind == .leftMouseDown {
      try await prepareForMouseDown(in: window, state: state)
    }
    try #require(
      hasPointerFocus(in: window),
      "Curve input lost its active/key window before \(kind); held gesture input cannot be validated"
    )
    let local = CGPoint(
      x: topLeftPoint.x,
      y: hosting.isFlipped ? topLeftPoint.y : hosting.bounds.height - topLeftPoint.y)
    let point = hosting.convert(local, to: nil)
    let event = try #require(
      NSEvent.mouseEvent(
        with: kind, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    state.sequence += 1
    let sequence = state.sequence
    let hitPoint = hosting.superview.map { hosting.convert(local, to: $0) } ?? local
    let hit = hosting.hitTest(hitPoint).map { String(describing: type(of: $0)) } ?? "nil"
    state.trace(
      "dispatch \(sequence) queued kind=\(kind.rawValue) local=\(local) windowPoint=\(point) key=\(window.isKeyWindow) active=\(NSApplication.shared.isActive) hit=\(hit)"
    )
    var completed = false
    var dispatchError: (any Error)?
    performInNativeRunLoop {
      guard !state.isTearingDown else {
        state.trace("dispatch \(sequence) skipped after teardown began")
        return
      }
      state.trace(
        "dispatch \(sequence) start kind=\(kind.rawValue) key=\(window.isKeyWindow) active=\(NSApplication.shared.isActive)"
      )
      do {
        try #require(
          hasPointerFocus(in: window),
          "Curve input lost its active/key window while dispatching \(kind)")
      } catch {
        dispatchError = error
        completed = true
        return
      }
      state.lastWindowPoint = point
      if kind == .leftMouseDown { state.isMouseDown = true }
      application.sendEvent(event)
      if kind == .leftMouseUp { state.isMouseDown = false }
      state.trace("dispatch \(sequence) end")
      application.updateWindows()
      completed = true
    }
    if !completed {
      try await waitUntil("native curve event dispatch \(sequence)") { completed }
    }
    state.trace("dispatch \(sequence) completed=\(completed)")
    if let dispatchError { throw dispatchError }
  }

  private func hasPointerFocus(in window: NSWindow) -> Bool {
    NSApplication.shared.isActive && window.isKeyWindow
      && NSWorkspace.shared.frontmostApplication?.processIdentifier
        == ProcessInfo.processInfo.processIdentifier
  }

  private func prepareForMouseDown(in window: NSWindow, state: CurvePointerDispatchState)
    async throws
  {
    let application = NSApplication.shared
    var focusedSince: ContinuousClock.Instant?
    func focusDescription() -> String {
      let owner = NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"
      return "\(state.caseName) before event \(state.sequence + 1) "
        + "frontmost=\(owner) active=\(application.isActive) hidden=\(application.isHidden) "
        + "window=\(window.windowNumber) visible=\(window.isVisible) activeSpace=\(window.isOnActiveSpace) "
        + "keyWindow=\(application.keyWindow?.windowNumber ?? -1) modalWindow=\(application.modalWindow?.windowNumber ?? -1)"
    }
    try await waitUntil(
      "stable foreground curve window", diagnostic: focusDescription,
      ready: {
        // AppKit in the Swift test helper and the workspace can report the new
        // foreground owner on different event-loop turns. Let the pending focus
        // events drain before beginning a sequence that cannot be reactivated.
        if hasPointerFocus(in: window) {
          let start = focusedSince ?? .now
          focusedSince = start
          return start.duration(to: .now) >= .milliseconds(120)
        }
        state.trace("acquiring focus \(focusDescription())")
        focusedSince = nil
        // Swift Testing does not run NSApplication.run(). Issue these AppKit
        // requests on the native loop that processes their focus events.
        performInNativeRunLoop {
          if application.isHidden { application.unhide(nil) }
          if !application.isActive
            || NSWorkspace.shared.frontmostApplication?.processIdentifier
              != ProcessInfo.processInfo.processIdentifier
          {
            application.activate(ignoringOtherApps: true)
          }
          window.makeKeyAndOrderFront(nil)
        }
        return false
      })
  }

  private func settle(_ hosting: NSView, window: NSWindow) async throws {
    for _ in 0..<3 {
      try await Task.sleep(for: .milliseconds(20))
      processPendingEvents()
      hosting.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
    }
  }

  private func waitUntil(
    _ label: String, diagnostic: () -> String = { "" }, ready: () throws -> Bool
  ) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while true {
      processPendingEvents()
      if try ready() { return }
      try #require(
        ContinuousClock.now < deadline, "Timed out waiting for \(label). \(diagnostic())")
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  private func performInNativeRunLoop(_ action: @escaping @MainActor () -> Void) {
    CFRunLoopPerformBlock(CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue) {
      MainActor.assumeIsolated { action() }
    }
    CFRunLoopRunInMode(.defaultMode, 0.005, false)
  }

  private func processPendingEvents() {
    performInNativeRunLoop {
      let application = NSApplication.shared
      for _ in 0..<32 {
        guard
          let event = application.nextEvent(
            matching: .any, until: Date(timeIntervalSinceNow: 0.001),
            inMode: .default, dequeue: true)
        else { break }
        application.sendEvent(event)
      }
      // SwiftUI can invalidate the window after dispatch has left the queue.
      application.updateWindows()
    }
  }
}

@MainActor
private final class CurvePointerDispatchState {
  let caseName: String
  let source: () -> String
  let tracing = ProcessInfo.processInfo.environment["FSC_CURVE_POINTER_TRACE"] == "1"
  var sequence = 0
  var isMouseDown = false
  var lastWindowPoint = CGPoint.zero
  var isTearingDown = false

  init(caseName: String, source: @escaping () -> String) {
    self.caseName = caseName
    self.source = source
  }

  func trace(_ message: String) {
    guard tracing else { return }
    // Write immediately so a stopped native loop cannot hide buffered evidence.
    let line =
      "CURVE_POINTER_TRACE \(caseName) t=\(ProcessInfo.processInfo.systemUptime) source=\(source()) \(message)\n"
    FileHandle.standardError.write(Data(line.utf8))
  }
}
