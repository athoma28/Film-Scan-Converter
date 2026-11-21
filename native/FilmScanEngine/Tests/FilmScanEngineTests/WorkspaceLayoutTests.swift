import AppKit
import FilmScanEngine
import SwiftUI
import Testing

@testable import FilmScanConverterMac

@Suite("Workspace panels", .serialized)
@MainActor
struct WorkspaceLayoutTests {
  @Test("Focus restores each prior sidebar and inspector combination")
  func focusRestoresPanelArrangement() {
    let sidebarStates: [NavigationSplitViewVisibility] = [.all, .detailOnly, .automatic]
    for sidebar in sidebarStates {
      for inspector in [false, true] {
        let workspace = WorkspaceLayout()
        workspace.sidebarVisibility = sidebar
        workspace.inspectorVisible = inspector

        workspace.toggleFocus()
        #expect(workspace.isFocused)
        #expect(workspace.sidebarVisibility == .detailOnly)
        #expect(!workspace.inspectorVisible)

        workspace.toggleFocus()
        #expect(!workspace.isFocused)
        #expect(workspace.sidebarVisibility == sidebar)
        #expect(workspace.inspectorVisible == inspector)
      }
    }
  }

  @Test("Opening the inspector leaves focus and restores the prior sidebar")
  func inspectorCommandLeavesFocus() {
    for sidebar in [NavigationSplitViewVisibility.all, .detailOnly] {
      for inspector in [false, true] {
        let workspace = WorkspaceLayout()
        workspace.sidebarVisibility = sidebar
        workspace.inspectorVisible = inspector
        workspace.toggleFocus()

        workspace.toggleInspector()
        #expect(!workspace.isFocused)
        #expect(workspace.sidebarVisibility == sidebar)
        #expect(workspace.inspectorVisible)

        workspace.toggleInspector()
        #expect(!workspace.inspectorVisible)
        #expect(workspace.sidebarVisibility == sidebar)

        workspace.toggleFocus()
        workspace.toggleFocus()
        #expect(!workspace.inspectorVisible)
        #expect(workspace.sidebarVisibility == sidebar)
      }
    }
  }

  @Test(
    "Native inspector resizes and collapses while preserving preview state at minimum window size",
    arguments: [1, 12])
  func hostedInspectorPreservesPreview(selectionCount: Int) async throws {
    let identifier = "fsc-workspace-layout-\(UUID().uuidString)"
    let preferences = try #require(UserDefaults(suiteName: identifier))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(identifier)
    defer {
      preferences.removePersistentDomain(forName: identifier)
      try? FileManager.default.removeItem(at: directory)
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let input = directory.appendingPathComponent("layout.png")
    // Large enough to pan at 200%, with no private scan or optional RAW corpus.
    let pixels: [UInt16] = (0..<2_880_000).map { channelIndex in
      let index: Int = channelIndex / 3
      let x: Int = index % 1_200
      let y: Int = index / 1_200
      let horizontal: Int = x * 30
      let vertical: Int = y * 10
      let sample: Int = 10_000 + horizontal + vertical
      return UInt16(sample)
    }
    try UInt16Image(width: 1_200, height: 800, channels: 3, pixels: pixels)
      .write(to: input, format: .png, parameters: ExportParameters())
    var inputs = [input]
    for index in 1..<selectionCount {
      let copy = directory.appendingPathComponent("roll-scan-\(index).png")
      try FileManager.default.copyItem(at: input, to: copy)
      inputs.append(copy)
    }
    let model = AppModel(
      profileStore: ProfileStore(baseDirectory: directory.appendingPathComponent("profiles")),
      settingsStore: PerFileSettingsStore(
        baseDirectory: directory.appendingPathComponent("settings")),
      preferences: preferences)
    let workspace = WorkspaceLayout()
    _ = NSApplication.shared
    let window = NSWindow(
      contentRect: CGRect(x: -10_000, y: -10_000, width: 980, height: 640),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let hosting = NSHostingView(
      rootView: AnyView(
        ContentView(model: model, camera: CameraController(), workspace: workspace)
          .frame(minWidth: 980, minHeight: 640)
          // Offscreen windows cannot drive AppKit presentation animations. Test
          // settled native geometry while keeping the production view intact.
          .transaction { $0.disablesAnimations = true }))
    switch ProcessInfo.processInfo.environment["FSC_WORKSPACE_LAYOUT_APPEARANCE"] {
    case "light":
      hosting.appearance = NSAppearance(named: .aqua)
      window.appearance = hosting.appearance
    case "dark":
      hosting.appearance = NSAppearance(named: .darkAqua)
      window.appearance = hosting.appearance
    default: break
    }
    window.contentView = hosting
    window.setContentSize(CGSize(width: 980, height: 640))
    window.makeKeyAndOrderFront(nil)
    defer {
      hosting.rootView = AnyView(EmptyView())
      window.contentView = nil
      window.close()
      model.selection = nil
      model.loadSelection()
    }
    model.importFiles(inputs)
    model.selectedFiles = Set(inputs)
    if selectionCount > 1 {
      model.setExportDestinationDirectory(
        directory.appendingPathComponent("Finished scans from the selected roll"))
    }
    try await waitUntil("native preview and inspector") {
      hosting.layoutSubtreeIfNeeded()
      guard !model.isLoading, !model.isRendering,
        let preview = descendants(of: hosting, as: PreviewScrollView.self).first
      else { return false }
      return inspectorSplit(in: hosting, preview: preview) != nil
    }
    var preview = try #require(descendants(of: hosting, as: PreviewScrollView.self).first)
    let inspector = try #require(inspectorSplit(in: hosting, preview: preview))
    #expect(abs(hosting.bounds.width - 980) < 2)
    #expect(abs(hosting.bounds.height - 640) < 2)
    #expect(preview.frame.width >= 180)
    #expect(preview.frame.height >= 400)

    inspector.setPosition(
      inspector.bounds.width - inspector.dividerThickness - 345, ofDividerAt: 0)
    inspector.adjustSubviews()
    try await waitUntil(
      "resized inspector", diagnostic: { splitDescription(inspector) },
      ready: {
        hosting.layoutSubtreeIfNeeded()
        return abs(inspector.arrangedSubviews[1].frame.width - 345) < 2
      })
    let inspectorWidth = inspector.arrangedSubviews[1].frame.width
    let initialPreviewWidth = preview.frame.width

    NotificationCenter.default.post(
      name: NSScrollView.willStartLiveMagnifyNotification, object: preview)
    preview.setMagnification(2, centeredAt: CGPoint(x: 600, y: 350))
    NotificationCenter.default.post(
      name: NSScrollView.didEndLiveMagnifyNotification, object: preview)
    let initialVisible = preview.documentVisibleRect
    #expect(initialVisible.minX > 0)

    // Inspect the currently hosted preview after every layout transition so an
    // equivalent replacement is allowed only if it preserves the visible state.
    workspace.toggleInspector()
    try await waitUntil("hidden inspector") {
      hosting.layoutSubtreeIfNeeded()
      guard let preview = descendants(of: hosting, as: PreviewScrollView.self).first else {
        return false
      }
      return preview.frame.width > initialPreviewWidth + 300
    }
    preview = try #require(descendants(of: hosting, as: PreviewScrollView.self).first)
    #expect(preview.magnification == 2)

    workspace.toggleInspector()
    try await waitUntil("restored inspector width") {
      hosting.layoutSubtreeIfNeeded()
      guard let preview = descendants(of: hosting, as: PreviewScrollView.self).first else {
        return false
      }
      guard let restored = inspectorSplit(in: hosting, preview: preview) else { return false }
      return abs(restored.arrangedSubviews[1].frame.width - inspectorWidth) < 2
        && abs(preview.frame.width - initialPreviewWidth) < 2
    }
    preview = try #require(descendants(of: hosting, as: PreviewScrollView.self).first)
    #expect(preview.magnification == 2)
    #expect(abs(preview.documentVisibleRect.minX - initialVisible.minX) < 2)
    #expect(abs(preview.documentVisibleRect.minY - initialVisible.minY) < 2)

    workspace.toggleFocus()
    try await waitUntil("hidden side panels") {
      hosting.layoutSubtreeIfNeeded()
      guard let preview = descendants(of: hosting, as: PreviewScrollView.self).first else {
        return false
      }
      return preview.frame.width > 950
    }
    preview = try #require(descendants(of: hosting, as: PreviewScrollView.self).first)
    #expect(preview.magnification == 2)
    workspace.toggleFocus()
    try await waitUntil("restored side panels") {
      hosting.layoutSubtreeIfNeeded()
      guard let preview = descendants(of: hosting, as: PreviewScrollView.self).first else {
        return false
      }
      return abs(preview.frame.width - initialPreviewWidth) < 2
    }
    preview = try #require(descendants(of: hosting, as: PreviewScrollView.self).first)
    #expect(preview.magnification == 2)
    #expect(abs(preview.documentVisibleRect.minX - initialVisible.minX) < 2)
    #expect(abs(preview.documentVisibleRect.minY - initialVisible.minY) < 2)

    let pages = ["Develop", "Geometry", "Calibrate", "Export"]
    let pagePicker = try #require(
      descendants(of: hosting, as: NSSegmentedControl.self).first { control in
        control.segmentCount == pages.count
          && (0..<control.segmentCount).compactMap { control.label(forSegment: $0) } == pages
      })
    let capturePath = ProcessInfo.processInfo.environment["FSC_WORKSPACE_LAYOUT_CAPTURE_PATH"]
    for (index, page) in pages.enumerated() {
      if pagePicker.selectedSegment != index {
        let previousControls = inspectorControlSignature(in: hosting, preview: preview)
        pagePicker.selectedSegment = index
        #expect(pagePicker.sendAction(pagePicker.action, to: pagePicker.target))
        try await waitUntil("\(page) inspector page") {
          hosting.layoutSubtreeIfNeeded()
          guard let preview = descendants(of: hosting, as: PreviewScrollView.self).first else {
            return false
          }
          return inspectorControlSignature(in: hosting, preview: preview) != previousControls
        }
      }
      #expect(abs(hosting.bounds.width - 980) < 2)
      #expect(abs(hosting.bounds.height - 640) < 2)
      preview = try #require(descendants(of: hosting, as: PreviewScrollView.self).first)
      #expect(preview.magnification == 2)
      #expect(abs(preview.frame.width - initialPreviewWidth) < 2)
      #expect(abs(preview.documentVisibleRect.minX - initialVisible.minX) < 2)
      #expect(abs(preview.documentVisibleRect.minY - initialVisible.minY) < 2)
      let currentInspector = try #require(inspectorSplit(in: hosting, preview: preview))
      #expect(abs(currentInspector.arrangedSubviews[1].frame.width - inspectorWidth) < 2)

      if let capturePath {
        let baseURL = URL(fileURLWithPath: capturePath)
        let captureURL =
          selectionCount == 1
          ? baseURL
          : baseURL.deletingPathExtension().appendingPathExtension("roll.png")
        let pageURL = captureURL.deletingPathExtension()
          .appendingPathExtension("\(page.lowercased()).png")
        try capture(hosting, to: pageURL)
        if index == 0 { try capture(hosting, to: captureURL) }
      }
    }
    try await model.flushSettings()
  }

  private func capture(_ hosting: NSView, to url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: url)
  }

  private func inspectorControlSignature(in root: NSView, preview: PreviewScrollView) -> [String] {
    guard let inspector = inspectorSplit(in: root, preview: preview) else { return [] }
    return descendants(of: inspector.arrangedSubviews[1], as: NSControl.self).map { control in
      let title = (control as? NSButton)?.title ?? control.stringValue
      return "\(type(of: control)): \(title)"
    }
  }

  private func inspectorSplit(in root: NSView, preview: PreviewScrollView) -> NSSplitView? {
    descendants(of: root, as: NSSplitView.self).last { split in
      guard split.isVertical, split.arrangedSubviews.count == 2,
        preview.isDescendant(of: split.arrangedSubviews[0])
      else { return false }
      let width = split.arrangedSubviews[1].frame.width
      return width >= 338 && width <= 522
    }
  }

  private func descendants<View: NSView>(of root: NSView, as type: View.Type) -> [View] {
    ((root as? View).map { [$0] } ?? [])
      + root.subviews.flatMap { descendants(of: $0, as: type) }
  }

  private func splitDescription(_ split: NSSplitView) -> String {
    let panes = split.arrangedSubviews.enumerated().map { index, pane in
      "pane \(index) frame=\(pane.frame) constraints=\(pane.constraintsAffectingLayout(for: .horizontal))"
    }
    let items =
      (split.delegate as? NSSplitViewController)?.splitViewItems.map { item in
        "item min=\(item.minimumThickness) max=\(item.maximumThickness) holding=\(item.holdingPriority) collapsed=\(item.isCollapsed)"
      } ?? []
    return
      ([
        "split frame=\(split.frame) bounds=\(split.bounds) delegate=\(String(describing: split.delegate))",
        "divider range=\(split.minPossiblePositionOfDivider(at: 0))...\(split.maxPossiblePositionOfDivider(at: 0))",
      ] + panes + items).joined(separator: "\n")
  }

  private func waitUntil(
    _ description: String, diagnostic: () -> String = { "" }, ready: () -> Bool
  ) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while !ready() {
      try #require(
        ContinuousClock.now < deadline,
        "Timed out waiting for \(description). \(diagnostic())")
      try await Task.sleep(for: .milliseconds(20))
    }
  }
}
