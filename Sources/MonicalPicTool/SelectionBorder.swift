import AppKit

/// A sibling above the canvas. Only its narrow rim receives events.
@MainActor
final class SelectionBorder: NSView {
  private nonisolated static let reach: CGFloat = 5
  private weak var selection: SelectionView?
  private enum Grip: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight, left, right, top, bottom
    var left: Bool { self == .left || self == .topLeft || self == .bottomLeft }
    var right: Bool { self == .right || self == .topRight || self == .bottomRight }
    var top: Bool { self == .top || self == .topLeft || self == .topRight }
    var bottom: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }
    func target(in rect: CGRect) -> CGRect {
      let pad = SelectionBorder.reach
      let horizontal = left || right
      let vertical = top || bottom
      let x = right ? rect.maxX : rect.minX
      let y = bottom ? rect.maxY : rect.minY
      return CGRect(
        x: horizontal ? x - pad : rect.minX + pad,
        y: vertical ? y - pad : rect.minY + pad,
        width: horizontal ? 2 * pad : max(0, rect.width - 2 * pad),
        height: vertical ? 2 * pad : max(0, rect.height - 2 * pad))
    }
    var cursor: NSCursor {
      if #available(macOS 15, *) {
        let position: NSCursor.FrameResizePosition =
          switch self {
          case .left: .left
          case .right: .right
          case .top: .top
          case .bottom: .bottom
          case .topLeft: .topLeft
          case .topRight: .topRight
          case .bottomLeft: .bottomLeft
          case .bottomRight: .bottomRight
          }
        return .frameResize(position: position, directions: [.inward, .outward])
      }
      return left || right ? .resizeLeftRight : .resizeUpDown
    }
  }
  private var drag: (grip: Grip, rect: CGRect, down: CGPoint, points: [CGPoint])?
  private var rim: CGRect { selection?.chosen ?? .zero }
  override var isFlipped: Bool { true }

  init(selection: SelectionView) {
    self.selection = selection
    super.init(frame: selection.bounds)
    autoresizingMask = [.width, .height]
    setAccessibilityLabel("调整截图范围")
  }
  required init?(coder: NSCoder) { nil }
  override func hitTest(_ point: NSPoint) -> NSView? {
    let p = convert(point, from: superview)
    return Grip.allCases.contains { $0.target(in: rim).contains(p) } ? self : nil
  }
  override func resetCursorRects() {
    for grip in Grip.allCases { addCursorRect(grip.target(in: rim), cursor: grip.cursor) }
  }
  override func draw(_ dirtyRect: NSRect) {
    let ink = NSColor(srgbRed: 0.66, green: 0.83, blue: 0.57, alpha: 1)
    ink.setStroke()
    let border = NSBezierPath(rect: rim)
    border.lineWidth = 2.5
    border.stroke()
    if let size = selection?.app.canvas?.picture.size {
      Self.drawSize(size, near: rim, in: bounds)
    }
    for grip in Grip.allCases {
      let hit = grip.target(in: rim)
      let handle = NSBezierPath(
        rect: CGRect(x: hit.midX - 2.5, y: hit.midY - 2.5, width: 5, height: 5))
      NSColor.white.setFill()
      handle.fill()
      handle.stroke()
    }
  }
  static func drawSize(_ size: CGSize, near rect: CGRect, in bounds: CGRect) {
    let text = "\(Int(ceil(size.width))) × \(Int(ceil(size.height))) px" as NSString
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
      .foregroundColor: NSColor.white,
    ]
    let label = text.size(withAttributes: attrs)
    let width = ceil(label.width) + 14
    let height = ceil(label.height) + 6
    let x = max(bounds.minX, min(rect.minX, bounds.maxX - width))
    let y =
      rect.minY - height - 5 >= bounds.minY
      ? rect.minY - height - 5 : min(rect.minY + 6, bounds.maxY - height)
    NSColor(white: 0.13, alpha: 0.94).setFill()
    NSBezierPath(
      roundedRect: CGRect(x: x, y: y, width: width, height: height), xRadius: 4, yRadius: 4
    ).fill()
    text.draw(at: CGPoint(x: x + 7, y: y + 3), withAttributes: attrs)
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    guard let selection, let rect = selection.chosen,
      let grip = Grip.allCases.first(where: {
        $0.target(in: rim).contains(convert(event.locationInWindow, from: nil))
      })
    else { return }
    let app = selection.app
    app.canvas?.finishTyping()
    app.closeAnnotationPopover()
    drag = (grip, rect, selection.local(event), selection.points)
  }
  override func mouseDragged(with event: NSEvent) {
    guard let selection, let drag else { return }
    let pt = selection.local(event)
    let dx = pt.x - drag.down.x
    let dy = pt.y - drag.down.y
    var x0 = drag.rect.minX
    var x1 = drag.rect.maxX
    var y0 = drag.rect.minY
    var y1 = drag.rect.maxY
    if drag.grip.left { x0 = max(0, min(x1 - 3, x0 + dx)) }
    if drag.grip.right { x1 = min(selection.bounds.maxX, max(x0 + 3, x1 + dx)) }
    if drag.grip.top { y0 = max(0, min(y1 - 3, y0 + dy)) }
    if drag.grip.bottom { y1 = min(selection.bounds.maxY, max(y0 + 3, y1 + dy)) }
    let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    guard let old = selection.chosen, rect != old, let canvas = selection.app.canvas else { return }
    let crop = selection.pixelRect(rect)
    guard let base = selection.image.cropping(to: crop) else { return }
    if selection.mode == .free {
      selection.points = drag.points.map {
        CGPoint(
          x: x0 + ($0.x - drag.rect.minX) * rect.width / drag.rect.width,
          y: y0 + ($0.y - drag.rect.minY) * rect.height / drag.rect.height)
      }
    }
    let previous = selection.pixelRect(old)
    canvas.picture.recrop(
      base, outline: selection.outline(in: crop),
      dx: previous.minX - crop.minX, dy: previous.minY - crop.minY)
    canvas.region = nil
    canvas.draftTextBounds = nil
    selection.chosen = rect
    selection.app.sourceRect = rect
    selection.app.appearanceChanged()
    selection.needsDisplay = true
    needsDisplay = true
    window?.invalidateCursorRects(for: self)
  }
  override func mouseUp(with event: NSEvent) {
    mouseDragged(with: event)
    drag = nil
    if let canvas = selection?.app.canvas { window?.makeFirstResponder(canvas) }
  }
}
