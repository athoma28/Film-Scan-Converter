import AppKit
import CoreFoundation
import FilmScanEngine
import Observation
import SwiftUI
import Testing

@testable import FilmScanConverterMac

@Suite("Inspector control work reuse", .serialized)
@MainActor
struct InspectorWorkReuseTests {
  @Test("Collapsed sections defer controls and reveal the latest values when expanded")
  func collapsedContentStaysDormant() async throws {
    let state = InspectorValueState()
    let probe = InspectorConstructionProbe()
    let fixture = try HostedInspector(
      InspectorSection(
        "Deferred controls", systemImage: "slider.horizontal.3", defaultExpanded: false
      ) {
        observedValue(state, probe: probe)
      })
    defer { fixture.close() }
    try await fixture.settle()
    #expect(probe.values.isEmpty)
    let initialCollapsed = try fixture.snapshot()

    state.value = 0.25
    try await fixture.settle()
    #expect(probe.values.isEmpty)
    #expect(try fixture.snapshot() == initialCollapsed)
    try await fixture.pressHeader()
    try await waitUntil { probe.values.last == 0.25 }
    try await fixture.settle()
    let firstExpanded = try fixture.snapshot()
    #expect(firstExpanded != initialCollapsed)

    try await fixture.pressHeader()
    try await fixture.settle()
    let buildsWhenCollapsed = probe.values.count
    let collapsed = try fixture.snapshot()
    state.value = 0.75
    try await fixture.settle()
    #expect(probe.values.count == buildsWhenCollapsed)
    #expect(try fixture.snapshot() == collapsed)

    try await fixture.pressHeader()
    try await waitUntil { probe.values.last == 0.75 }
    try await fixture.settle()
    #expect(try fixture.snapshot() != firstExpanded)
  }

  @Test("Completed clipping statistics update without reconstructing tone controls")
  func clippingRefreshLeavesControlsAlone() async throws {
    let input = try #require(
      Bundle.module.url(
        forResource: "input", withExtension: "png", subdirectory: "Fixtures/decode_png8"))
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("fsc-inspector-reuse-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = AppModel(profileStore: ProfileStore(baseDirectory: directory))
    model.importFiles([input])
    try await waitUntil {
      model.hasPreviewImage && !model.isLoading && !model.isRendering
        && model.previewStatisticsRevision == model.publishedRenderRevision
    }
    model.setFilmBase(.slide)
    try await waitUntil {
      !model.isRendering && model.previewStatisticsRevision == model.publishedRenderRevision
    }
    let initialStatistics = model.previewStatistics
    let probe = InspectorConstructionProbe()
    let fixture = try HostedInspector(
      InspectorSection("Tone controls", systemImage: "sun.max") {
        toneControls(model, probe: probe)
      })
    defer {
      fixture.close()
      model.selection = nil
      model.loadSelection()
    }
    try await fixture.settle()

    let gate = InspectorStatisticsGate()
    model.previewStatisticsCompletionHook = { await gate.hold() }
    defer {
      model.previewStatisticsCompletionHook = nil
      gate.release()
    }
    model.setExposureEV(4)
    try await waitUntil { gate.isHeld && !model.isRendering }
    try await fixture.settle()
    #expect(probe.values.last == 4)
    #expect(model.previewStatistics == initialStatistics)
    let buildsBeforeStatistics = probe.values.count
    let bitmapBeforeStatistics = try fixture.snapshot()

    gate.release()
    try await waitUntil { model.previewStatisticsRevision == model.publishedRenderRevision }
    try await fixture.settle()
    #expect(model.previewStatistics != initialStatistics)
    #expect(probe.values.count == buildsBeforeStatistics)
    #expect(try fixture.snapshot() != bitmapBeforeStatistics)
  }

  private func observedValue(_ state: InspectorValueState, probe: InspectorConstructionProbe)
    -> some View
  {
    probe.values.append(state.value)
    return Text("Value \(String(format: "%.2f", state.value))")
  }

  private func toneControls(_ model: AppModel, probe: InspectorConstructionProbe) -> some View {
    probe.values.append(model.parameters.photoAdjustments.exposureEV)
    return VStack(alignment: .leading) {
      AdjustmentSlider(
        "Exposure",
        value: Binding(
          get: { model.parameters.photoAdjustments.exposureEV },
          set: { model.setExposureEV($0) }),
        range: -4...4, neutral: 0, valueFormat: "%.2f")
      InspectorClippingReadout(model: model)
    }
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while !condition() {
      try #require(ContinuousClock.now < deadline)
      try await Task.sleep(for: .milliseconds(10))
    }
  }
}

@MainActor
@Observable
private final class InspectorValueState {
  var value = 0.0
}

@MainActor
private final class InspectorConstructionProbe {
  var values: [Double] = []
}

@MainActor
private final class InspectorStatisticsGate {
  var isHeld: Bool { continuation != nil }
  private var continuation: CheckedContinuation<Void, Never>?

  func hold() async {
    await withCheckedContinuation { continuation = $0 }
  }

  func release() {
    continuation?.resume()
    continuation = nil
  }
}

@MainActor
private final class HostedInspector {
  let window: NSWindow
  let hosting: NSHostingView<AnyView>
  private let previousActivationPolicy: NSApplication.ActivationPolicy

  init(_ content: some View) throws {
    let application = NSApplication.shared
    previousActivationPolicy = application.activationPolicy()
    try #require(application.setActivationPolicy(.regular))
    window = NSWindow(
      contentRect: CGRect(x: -10_000, y: -10_000, width: 345, height: 240),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    hosting = NSHostingView(
      rootView: AnyView(
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .transaction { $0.disablesAnimations = true }))
    hosting.appearance = NSAppearance(named: .darkAqua)
    window.appearance = hosting.appearance
    window.contentView = hosting
    window.center()
    window.makeKeyAndOrderFront(nil)
    application.activate(ignoringOtherApps: true)
  }

  func pressHeader() async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while !NSApplication.shared.isActive || !window.isKeyWindow {
      try #require(
        ContinuousClock.now < deadline,
        "Inspector window did not become active: \(activationDescription)")
      // A preceding native test can still be restoring its activation policy
      // when this fixture is initialized. Retry on AppKit's run loop rather
      // than depending on the first activation request from the async test.
      performInNativeRunLoop {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        self.window.makeKeyAndOrderFront(nil)
        application.activate(ignoringOtherApps: true)
      }
      try await settle()
    }
    // The section is pinned to the top of this fixed-size fixture. Its header
    // has 11-point padding; use a point inside the full-width button label.
    try sendMouse(.leftMouseDown, at: CGPoint(x: 100, y: 20))
    try await settle()
    try sendMouse(.leftMouseUp, at: CGPoint(x: 100, y: 20))
    try await settle()
  }

  private var activationDescription: String {
    "appActive=\(NSApplication.shared.isActive) "
      + "activationPolicy=\(NSApplication.shared.activationPolicy().rawValue) "
      + "windowKey=\(window.isKeyWindow) canBecomeKey=\(window.canBecomeKey) "
      + "visible=\(window.isVisible) frame=\(window.frame)"
  }

  func snapshot() throws -> Data {
    let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
    return try #require(bitmap.representation(using: .png, properties: [:]))
  }

  private func sendMouse(_ kind: NSEvent.EventType, at topLeftPoint: CGPoint) throws {
    let local = CGPoint(
      x: topLeftPoint.x,
      y: hosting.isFlipped ? topLeftPoint.y : hosting.bounds.height - topLeftPoint.y)
    let event = try #require(
      NSEvent.mouseEvent(
        with: kind, location: hosting.convert(local, to: nil), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    performInNativeRunLoop {
      NSApplication.shared.sendEvent(event)
      NSApplication.shared.updateWindows()
    }
  }

  func settle() async throws {
    for _ in 0..<4 {
      processPendingEvents()
      hosting.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func close() {
    hosting.rootView = AnyView(EmptyView())
    window.contentView = nil
    window.close()
    NSApplication.shared.setActivationPolicy(previousActivationPolicy)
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
        application.updateWindows()
      }
    }
  }
}
