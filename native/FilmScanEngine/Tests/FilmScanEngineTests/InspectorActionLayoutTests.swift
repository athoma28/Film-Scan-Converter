import AppKit
import SwiftUI
import Testing

@testable import FilmScanConverterMac

@Suite("Inspector action layout", .serialized)
@MainActor
struct InspectorActionLayoutTests {
  @Test("Export actions stay inside narrow and wide inspectors with a column fallback")
  func exportActionsAdaptToWidth() async throws {
    _ = NSApplication.shared
    let window = NSWindow(
      contentRect: CGRect(x: -10_000, y: -10_000, width: 307, height: 180),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let hosting = NSHostingView(rootView: AnyView(exportActions(width: 307)))
    window.contentView = hosting
    window.makeKeyAndOrderFront(nil)
    defer {
      hosting.rootView = AnyView(EmptyView())
      window.contentView = nil
      window.close()
    }

    let defaultButtons = try await settledButtons(in: hosting)
    let defaultFrames = defaultButtons.map { alignmentFrame($0, in: hosting) }
    #expect(abs(defaultFrames[0].midY - defaultFrames[1].midY) < 2)
    #expect(defaultFrames[0].maxX <= defaultFrames[1].minX)
    expectButtonsWithinBounds(defaultFrames, width: 307)
    try captureIfRequested(hosting, name: "default-307")

    window.setContentSize(CGSize(width: 240, height: 180))
    hosting.rootView = AnyView(exportActions(width: 240))
    let narrow = try await settledButtons(in: hosting)
    let narrowFrames = narrow.map { alignmentFrame($0, in: hosting) }
    #expect(abs(narrowFrames[0].minX - narrowFrames[1].minX) < 2)
    #expect(narrowFrames[0].maxY <= narrowFrames[1].minY)
    expectButtonsWithinBounds(narrowFrames, width: 240)
    try captureIfRequested(hosting, name: "narrow-240")

    window.setContentSize(CGSize(width: 480, height: 180))
    hosting.rootView = AnyView(exportActions(width: 480))
    let wide = try await settledButtons(in: hosting)
    let wideFrames = wide.map { alignmentFrame($0, in: hosting) }
    #expect(abs(wideFrames[0].midY - wideFrames[1].midY) < 2)
    #expect(wideFrames[0].maxX <= wideFrames[1].minX)
    expectButtonsWithinBounds(wideFrames, width: 480)
    // Both row widths use the titles' ideal button widths instead of squeezing
    // the longer selected-export action into half the available row.
    #expect(abs(defaultFrames[0].width - wideFrames[0].width) < 2)
    #expect(abs(defaultFrames[1].width - wideFrames[1].width) < 2)
    try captureIfRequested(hosting, name: "wide-480")

    // A cancelled queue keeps its place in the inspector while synchronous
    // native work drains. Its longer disabled title must remain readable.
    window.setContentSize(CGSize(width: 307, height: 180))
    hosting.rootView = AnyView(cancellingActions(width: 307))
    let cancelled = try await settledButtons(in: hosting, disabled: true)
    #expect(cancelled.allSatisfy { !$0.isEnabled })
    expectButtonsWithinBounds(
      cancelled.map { alignmentFrame($0, in: hosting) }, width: 307)
    try captureIfRequested(hosting, name: "cancelling-307")
  }

  private let exportTitles = ["Export Selected (36 outputs)", "Export All"]

  private func exportActions(width: CGFloat) -> some View {
    InspectorActionRow {
      Button {
      } label: {
        Text(exportTitles[0]).frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)
      Button {
      } label: {
        Text(exportTitles[1]).frame(maxWidth: .infinity)
      }
      .buttonStyle(.bordered)
    }
    .frame(width: width, height: 180, alignment: .topLeading)
    .background(Color(nsColor: .controlBackgroundColor))
    .transaction { $0.disablesAnimations = true }
  }

  private func cancellingActions(width: CGFloat) -> some View {
    InspectorActionRow {
      Button("Add Selected (36)") {}
        .buttonStyle(.borderedProminent)
        .frame(maxWidth: .infinity)
        .disabled(true)
      Button("Cancelling…", role: .cancel) {}
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
        .disabled(true)
    }
    .frame(width: width, height: 180, alignment: .topLeading)
    .background(Color(nsColor: .controlBackgroundColor))
    .transaction { $0.disablesAnimations = true }
  }

  private func expectButtonsWithinBounds(_ frames: [CGRect], width: CGFloat) {
    for frame in frames {
      #expect(frame.width > 0 && frame.height > 0)
      #expect(frame.minX >= -1 && frame.maxX <= width + 1)
    }
  }

  private func captureIfRequested(_ view: NSView, name: String) throws {
    guard let path = ProcessInfo.processInfo.environment["FSC_INSPECTOR_ACTION_CAPTURE_DIRECTORY"]
    else { return }
    let directory = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: directory.appendingPathComponent(name).appendingPathExtension("png"))
  }

  private func alignmentFrame(_ button: NSButton, in root: NSView) -> CGRect {
    // AppKit's bezel and shadow extend beyond the control's layout frame. The
    // alignment rect, rather than raw NSButton bounds, is the containment edge.
    guard let parent = button.superview else { return .zero }
    return parent.convert(button.alignmentRect(forFrame: button.frame), to: root)
  }

  private func settledButtons(in root: NSView, disabled: Bool = false) async throws -> [NSButton] {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    var previousFrames: [CGRect] = []
    while ContinuousClock.now < deadline {
      root.layoutSubtreeIfNeeded()
      let buttons = descendants(of: root, as: NSButton.self)
        .filter { !$0.isHiddenOrHasHiddenAncestor }
      let frames = buttons.map { alignmentFrame($0, in: root) }
      if buttons.count == 2, frames == previousFrames,
        buttons.allSatisfy({ $0.isEnabled != disabled }),
        frames.allSatisfy({ $0.width > 0 && $0.height > 0 })
      {
        return buttons
      }
      previousFrames = frames
      try await Task.sleep(for: .milliseconds(30))
    }
    let diagnostics = descendants(of: root, as: NSButton.self).map { button in
      "title=\(button.title), identifier=\(String(describing: button.accessibilityIdentifier())), "
        + "AX title=\(String(describing: button.accessibilityTitle())), "
        + "AX label=\(String(describing: button.accessibilityLabel())), "
        + "alignment frame=\(alignmentFrame(button, in: root)), hidden=\(button.isHiddenOrHasHiddenAncestor)"
    }.joined(separator: "\n")
    throw LayoutError.buttonsDidNotSettle(diagnostics)
  }

  private func descendants<View: NSView>(of root: NSView, as type: View.Type) -> [View] {
    ((root as? View).map { [$0] } ?? [])
      + root.subviews.flatMap { descendants(of: $0, as: type) }
  }

  private enum LayoutError: Error { case buttonsDidNotSettle(String) }
}
