import AppKit
import ScreenCaptureKit

extension Controller {
  func startScrolling() {
    guard recorder == nil, let filter, let r = sourceRect, let v = canvas else { return }
    guard v.picture.base.width >= 16, v.picture.base.height >= 32 else {
      alert("请扩大滚动选区。")
      return
    }
    let token = generation
    guard let overlay, let selection = overlay.chosen, let window = overlay.window,
      let screen = window.screen
    else { return }
    let rect = window.convertToScreen(overlay.convert(selection, to: nil))
    let mask = ScrollMask(screen: screen.frame, selection: rect)
    do {
      let rec = try ScrollRecorder(first: v.picture.base) { [weak self, weak mask] state, width, height, preview in
        DispatchQueue.main.async {
          guard self?.generation == token, self?.recorder != nil else { return }
          self?.updateRecordingStatus(state)
          self?.recordingSize?.stringValue = "\(width) × \(height) px"
          if let preview { mask?.overview.preview = preview }
        }
      }
      recorder = rec
      changed()
      closeInspector()
      toolbar?.orderOut(nil)
      for win in overlays { win.orderOut(nil) }
      previousApp?.activate(options: [])
      let border = NSPanel(
        contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
      border.isReleasedWhenClosed = false
      border.isOpaque = false
      border.backgroundColor = .clear
      border.hasShadow = false
      border.ignoresMouseEvents = true
      border.hidesOnDeactivate = false
      border.level = .statusBar
      border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      border.contentView = mask
      border.orderFrontRegardless()
      overlays.append(border)
      let bar = buildRecordingStrip(width: v.picture.base.width, height: v.picture.base.height)
      let hud = NSPanel(
        contentRect: CGRect(origin: .zero, size: bar.fittingSize),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      hud.contentView = bar
      hud.level = .statusBar
      hud.hidesOnDeactivate = false
      hud.isOpaque = false
      hud.backgroundColor = .clear
      hud.isMovableByWindowBackground = true
      hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      toolbar = hud
      strip = bar
      place(hud, near: rect)
      hud.orderFrontRegardless()
      Task {
        do {
          // Refresh the filter after the HUD is visible, including apps that started without a window.
          let available = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: false)
          guard generation == token, recorder === rec else { return }
          var currentFilter = filter
          if let id = window.screen?.deviceDescription[
            NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
            let display = available.displays.first(where: { $0.displayID == id.uint32Value })
          {
            currentFilter = SCContentFilter(
              display: display,
              excludingApplications: available.applications.filter {
                $0.processID == ProcessInfo.processInfo.processIdentifier
              }, exceptingWindows: [])
          }
          try await rec.start(
            filter: currentFilter, rect: r, width: v.picture.base.width,
            height: v.picture.base.height)
          if generation != token || recorder !== rec { _ = try? await rec.stop(keep: false) }
        } catch {
          if generation == token, recorder === rec {
            endSession()
            alert(error.localizedDescription)
          }
        }
      }
    } catch { alert(error.localizedDescription) }
  }
  func buildRecordingStrip(width: Int, height: Int) -> ToolStrip {
    let bar = ToolStrip(editing: true)
    let status = NSTextField(labelWithString: "")
    status.font = .systemFont(ofSize: 13, weight: .semibold)
    status.widthAnchor.constraint(equalToConstant: 87).isActive = true
    recordingLabel = status
    updateRecordingStatus(.capturing)
    bar.buttons.addArrangedSubview(status)
    bar.separator()
    let size = NSTextField(labelWithString: "\(width) × \(height) px")
    size.textColor = .white
    size.alignment = .center
    size.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    size.widthAnchor.constraint(equalToConstant: 141).isActive = true
    size.setAccessibilityLabel("已截尺寸")
    bar.buttons.addArrangedSubview(size)
    recordingSize = size
    bar.separator()
    bar.add("编辑", "square.and.pencil", tip: "结束滚动，编辑长图") { [weak self] in
      self?.finishScrolling()
    }
    bar.add("取消", "xmark", tip: "取消滚动截图", tint: ToolStrip.cancelColor) { [weak self] in
      self?.endSession()
    }
    return bar
  }

  func updateRecordingStatus(_ state: ScrollStatus) {
    recordingLabel?.stringValue = "●  " + state.label
    recordingLabel?.textColor = state.needsAttention ? .systemOrange : ToolStrip.confirmColor
    recordingLabel?.toolTip = state.hint
    recordingLabel?.setAccessibilityLabel(state.label + "。" + state.hint)
  }

  func finishScrolling() {
    guard let rec = recorder, let old = canvas?.picture else { return }
    recorder = nil
    let token = generation
    updateRecordingStatus(.finishing)
    Task {
      do {
        guard let img = try await rec.stop(keep: true), generation == token else { return }
        let pic = img.picture(from: old)
        let source = previousApp
        endSession(restore: false)
        previousApp = source
        openLongEditor(pic)
      } catch {
        if generation == token {
          recorder = rec
          updateRecordingStatus(.retry)
          alert(error.localizedDescription)
        }
      }
    }
  }
  func openLongEditor(_ pic: Picture) {
    let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 700)
    let size = CGSize(
      width: min(1080, visible.width * 0.91), height: min(800, visible.height * 0.88))
    let w = NSWindow(
      contentRect: CGRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false
    )
    w.title = "长图编辑"
    w.appearance = NSAppearance(named: .aqua)
    let accessory = NSTitlebarAccessoryViewController()
    accessory.layoutAttribute = .right
    let titlebarHeight = w.frame.height - w.contentLayoutRect.maxY
    accessory.view = CanvasSizeReadout(frame: NSRect(x: 0, y: 0, width: 0, height: titlebarHeight))
    w.addTitlebarAccessoryViewController(accessory)
    w.isReleasedWhenClosed = false
    w.delegate = self
    w.minSize = CGSize(width: min(710, size.width), height: 350)
    let root = NSView(frame: CGRect(origin: .zero, size: size))
    let bar = buildStrip(long: true)
    let matte = NSColor(srgbRed: 0.87, green: 0.89, blue: 0.86, alpha: 1)
    root.wantsLayer = true
    root.layer?.backgroundColor = matte.cgColor
    let scroll = NSScrollView()
    scroll.contentView = CenteredClipView()
    scroll.autohidesScrollers = true
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.allowsMagnification = true
    scroll.minMagnification = 0.04
    scroll.maxMagnification = 5
    scroll.backgroundColor = matte
    let v = Canvas(frame: CGRect(origin: .zero, size: pic.size), picture: pic, app: self)
    scroll.documentView = v
    let map = MiniMap(app: self)
    let rail = BottomToolRail(strip: bar)
    for sub in [scroll, map, rail] as [NSView] {
      sub.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(sub)
    }
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
      scroll.bottomAnchor.constraint(equalTo: rail.topAnchor, constant: -9),
      map.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 18),
      map.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
      map.topAnchor.constraint(equalTo: scroll.topAnchor),
      map.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
      map.widthAnchor.constraint(equalToConstant: 108),
      rail.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
      rail.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
      rail.heightAnchor.constraint(equalToConstant: bar.fittingSize.height),
      rail.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
    ])
    w.contentView = root
    editor = w
    updateEditorDimensions(pic.size)
    scroller = scroll
    canvas = v
    strip = bar
    minimap = map
    scroll.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      map, selector: #selector(MiniMap.viewportChanged), name: NSView.boundsDidChangeNotification,
      object: scroll.contentView)
    w.center()
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
    w.makeFirstResponder(v)
    root.layoutSubtreeIfNeeded()
    fitWidth()
    map.update()
  }
  func zoom(by factor: CGFloat) {
    guard let scroller else { return }
    scroller.magnification = min(
      scroller.maxMagnification, max(scroller.minMagnification, scroller.magnification * factor))
    minimap?.needsDisplay = true
    updateZoomReadout()
  }
  func updateEditorDimensions(_ size: CGSize) {
    let readout = editor?.titlebarAccessoryViewControllers.first?.view as? CanvasSizeReadout
    readout?.update(size)
  }
  func updateZoomReadout() {
    guard let scroller else { return }
    zoomReadout?.stringValue = "\(Int((scroller.magnification * 100).rounded()))%"
  }
  func fitWidth() {
    guard let scroller, let v = canvas else { return }
    scroller.magnification = min(5, max(0.04, scroller.contentSize.width / v.frame.width))
    updateZoomReadout()
    minimap?.needsDisplay = true
  }
}
private final class CanvasSizeReadout: NSView {
  private let label = NSTextField(labelWithString: "")

  override init(frame: NSRect) {
    super.init(frame: frame)
    label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    label.textColor = .secondaryLabelColor
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
    ])
  }
  required init?(coder: NSCoder) { nil }

  func update(_ size: CGSize) {
    label.stringValue = "\(Int(size.width)) × \(Int(size.height)) px"
    setFrameSize(NSSize(width: ceil(label.fittingSize.width) + 14, height: frame.height))
  }
}

@MainActor
final class MiniMap: NSView {
  weak var app: Controller?
  var image: CGImage?
  override var isFlipped: Bool { true }
  init(app: Controller) {
    self.app = app
    super.init(frame: .zero)
  }
  required init?(coder: NSCoder) { nil }
  func update() {
    guard let pic = app?.canvas?.picture else { return }
    let scale = min(150 / pic.size.width, 800 / pic.size.height)
    image = try? renderBitmap(
      CGSize(width: ceil(pic.size.width * scale), height: ceil(pic.size.height * scale))
    ) { c in
      c.scaleBy(x: scale, y: scale)
      pic.draw(in: c)
    }
    needsDisplay = true
  }
  @objc func viewportChanged() {
    needsDisplay = true
    app?.updateZoomReadout()
  }
  func imageRect() -> CGRect {
    guard let image else { return .zero }
    let s = min(
      (bounds.width - 12) / CGFloat(image.width), (bounds.height - 12) / CGFloat(image.height))
    let w = CGFloat(image.width) * s
    return CGRect(x: (bounds.width - w) / 2, y: 6, width: w, height: CGFloat(image.height) * s)
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let image, let c = NSGraphicsContext.current?.cgContext, let v = app?.canvas else {
      return
    }
    let r = imageRect()
    let scale = r.width / v.bounds.width
    NSColor(white: 0.78, alpha: 1).setFill()
    NSBezierPath(roundedRect: r.insetBy(dx: -5, dy: -5), xRadius: 6, yRadius: 6).fill()
    drawImage(image, in: r, context: c)
    let visible = v.visibleRect
    c.setStrokeColor(NSColor(srgbRed: 0.26, green: 0.51, blue: 0.34, alpha: 1).cgColor)
    c.setLineWidth(2)
    c.stroke(
      CGRect(
        x: r.minX + visible.minX * scale, y: r.minY + visible.minY * scale,
        width: visible.width * scale, height: visible.height * scale
      ).intersection(r))
  }
  override func mouseDown(with e: NSEvent) {
    guard let v = app?.canvas else { return }
    let r = imageRect()
    let p = convert(e.locationInWindow, from: nil)
    guard r.contains(p) else { return }
    let vis = v.visibleRect
    let y = (p.y - r.minY) / r.height * v.bounds.height
    v.scrollToVisible(
      CGRect(x: vis.minX, y: max(0, y - vis.height / 2), width: vis.width, height: vis.height))
  }
}

private final class CenteredClipView: NSClipView {
  override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
    var result = super.constrainBoundsRect(proposedBounds)
    if let doc = documentView, doc.frame.width < result.width {
      result.origin.x = (doc.frame.width - result.width) / 2
    }
    return result
  }
}

// Keep a single row at every window size. A narrow window can scroll the rail horizontally.
private final class BottomToolRail: NSScrollView {
  let naturalSize: NSSize
  init(strip: ToolStrip) {
    naturalSize = strip.fittingSize
    super.init(frame: .zero)
    drawsBackground = false
    hasHorizontalScroller = true
    scrollerStyle = .overlay
    autohidesScrollers = true
    strip.translatesAutoresizingMaskIntoConstraints = true
    documentView = strip
  }
  required init?(coder: NSCoder) { nil }
  override func layout() {
    super.layout()
    let size = NSSize(width: max(contentSize.width, naturalSize.width), height: naturalSize.height)
    if documentView?.frame.size != size { documentView?.setFrameSize(size) }
  }
}
