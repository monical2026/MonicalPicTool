import AppKit

final class KeyPanel: NSPanel {
  override var canBecomeKey: Bool { true }
}
enum EditTool {
  case select, box, arrow, text, pen, mosaic, region
  var markKind: MarkKind? {
    switch self {
    case .box: return .box
    case .arrow: return .arrow
    case .text: return .text
    case .pen: return .pen
    case .mosaic: return .mosaic
    default: return nil
    }
  }
}
enum SelectMode { case rect, round, free }

@MainActor
final class SelectionView: NSView {
  unowned let app: Controller
  let image: CGImage
  let sampler: PixelSampler
  var mode: SelectMode = .rect
  var start: CGPoint?, cursor: CGPoint?
  var points: [CGPoint] = []
  var chosen: CGRect?
  var tracking: NSTrackingArea?
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  init(frame: CGRect, image: CGImage, app: Controller) throws {
    self.app = app
    self.image = image
    self.sampler = try PixelSampler(image)
    super.init(frame: frame)
  }
  required init?(coder: NSCoder) { nil }
  var sx: CGFloat { CGFloat(image.width) / bounds.width }
  var sy: CGFloat { CGFloat(image.height) / bounds.height }
  func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * sx, y: p.y * sy) }
  override func updateTrackingAreas() {
    if let tracking { removeTrackingArea(tracking) }
    let t = NSTrackingArea(
      rect: bounds, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
      owner: self)
    addTrackingArea(t)
    tracking = t
    super.updateTrackingAreas()
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
  func local(_ e: NSEvent) -> CGPoint {
    let p = convert(e.locationInWindow, from: nil)
    return CGPoint(x: min(bounds.maxX, max(0, p.x)), y: min(bounds.maxY, max(0, p.y)))
  }
  override func mouseMoved(with e: NSEvent) {
    cursor = local(e)
    needsDisplay = true
  }
  override func mouseExited(with e: NSEvent) {
    cursor = nil
    needsDisplay = true
  }
  override func mouseDown(with e: NSEvent) {
    guard chosen == nil else { return }
    let p = local(e)
    start = p
    cursor = p
    points = [p]
    needsDisplay = true
  }
  override func mouseDragged(with e: NSEvent) {
    guard start != nil else { return }
    cursor = local(e)
    if mode == .free { points.append(cursor!) }
    needsDisplay = true
  }
  func currentRect() -> CGRect? {
    guard let start, let cursor else { return nil }
    return mode == .free ? linePath(points).boundingBoxOfPath : enclosing(start, cursor)
  }
  override func mouseUp(with e: NSEvent) {
    guard start != nil else { return }
    mouseDragged(with: e)
    guard let r = currentRect()?.intersection(bounds), r.width >= 3, r.height >= 3 else {
      start = nil
      needsDisplay = true
      return
    }
    let pixels = CGRect(x: r.minX * sx, y: r.minY * sy, width: r.width * sx, height: r.height * sy)
      .integral.intersection(image.area)
    guard let cut = image.cropping(to: pixels) else { return }
    let outline: Outline
    switch mode {
    case .rect: outline = .rectangle
    case .round: outline = .rounded
    case .free: outline = .free(points.map { pixel($0).offset(-pixels.minX, -pixels.minY) })
    }
    start = nil
    chosen = r
    needsDisplay = true
    app.didSelect(self, rect: r, picture: Picture(cut, outline: outline))
  }
  override func keyDown(with e: NSEvent) {
    if e.keyCode == 53 {
      app.endSession()
      return
    }
    if chosen == nil, start == nil, e.modifierFlags.contains(.command),
      e.charactersIgnoringModifiers?.lowercased() == "c"
    {
      let p = cursor ?? convert(window!.mouseLocationOutsideOfEventStream, from: nil)
      if bounds.contains(p) { app.copyColor(sampler.hex(pixel(p))) }
      return
    }
    if chosen == nil {
      switch e.charactersIgnoringModifiers?.lowercased() {
      case "r": mode = .rect
      case "o": mode = .round
      case "f": mode = .free
      default: super.keyDown(with: e)
      }
      needsDisplay = true
    }
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if chosen == nil, start == nil,
      event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
      event.charactersIgnoringModifiers?.lowercased() == "c"
    {
      keyDown(with: event)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    drawImage(image, in: bounds, context: c)
    if let rect = chosen ?? currentRect() {
      let path = mode == .free ? linePath(points, closed: true) : Outline.rectangle.path(in: rect)
      c.saveGState()
      c.addRect(bounds)
      c.addPath(path)
      c.clip(using: .evenOdd)
      c.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
      c.fill(bounds)
      c.restoreGState()
      guard chosen == nil else { return }
      c.addPath(path)
      c.setStrokeColor(NSColor.systemGreen.cgColor)
      c.setLineWidth(1.5)
      c.strokePath()
      return
    }
    guard let cursor else { return }
    let pt = pixel(cursor)
    let (px, py) = sampler.coordinates(at: pt)
    let width: CGFloat = 194
    let height: CGFloat = 68
    let x = cursor.x + 14 + width <= bounds.maxX ? cursor.x + 14 : max(0, cursor.x - width - 14)
    let y = cursor.y + 14 + height <= bounds.maxY ? cursor.y + 14 : max(0, cursor.y - height - 14)
    let box = CGRect(x: x, y: y, width: width, height: height)
    NSColor(white: 0.11, alpha: 0.96).setFill()
    NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
    for row in 0..<7 {
      for col in 0..<7 {
        c.setFillColor(sampler.color(pt.offset(CGFloat(col - 3), CGFloat(row - 3))).cgColor)
        c.fill(
          CGRect(x: x + 10 + CGFloat(col * 7), y: y + 10 + CGFloat(row * 7), width: 7, height: 7))
      }
    }
    NSColor.white.setStroke()
    NSBezierPath(rect: CGRect(x: x + 31, y: y + 31, width: 7, height: 7)).stroke()
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
      .foregroundColor: NSColor.white,
    ]
    let secondary: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
      .foregroundColor: NSColor(white: 0.84, alpha: 1),
    ]
    ("X \(px)  Y \(py)" as NSString).draw(
      at: CGPoint(x: x + 69, y: y + 8), withAttributes: secondary)
    (sampler.hex(pt) as NSString).draw(at: CGPoint(x: x + 69, y: y + 26), withAttributes: attrs)
    ("⌘C 复制色值" as NSString).draw(at: CGPoint(x: x + 69, y: y + 45), withAttributes: secondary)
  }
}

@MainActor
final class Canvas: NSView {
  let picture: Picture
  unowned let app: Controller
  var tool: EditTool = .select
  var styles: [MarkKind: AnnotationStyle] = [
    .arrow: AnnotationStyle(weight: 7),
    .pen: AnnotationStyle(weight: 12, color: .systemRed, outline: .white, outlineWidth: 5),
    .text: AnnotationStyle(
      color: .systemRed, outline: .white, outlineWidth: 3, fontSize: 36, fontWeight: .bold),
  ]
  func defaultStyle(for kind: MarkKind) -> AnnotationStyle {
    styles[kind] ?? AnnotationStyle(weight: kind == .mosaic ? max(20, 16 / zoom) : 4)
  }
  private var drawing = false
  var inlineText: InlineAnnotationText?
  var editingTextID: UUID?
  var editingOutlinedText: Bool {
    guard let editingTextID else { return false }
    return picture.marks.first { $0.id == editingTextID }?.outlineColor != nil
  }
  var originalText: Mark?
  var textMinimumHeight: CGFloat = 0
  var draftTextBounds: CGRect?
  var selected: Int?, origin: CGPoint?, previous: CGPoint?, handle: Int?
  var movingLogo = false
  private var resizingTextWidth = false
  var region: CGRect?
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  init(frame: CGRect, picture: Picture, app: Controller) {
    self.picture = picture
    self.app = app
    super.init(frame: frame)
  }
  required init?(coder: NSCoder) { nil }
  var zoom: CGFloat { max(0.0001, bounds.width / picture.size.width) }
  func point(_ e: NSEvent) -> CGPoint {
    let p = convert(e.locationInWindow, from: nil)
    return CGPoint(x: p.x / zoom - picture.pad, y: p.y / zoom - picture.pad)
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    c.saveGState()
    c.scaleBy(x: zoom, y: zoom)
    picture.draw(in: c, omittingText: editingOutlinedText ? nil : editingTextID)
    c.translateBy(x: picture.pad, y: picture.pad)
    c.setStrokeColor(NSColor.systemGreen.cgColor)
    c.setLineWidth(1.5 / zoom)
    if !drawing, editingTextID == nil, let i = selected, picture.marks.indices.contains(i) {
      let m = picture.marks[i]
      if m.kind == .text || m.kind == .translation {
        c.stroke(m.bounds.insetBy(dx: -2 / zoom, dy: -2 / zoom))
      }
      if [.box, .arrow, .text, .translation].contains(m.kind) {
        let grips =
          m.kind == .translation
          ? [CGPoint(x: m.bounds.maxX, y: m.bounds.midY)]
          : [m.points.first!, m.points.last!]
        for p in grips {
          let s = 7 / zoom
          c.setFillColor(NSColor.white.cgColor)
          let r = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
          c.fill(r)
          c.stroke(r)
        }
      } else if let first = m.points.first {
        let d = 6 / zoom
        c.strokeEllipse(in: CGRect(x: first.x - d / 2, y: first.y - d / 2, width: d, height: d))
      }
    }
    if let region = draftTextBounds ?? region {
      c.setLineDash(phase: 0, lengths: [6 / zoom, 4 / zoom])
      c.stroke(region)
    }
    c.restoreGState()
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with e: NSEvent) {
    app.closeAnnotationPopover()
    finishTyping()
    window?.makeKeyAndOrderFront(nil)
    window?.makeFirstResponder(self)
    let p = point(e)
    guard picture.base.area.contains(p) else { return }
    origin = p
    previous = p
    handle = nil
    resizingTextWidth = false
    movingLogo = false
    if tool == .region {
      region = CGRect(origin: p, size: .zero)
      needsDisplay = true
      return
    }
    drawing = false
    if tool != .mosaic {
      if let logo = picture.logo, logo.rect(in: picture.base.area).contains(p) {
        selected = nil
        movingLogo = true
        needsDisplay = true
        return
      }
      let tolerance = 8 / zoom
      if let selected, picture.marks.indices.contains(selected) {
        let m = picture.marks[selected]
        if m.kind == .translation,
          p.distance(CGPoint(x: m.bounds.maxX, y: m.bounds.midY)) < tolerance
        {
          resizingTextWidth = true
          return
        }
        if [.box, .arrow, .text, .translation].contains(m.kind) {
          if p.distance(m.points.last!) < tolerance {
            handle = m.points.count - 1
            return
          }
          if p.distance(m.points.first!) < tolerance {
            handle = 0
            return
          }
        }
      }
      selected = picture.marks.indices.reversed().first {
        (picture.showTranslations || picture.marks[$0].kind != .translation)
          && picture.marks[$0].hit(p, tolerance: tolerance)
      }
      if let i = selected {
        if e.clickCount == 2, picture.marks[i].kind == .text {
          self.origin = nil
          previous = nil
          beginTyping(at: i, isNew: false)
        }
        needsDisplay = true
        return
      }
    }
    selected = nil
    needsDisplay = true
    guard let kind = tool.markKind else { return }
    drawing = true
    if kind == .text {
      draftTextBounds = CGRect(origin: p, size: .zero)
      return
    }
    let points = kind == .box || kind == .arrow ? [p, p] : [p]
    var mark = Mark(kind: kind, points: points)
    mark.style = defaultStyle(for: kind)
    picture.marks.append(mark)
    selected = picture.marks.count - 1
    app.changed()
    needsDisplay = true
  }
  override func mouseDragged(with e: NSEvent) {
    guard let origin, let previous else { return }
    let p = point(e)
    if movingLogo {
      picture.logo?.move(
        by: CGPoint(x: p.x - previous.x, y: p.y - previous.y), in: picture.base.area)
      self.previous = p
      app.changed()
      needsDisplay = true
      return
    }
    if draftTextBounds != nil {
      draftTextBounds = enclosing(origin, p).intersection(picture.base.area)
      needsDisplay = true
      return
    }
    if tool == .region {
      region = enclosing(origin, p).intersection(picture.base.area)
      needsDisplay = true
      return
    }
    guard let i = selected, picture.marks.indices.contains(i) else { return }
    if !drawing {
      if resizingTextWidth {
        let left = picture.marks[i].points[0].x
        picture.marks[i].points[1].x = max(left + 12, p.x)
      } else if let handle {
        picture.marks[i].points[handle] = p
      } else {
        picture.marks[i].points = picture.marks[i].points.map {
          $0.offset(p.x - previous.x, p.y - previous.y)
        }
      }
    } else if tool == .pen || tool == .mosaic {
      if picture.marks[i].points.last != p { picture.marks[i].points.append(p) }
    } else if tool == .box || tool == .arrow {
      picture.marks[i].points[1] = p
    }
    self.previous = p
    if picture.marks[i].kind != .translation { app.changed() }
    needsDisplay = true
  }
  override func mouseUp(with e: NSEvent) {
    if tool == .text, let origin, draftTextBounds != nil {
      let r = enclosing(origin, point(e)).intersection(picture.base.area)
      draftTextBounds = nil
      let area = picture.base.area
      let minWidth = min(area.width, 35)
      let minHeight = min(area.height, 30)
      let x = min(r.minX, area.maxX - minWidth)
      let y = min(r.minY, area.maxY - minHeight)
      let width = min(area.maxX - x, r.width * zoom < 4 ? 240 / zoom : max(minWidth, r.width))
      let height = min(area.maxY - y, max(minHeight, r.height))
      let a = CGPoint(x: x, y: y)
      var mark = Mark(kind: .text, points: [a, a.offset(width, height)])
      mark.style = defaultStyle(for: .text)
      picture.marks.append(mark)
      beginTyping(at: picture.marks.count - 1, isNew: true)
    }
    if drawing, tool == .pen, let i = selected, picture.marks.indices.contains(i),
      picture.marks[i].points.last != point(e)
    {
      picture.marks[i].points.append(point(e))
    }
    if drawing {
      if let i = selected, picture.marks.indices.contains(i),
        tool == .box || tool == .arrow,
        picture.marks[i].points.first == picture.marks[i].points.last
      {
        picture.marks.remove(at: i)
      }
      if editingTextID == nil { selected = nil }
      drawing = false
    } else if !movingLogo, tool != .region, editingTextID == nil, let origin,
      origin.distance(point(e)) * zoom < 3, let i = selected, picture.marks.indices.contains(i)
    {
      app.showAnnotationPopover(for: picture.marks[i].kind, markID: picture.marks[i].id)
    }
    if movingLogo {
      app.rememberLogo()
      movingLogo = false
    }
    origin = nil
    previous = nil
    handle = nil
    if tool == .region {
      tool = .select
      app.strip?.highlight("")
      app.closeAnnotationPopover()
      if let region, region.width >= 2, region.height >= 2 { app.regionReady(region) }
      self.region = nil
      needsDisplay = true
    }
    app.refreshThumbnail()
  }
  override func keyDown(with e: NSEvent) {
    if e.keyCode == 53 {
      app.endSession()
      return
    }
    if [51, 117].contains(e.keyCode), let i = selected, picture.marks.indices.contains(i) {
      picture.marks.remove(at: i)
      selected = nil
      app.closeAnnotationPopover()
      needsDisplay = true
      app.changed()
      app.refreshThumbnail()
      return
    }
    super.keyDown(with: e)
  }
}

@MainActor
final class ActionTarget: NSObject {
  let work: () -> Void
  init(_ work: @escaping () -> Void) { self.work = work }
  @objc func invoke(_ sender: Any?) { work() }
}
@MainActor
final class ToolStrip: NSStackView {
  private var actions: [ActionTarget] = []
  private var items: [NSButton] = []
  var labels: [String] = []
  let buttons = NSStackView()
  private let editing: Bool
  var beforeAction: (() -> Void)?
  func button(named name: String) -> NSButton? {
    items.first { $0.title == name }
  }
  init(editing: Bool = false) {
    self.editing = editing
    super.init(frame: .zero)
    orientation = editing ? .vertical : .horizontal
    if editing {
      buttons.orientation = .horizontal
      buttons.alignment = .centerY
      buttons.spacing = 9
      buttons.distribution = .equalSpacing
      alignment = .centerX
      addArrangedSubview(buttons)
      buttons.widthAnchor.constraint(equalTo: widthAnchor, constant: -24).isActive = true
    }
    spacing = 3
    edgeInsets = NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)
    wantsLayer = true
    layer?.backgroundColor = NSColor(srgbRed: 0.14, green: 0.17, blue: 0.15, alpha: 1).cgColor
    layer?.cornerRadius = 11
    appearance = NSAppearance(named: .darkAqua)
  }
  required init?(coder: NSCoder) { nil }
  func add(_ name: String, _ symbol: String, tip: String? = nil, _ work: @escaping () -> Void) {
    let t = ActionTarget { [weak self] in
      self?.beforeAction?()
      work()
    }
    actions.append(t)
    let b = ToolbarButton(title: name, target: t, action: #selector(ActionTarget.invoke(_:)))
    if let glyph = ToolbarGlyph(rawValue: symbol) {
      b.image = glyph.image(label: name)
    } else {
      let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)
      b.image =
        editing ? image?.withSymbolConfiguration(.init(pointSize: 20, weight: .medium)) : image
    }
    b.imagePosition = editing ? .imageOnly : .imageAbove
    if editing {
      b.imageScaling = .scaleProportionallyDown
      b.widthAnchor.constraint(equalToConstant: 38).isActive = true
      b.heightAnchor.constraint(equalToConstant: 36).isActive = true
    }
    b.bezelStyle = .accessoryBarAction
    b.font = .systemFont(ofSize: 10)
    b.toolTip = tip ?? name
    b.setAccessibilityLabel(name)
    if name.contains("复制") {
      b.contentTintColor = NSColor(srgbRed: 0.76, green: 0.96, blue: 0.48, alpha: 1)
    }
    if editing { b.style(selected: false) }
    (editing ? buttons : self).addArrangedSubview(b)
    items.append(b)
    labels.append(name)
  }
  func separator() {
    let divider = NSView()
    divider.wantsLayer = true
    divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.23).cgColor
    divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
    divider.heightAnchor.constraint(equalToConstant: 23).isActive = true
    buttons.addArrangedSubview(divider)
  }
  static let accent = NSColor(srgbRed: 0.75, green: 0.96, blue: 0.46, alpha: 1)
  func highlight(_ name: String) {
    for (i, b) in items.enumerated() {
      b.state = labels[i] == name ? .on : .off
      if let button = b as? ToolbarButton { button.style(selected: labels[i] == name) }
    }
  }
}

private final class ToolbarButton: NSButton {
  func style(selected: Bool) {
    let primary = title == "编辑" || title.contains("复制")
    isBordered = false
    wantsLayer = true
    layer?.cornerRadius = 7
    layer?.backgroundColor =
      (primary
      ? ToolStrip.accent
      : selected
        ? ToolStrip.accent.withAlphaComponent(0.19) : NSColor.clear).cgColor
    contentTintColor = primary ? .black : selected ? ToolStrip.accent : .white
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
