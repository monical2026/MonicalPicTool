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
    let rect = anchor()
    do {
      let rec = try ScrollRecorder(first: v.picture.base) { [weak self] state in
        DispatchQueue.main.async {
          guard self?.generation == token else { return }
          self?.recordingLabel?.stringValue = state
        }
      }
      recorder = rec
      changed()
      closeInspector()
      toolbar?.orderOut(nil)
      for win in overlays { win.orderOut(nil) }
      previousApp?.activate(options: [])
      let bar = ToolStrip()
      let label = NSTextField(labelWithString: "开始取帧…")
      label.textColor = .white
      label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
      label.widthAnchor.constraint(greaterThanOrEqualToConstant: 175).isActive = true
      bar.addArrangedSubview(label)
      bar.add("复制", "doc.on.doc") { [weak self] in self?.finishScrolling() }
      bar.add("取消", "xmark") { [weak self] in self?.endSession() }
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
      recordingLabel = label
      place(hud, near: rect)
      hud.orderFrontRegardless()
      Task {
        do {
          // Refresh the filter after the HUD is visible, including apps that started without a window.
          let available = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: false)
          guard generation == token, recorder === rec else { return }
          var currentFilter = filter
          if let id = overlay?.window?.screen?.deviceDescription[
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
  func finishScrolling() {
    guard let rec = recorder, let old = canvas?.picture else { return }
    recorder = nil
    let token = generation
    recordingLabel?.stringValue = "正在合成长图…"
    Task {
      do {
        guard let img = try await rec.stop(keep: true), generation == token else { return }
        let outline: Outline
        switch old.outline {
        case .rounded: outline = .rounded
        case .rectangle: outline = .rectangle
        case .free(let points):
          // Extend the lower half of a free selection along the captured length.
          let extra = CGFloat(img.height - old.base.height)
          let mid = CGFloat(old.base.height) / 2
          outline = .free(points.map { $0.y >= mid ? $0.offset(0, extra) : $0 })
        }
        let pic = Picture(img, outline: outline)
        pic.marks = old.marks
        pic.card = old.card
        pic.logo = old.logo
        let source = previousApp
        endSession(restore: false)
        previousApp = source
        openLongEditor(pic)
      } catch {
        if generation == token {
          endSession()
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
    w.title = "长图编辑器 · MonicalPicTool"
    w.isReleasedWhenClosed = false
    w.delegate = self
    w.minSize = CGSize(width: min(710, size.width), height: 350)
    let root = NSView(frame: CGRect(origin: .zero, size: size))
    let bar = buildStrip(long: true)
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.allowsMagnification = true
    scroll.minMagnification = 0.04
    scroll.maxMagnification = 5
    scroll.backgroundColor = .darkGray
    let v = Canvas(frame: CGRect(origin: .zero, size: pic.size), picture: pic, app: self)
    scroll.documentView = v
    let map = MiniMap(app: self)
    let zoom = ToolStrip()
    zoom.add("缩小", "minus") { [weak self] in self?.zoom(by: 0.8) }
    zoom.add("放大", "plus") { [weak self] in self?.zoom(by: 1.25) }
    zoom.add("适合宽度", "arrow.left.and.right") { [weak self] in self?.fitWidth() }
    for sub in [scroll, map, zoom, bar] as [NSView] {
      sub.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(sub)
    }
    NSLayoutConstraint.activate([
      zoom.topAnchor.constraint(equalTo: root.topAnchor, constant: 4),
      zoom.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
      scroll.topAnchor.constraint(equalTo: zoom.bottomAnchor, constant: 4),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scroll.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -4),
      map.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 4),
      map.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
      map.topAnchor.constraint(equalTo: scroll.topAnchor),
      map.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
      map.widthAnchor.constraint(equalToConstant: 115),
      bar.centerXAnchor.constraint(equalTo: root.centerXAnchor),
      bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -4),
    ])
    w.contentView = root
    editor = w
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
    editor?.title = "长图编辑器 · \(Int(scroller.magnification*100))%"
  }
  func fitWidth() {
    guard let scroller, let v = canvas else { return }
    scroller.magnification = min(5, max(0.04, scroller.contentSize.width / v.frame.width))
    editor?.title = "长图编辑器 · \(Int(scroller.magnification*100))%"
    minimap?.needsDisplay = true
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
  @objc func viewportChanged() { needsDisplay = true }
  func imageRect() -> CGRect {
    guard let image else { return .zero }
    let s = min(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
    let w = CGFloat(image.width) * s
    return CGRect(x: (bounds.width - w) / 2, y: 0, width: w, height: CGFloat(image.height) * s)
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let image, let c = NSGraphicsContext.current?.cgContext, let v = app?.canvas else {
      return
    }
    let r = imageRect()
    let scale = r.width / v.bounds.width
    drawImage(image, in: r, context: c)
    let visible = v.visibleRect
    c.setStrokeColor(NSColor.systemGreen.cgColor)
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
