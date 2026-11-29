import AppKit

enum AnnotationShape: String, CaseIterable {
  case rectangle = "矩形"
  case circle = "圆形"
  case ellipse = "椭圆"
  case triangle = "三角形"
  case star = "五角星"

  func path(in r: CGRect) -> CGPath {
    switch self {
    case .rectangle: return CGPath(rect: r, transform: nil)
    case .circle:
      let d = min(r.width, r.height)
      return CGPath(
        ellipseIn: CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d), transform: nil
      )
    case .ellipse: return CGPath(ellipseIn: r, transform: nil)
    case .triangle:
      return linePath(
        [
          CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY),
          CGPoint(x: r.minX, y: r.maxY),
        ], closed: true)
    case .star:
      let vertices = (0..<10).map { i -> CGPoint in
        let angle = CGFloat(i) * .pi / 5 - .pi / 2
        let radius: CGFloat = i.isMultiple(of: 2) ? 1 : 0.382
        return CGPoint(
          x: r.midX + cos(angle) * radius * r.width / 2,
          y: r.midY + sin(angle) * radius * r.height / 2)
      }
      return linePath(vertices, closed: true)
    }
  }
}

enum AnnotationFontWeight: String, CaseIterable {
  case regular = "常规"
  case medium = "中等"
  case bold = "粗体"
  case heavy = "特粗"
  var value: NSFont.Weight {
    switch self {
    case .regular: return .regular
    case .medium: return .medium
    case .bold: return .bold
    case .heavy: return .heavy
    }
  }
}

struct AnnotationStyle {
  var shape: AnnotationShape = .rectangle
  var weight: CGFloat = 4
  var color: NSColor = .systemOrange
  var outline: NSColor?
  var outlineWidth: CGFloat = 3
  var doubleEnded = false
  var fontSize: CGFloat = 22
  var fontWeight: AnnotationFontWeight = .regular
  var opacity: CGFloat = 1
  var mosaicBlockSize = 14
}

extension Mark {
  // A cubic through each sample uses the same tangent on both sides of a join.
  // Limit its reach to the shorter adjacent segment to handle rapid reversals.
  var penCenterline: CGPath {
    let path = CGMutablePath()
    guard let start = points.first else { return path }
    path.move(to: start)
    var incoming = CGPoint.zero
    for i in points.indices.dropFirst() {
      let previous = points[i - 1]
      let current = points[i]
      var outgoing = CGPoint.zero
      if i + 1 < points.count {
        let next = points[i + 1]
        let span = previous.distance(next)
        if span > 0 {
          let fraction = min(previous.distance(current), current.distance(next)) / (3 * span)
          outgoing = CGPoint(
            x: (next.x - previous.x) * fraction, y: (next.y - previous.y) * fraction)
        }
      }
      path.addCurve(
        to: current, control1: previous.offset(incoming.x, incoming.y),
        control2: current.offset(-outgoing.x, -outgoing.y))
      incoming = outgoing
    }
    return path
  }

  var arrowPath: CGPath {
    guard let a = points.first, let b = points.last else { return CGMutablePath() }
    let length = a.distance(b)
    guard length > 0 else { return CGMutablePath() }
    let head = min(length * (doubleEnded ? 0.44 : 0.65), max(14, weight * 3.5))
    let stem = min(weight / 2, length / 3)
    let wing = max(stem * 1.65, head * 0.46)
    let tail = doubleEnded ? head : 0
    var vertices = [
      CGPoint(x: tail, y: -stem), CGPoint(x: length - head, y: -stem),
      CGPoint(x: length - head, y: -wing), CGPoint(x: length, y: 0),
      CGPoint(x: length - head, y: wing),
      CGPoint(x: length - head, y: stem), CGPoint(x: tail, y: stem),
    ]
    if doubleEnded {
      vertices += [CGPoint(x: head, y: wing), .zero, CGPoint(x: head, y: -wing)]
    }
    let dx = (b.x - a.x) / length
    let dy = (b.y - a.y) / length
    return linePath(
      vertices.map { a.offset($0.x * dx - $0.y * dy, $0.x * dy + $0.y * dx) }, closed: true)
  }
}
