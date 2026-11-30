import AppKit

// Screen-local AppKit coordinates, including for displays whose global origin is negative.
final class ScrollMask: NSView {
  let selection: CGRect
  let overview = ScrollOverview()
  init(screen: CGRect, selection: CGRect) {
    self.selection = selection.offsetBy(dx: -screen.minX, dy: -screen.minY)
    super.init(frame: CGRect(origin: .zero, size: screen.size))
    addSubview(overview)
    overview.frame = overviewFrame()
  }
  required init?(coder: NSCoder) { nil }

  func overviewFrame() -> CGRect {
    let room = bounds.insetBy(dx: 12, dy: 12)
    let gap: CGFloat = 10
    let right = room.maxX - selection.maxX - gap
    let left = selection.minX - room.minX - gap
    let preferred = min(232, room.width)
    let sideRoom = max(left, right)
    let w = sideRoom >= 160 ? min(preferred, sideRoom) : preferred
    let h = min(480, room.height, max(260, selection.height))
    var x = selection.maxX + gap
    var y = min(max(room.minY, selection.midY - h / 2), room.maxY - h)
    if right < w {
      if left >= w {
        x = selection.minX - gap - w
      } else {
        x = min(max(room.minX, selection.maxX - w - gap), room.maxX - w)
        if room.maxY - selection.maxY >= h + gap {
          y = selection.maxY + gap
        } else if selection.minY - room.minY >= h + gap {
          y = selection.minY - gap - h
        }
      }
    }
    return CGRect(x: x, y: y, width: w, height: h)
  }
  override func draw(_ dirtyRect: NSRect) {
    let mask = NSBezierPath(rect: bounds)
    mask.appendRect(selection)
    mask.windingRule = .evenOdd
    NSColor.black.withAlphaComponent(0.32).setFill()
    mask.fill()
    let border = NSBezierPath(rect: selection.insetBy(dx: -1.75, dy: -1.75))
    border.lineWidth = 3.5
    NSColor(srgbRed: 0.76, green: 0.87, blue: 0.68, alpha: 1).setStroke()
    border.stroke()
  }
}

final class ScrollOverview: NSView {
  var preview: ScrollPreview? { didSet { needsDisplay = true } }
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    guard let preview, let c = NSGraphicsContext.current?.cgContext else { return }
    let inner = bounds.insetBy(dx: 6, dy: 6)
    let scale = inner.width / CGFloat(preview.image.width)
    let fullHeight = CGFloat(preview.image.height) * scale
    let width = CGFloat(preview.image.width) * scale
    let height = min(fullHeight, inner.height)
    let box = CGRect(
      x: inner.midX - width / 2, y: inner.midY - height / 2, width: width, height: height)
    NSColor(srgbRed: 0.14, green: 0.16, blue: 0.16, alpha: 0.96).setFill()
    NSBezierPath(roundedRect: box.insetBy(dx: -5, dy: -5), xRadius: 6, yRadius: 6).fill()
    // On very long pages follow the captured viewport at a readable scale.
    let start = CGFloat(preview.viewport.lowerBound) * fullHeight
    let end = CGFloat(preview.viewport.upperBound) * fullHeight
    let offset = min(max(0, (start + end - height) / 2), fullHeight - height)
    c.clip(to: box.insetBy(dx: -1, dy: -1))
    drawImage(
      preview.image,
      in: CGRect(x: box.minX, y: box.minY - offset, width: width, height: fullHeight), context: c)
    let visible = CGRect(
      x: box.minX, y: box.minY + start - offset, width: width,
      height: max(2, end - start)
    ).intersection(box)
    c.setStrokeColor(NSColor(srgbRed: 0.66, green: 0.85, blue: 0.56, alpha: 1).cgColor)
    c.setLineWidth(2)
    c.stroke(visible)
  }
}
