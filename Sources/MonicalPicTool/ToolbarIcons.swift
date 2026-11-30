import AppKit

// Draw the approved non-system glyphs as scalable, tintable toolbar templates.
enum ToolbarGlyph: String {
  case insertText, diagonalPin, mosaicTiles, translateText, cardLayers, scrollSelection

  func image(label: String) -> NSImage {
    let image = NSImage(size: NSSize(width: 24, height: 24), flipped: true) { _ in
      func line(_ points: [(CGFloat, CGFloat)], _ width: CGFloat = 1.65) {
        let p = NSBezierPath()
        for (i, xy) in points.enumerated() {
          let point = NSPoint(x: xy.0, y: xy.1)
          if i == 0 { p.move(to: point) } else { p.line(to: point) }
        }
        p.lineWidth = width
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        p.stroke()
      }
      NSColor.black.setStroke()
      switch self {
      case .scrollSelection:
        line([(7, 2), (3, 2), (3, 7)])
        line([(17, 2), (21, 2), (21, 7)])
        line([(3, 17), (3, 22), (7, 22)])
        line([(17, 22), (21, 22), (21, 17)])
        line([(12, 4.7), (12, 19.3)])
        line([(8.4, 8.3), (12, 4.7), (15.6, 8.3)])
        line([(8.4, 15.7), (12, 19.3), (15.6, 15.7)])
      case .insertText:
        // Short serifs distinguish the letter from the taller insertion cursor.
        line([(1.3, 8.2), (1.3, 5.6), (13, 5.6), (13, 8.2)], 1.6)
        line([(7.2, 5.6), (7.2, 18.3)], 2)
        line([(4.6, 18.3), (9.8, 18.3)], 1.6)
        line([(18.9, 3.5), (18.9, 20.5)], 1.6)
        line([(16.4, 3.5), (21.4, 3.5)], 1.6)
        line([(16.4, 20.5), (21.4, 20.5)], 1.6)
      case .diagonalPin:
        line([(14.8, 1.8), (22, 9.1), (19, 9.1), (13.7, 15.4),
              (13.7, 19.3), (5, 10.6), (9.2, 10.2), (14.5, 4.9), (14.8, 1.8)], 1.85)
        line([(9.4, 15), (2.5, 22.3)], 1.85)
      case .mosaicTiles:
        let alpha: [CGFloat] = [1, 0.53, 0.78, 0.32, 0.78, 1, 0.78, 1, 0.53]
        for (i, value) in alpha.enumerated() {
          NSColor.black.withAlphaComponent(value).setFill()
          NSRect(x: 1.5 + CGFloat(i % 3) * 7, y: 1.5 + CGFloat(i / 3) * 7, width: 7, height: 7)
            .fill()
        }
      case .translateText:
        for (text, x, y, size) in [("文", 0.0, -1.0, 13.3), ("A", 13.1, 8.1, 13.5)] {
          (text as NSString).draw(
            at: NSPoint(x: x, y: y),
            withAttributes: [
              .font: NSFont.systemFont(ofSize: size, weight: .semibold),
              .foregroundColor: NSColor.black,
            ])
        }
        line([(3.5, 14.9), (3.5, 18.8), (10, 18.8)], 1.35)
        line([(8.2, 16.6), (10.6, 18.8), (8.2, 21)], 1.35)
        line([(20.3, 7.7), (20.3, 4.5), (14.2, 4.5)], 1.35)
      case .cardLayers:
        line([(6.6, 7), (2, 7), (2, 21), (18.1, 21), (18.1, 17.3)])
        let frame = NSBezierPath(
          roundedRect: NSRect(x: 6.8, y: 2.2, width: 15.4, height: 14.4), xRadius: 1.9, yRadius: 1.9
        )
        frame.lineWidth = 1.7
        frame.stroke()
        line([(9.2, 13.6), (12.5, 10), (14.6, 12), (17, 9.2), (20, 12.3)], 1.25)
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = label
    return image
  }
}
