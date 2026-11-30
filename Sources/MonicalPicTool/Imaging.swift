import AppKit
import ImageIO
import UniformTypeIdentifiers

struct ToolError: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
func bitmap(_ width: Int, _ height: Int) -> CGContext? {
  guard width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max) else { return nil }
  let (bytes, overflow) = (width * 4).multipliedReportingOverflow(by: height)
  guard !overflow else { return nil }
  let info = CGImageAlphaInfo.premultipliedLast.rawValue
  if bytes <= 160_000_000 {
    return CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: width * 4, space: srgb, bitmapInfo: info)
  }
  // Reserve real disk blocks before mapping. An out-of-space error is recoverable here,
  // whereas a sparse mapping can raise SIGBUS on the first write to an unbacked page.
  guard let file = tmpfile() else { return nil }
  defer { fclose(file) }
  let fd = fileno(file)
  var allocation = fstore_t()
  allocation.fst_flags = UInt32(F_ALLOCATEALL)
  allocation.fst_posmode = F_PEOFPOSMODE
  allocation.fst_length = off_t(bytes)
  guard fcntl(fd, F_PREALLOCATE, &allocation) == 0, ftruncate(fd, off_t(bytes)) == 0,
    let ptr = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0), ptr != MAP_FAILED
  else { return nil }
  let context = CGContext(
    data: ptr, width: width, height: height, bitsPerComponent: 8,
    bytesPerRow: width * 4, space: srgb, bitmapInfo: info,
    releaseCallback: { size, data in
      if let data { munmap(data, Int(bitPattern: size)) }
    }, releaseInfo: UnsafeMutableRawPointer(bitPattern: bytes))
  if context == nil { munmap(ptr, bytes) }
  return context
}

// All editor and image coordinates have their origin at the top left.
func drawImage(_ image: CGImage, in rect: CGRect, context: CGContext) {
  context.saveGState()
  context.translateBy(x: rect.minX, y: rect.maxY)
  context.scaleBy(x: 1, y: -1)
  context.draw(image, in: CGRect(origin: .zero, size: rect.size))
  context.restoreGState()
}

func renderBitmap(_ size: CGSize, _ draw: (CGContext) -> Void) throws -> CGImage {
  guard let c = bitmap(Int(ceil(size.width)), Int(ceil(size.height))) else {
    throw ToolError("无法创建成图，请检查可用磁盘空间和内存。")
  }
  c.translateBy(x: 0, y: CGFloat(c.height))
  c.scaleBy(x: 1, y: -1)
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
  draw(c)
  NSGraphicsContext.restoreGraphicsState()
  guard let image = c.makeImage() else { throw ToolError("无法生成图片。") }
  return image
}

func pngData(_ image: CGImage) throws -> Data {
  let bytes = NSMutableData()
  guard
    let dest = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
  else {
    throw ToolError("无法创建 PNG 编码器。")
  }
  CGImageDestinationAddImage(dest, image, nil)
  guard CGImageDestinationFinalize(dest) else { throw ToolError("PNG 编码失败。") }
  return bytes as Data
}

extension CGImage {
  var dimensions: CGSize { CGSize(width: width, height: height) }
  var area: CGRect { CGRect(origin: .zero, size: dimensions) }
}
extension CGPoint {
  func offset(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: x + dx, y: y + dy) }
  func distance(_ p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }
}
func enclosing(_ a: CGPoint, _ b: CGPoint) -> CGRect {
  CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
}
func linePath(_ points: [CGPoint], closed: Bool = false) -> CGPath {
  let path = CGMutablePath()
  if let first = points.first {
    path.move(to: first)
    for p in points.dropFirst() { path.addLine(to: p) }
    if closed { path.closeSubpath() }
  }
  return path
}

final class PixelSampler {
  let buffer: CGContext
  init(_ image: CGImage) throws {
    guard let c = bitmap(image.width, image.height) else { throw ToolError("无法读取屏幕像素。") }
    c.draw(image, in: image.area)
    buffer = c
  }
  func coordinates(at point: CGPoint) -> (x: Int, y: Int) {
    (min(buffer.width - 1, max(0, Int(point.x))), min(buffer.height - 1, max(0, Int(point.y))))
  }
  func color(_ point: CGPoint) -> NSColor {
    let (x, y) = coordinates(at: point)
    let ptr = buffer.data!.assumingMemoryBound(to: UInt8.self) + y * buffer.bytesPerRow + x * 4
    return NSColor(
      srgbRed: CGFloat(ptr[0]) / 255, green: CGFloat(ptr[1]) / 255, blue: CGFloat(ptr[2]) / 255,
      alpha: 1)
  }
  func hex(_ point: CGPoint) -> String {
    let c = color(point)
    return String(
      format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)),
      Int(round(c.blueComponent * 255)))
  }
}

enum Outline {
  case rectangle, rounded
  case free([CGPoint])
  func path(in rect: CGRect) -> CGPath {
    switch self {
    case .rectangle: return CGPath(rect: rect, transform: nil)
    case .rounded:
      let radius = min(28, min(rect.width, rect.height) / 4)
      return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    case .free(let points): return linePath(points, closed: true)
    }
  }
}
enum MarkKind { case box, arrow, pen, text, mosaic, translation }
struct Mark {
  let id = UUID()
  var kind: MarkKind
  var points: [CGPoint]
  var text = ""
  var fontSize: CGFloat = 22
  var weight: CGFloat = 4
  var replacedRect: CGRect?
  var fill: NSColor = .white
  var ink: NSColor = .systemOrange
  var shape: AnnotationShape = .rectangle
  var outlineColor: NSColor?
  var outlineWidth: CGFloat = 3
  var doubleEnded = false
  var fontWeight: AnnotationFontWeight = .regular
  var opacity: CGFloat = 1
  var mosaicBlockSize = 14

  var style: AnnotationStyle {
    get {
      AnnotationStyle(
        shape: shape, weight: weight, color: ink, outline: outlineColor, outlineWidth: outlineWidth,
        doubleEnded: doubleEnded, fontSize: fontSize, fontWeight: fontWeight, opacity: opacity,
        mosaicBlockSize: mosaicBlockSize)
    }
    set {
      shape = newValue.shape
      weight = newValue.weight
      ink = newValue.color
      outlineColor = newValue.outline
      outlineWidth = newValue.outlineWidth
      doubleEnded = newValue.doubleEnded
      fontSize = newValue.fontSize
      fontWeight = newValue.fontWeight
      opacity = newValue.opacity
      mosaicBlockSize = newValue.mosaicBlockSize
    }
  }
  func textAttributes(scale: CGFloat = 1) -> [NSAttributedString.Key: Any] {
    [
      .foregroundColor: ink.withAlphaComponent(opacity),
      .font: NSFont.systemFont(ofSize: fontSize * scale, weight: fontWeight.value),
    ]
  }
  func textHeight(width: CGFloat) -> CGFloat {
    ceil(
      (text as NSString).boundingRect(
        with: CGSize(width: width, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: textAttributes()
      ).height) + 3
  }
  var bounds: CGRect {
    guard let a = points.first else { return .zero }
    if points.count == 1 { return CGRect(origin: a, size: CGSize(width: 1, height: 1)) }
    let xs = points.map(\.x)
    let ys = points.map(\.y)
    return CGRect(
      x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
  }
  var strokePath: CGPath {
    let path = CGMutablePath()
    if let first = points.first {
      path.move(to: first)
      if points.count == 1 {
        path.addLine(to: first.offset(0.1, 0.1))
      } else {
        for p in points.dropFirst() { path.addLine(to: p) }
      }
    }
    return path.copy(strokingWithWidth: weight, lineCap: .round, lineJoin: .round, miterLimit: 2)
  }
  func hit(_ p: CGPoint, tolerance: CGFloat) -> Bool {
    switch kind {
    case .box, .arrow:
      let path = kind == .box ? shape.path(in: bounds) : arrowPath
      return (kind == .arrow && path.contains(p))
        || path.copy(
          strokingWithWidth: weight + 2 * (tolerance + (kind == .box && outlineColor != nil ? outlineWidth : 0)), lineCap: .round, lineJoin: .round,
          miterLimit: 2
        ).contains(p)
    case .pen:
      let radius = weight / 2 + (outlineColor == nil ? 0 : outlineWidth) + tolerance
      return points.first.map { $0.distance(p) <= radius } == true
        || penCenterline.copy(
          strokingWithWidth: radius * 2, lineCap: .round, lineJoin: .round,
          miterLimit: 2
        ).contains(p)
    case .mosaic:
      return linePath(points).copy(
        strokingWithWidth: max(weight, 2 * tolerance), lineCap: .round, lineJoin: .round,
        miterLimit: 2
      ).contains(p)
        || points.first.map { $0.distance(p) < tolerance } == true
    default: return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
    }
  }
}
enum CardGradient: String, CaseIterable {
  case tide = "海雾 · 双色渐变"
  case sunset = "晚霞 · 三色渐变"
  case prism = "柔彩 · 五色渐变"

  func draw(in rect: CGRect, context c: CGContext) {
    let stops: [Int]
    switch self {
    case .tide: stops = [0xD1CBEA, 0x94D2CA]
    case .sunset: stops = [0xFFD6A5, 0xF1A7BA, 0xABA9DB]
    case .prism: stops = [0xEEABB9, 0xF4CF96, 0xD3DE9F, 0x91CFCA, 0xA8ADDF]
    }
    let colors = stops.map { rgb in
      NSColor(
        srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
        blue: CGFloat(rgb & 255) / 255, alpha: 1
      ).cgColor
    }
    guard let gradient = CGGradient(colorsSpace: srgb, colors: colors as CFArray, locations: nil)
    else { return }
    c.saveGState()
    c.clip(to: rect)
    c.translateBy(x: rect.minX, y: rect.minY)
    c.scaleBy(x: rect.width, y: rect.height)
    c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 1, y: 1), options: [])
    c.restoreGState()
  }
}
struct CardStyle {
  var gradient: CardGradient?
  var enabled = false
  var margin: CGFloat = 36
  var color = NSColor(srgbRed: 0.77, green: 0.83, blue: 0.68, alpha: 1)
  var shadow = true
}
struct Watermark {
  var image: CGImage
  var widthFraction: CGFloat
  var opacity: CGFloat
  var corner: Int
  var position: CGPoint?
  func rect(in bounds: CGRect) -> CGRect {
    let w = bounds.width * widthFraction
    let h = min(bounds.height * 0.4, w * CGFloat(image.height) / CGFloat(image.width))
    let width = h * CGFloat(image.width) / CGFloat(image.height)
    let gap = min(16, min(bounds.width, bounds.height) * 0.04)
    let anchor = position ?? CGPoint(x: corner % 2 == 0 ? 1 : 0, y: corner < 2 ? 1 : 0)
    return CGRect(
      x: gap + max(0, bounds.width - width - 2 * gap) * anchor.x,
      y: gap + max(0, bounds.height - h - 2 * gap) * anchor.y, width: width, height: h)
  }
  mutating func move(by delta: CGPoint, in bounds: CGRect) {
    let r = rect(in: bounds)
    let gap = min(16, min(bounds.width, bounds.height) * 0.04)
    let x = (r.minX + delta.x - gap) / max(1, bounds.width - r.width - gap * 2)
    let y = (r.minY + delta.y - gap) / max(1, bounds.height - r.height - gap * 2)
    position = CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
  }
}
final class Picture {
  private(set) var base: CGImage
  var outline: Outline
  var marks: [Mark] = []
  var card = CardStyle()
  var logo: Watermark?
  var showTranslations = true
  private var mosaics: [Int: CGImage] = [:]
  init(_ base: CGImage, outline: Outline = .rectangle) {
    self.base = base
    self.outline = outline
  }
  func recrop(_ image: CGImage, outline: Outline, dx: CGFloat, dy: CGFloat) {
    base = image
    self.outline = outline
    mosaics.removeAll()
    for i in marks.indices {
      marks[i].points = marks[i].points.map { $0.offset(dx, dy) }
      marks[i].replacedRect = marks[i].replacedRect?.offsetBy(dx: dx, dy: dy)
    }
  }
  var pad: CGFloat { card.enabled ? card.margin : 0 }
  var size: CGSize {
    CGSize(width: CGFloat(base.width) + pad * 2, height: CGFloat(base.height) + pad * 2)
  }
  func savePNG(to url: URL) throws { try pngData(render()).write(to: url, options: .atomic) }
  func render() throws -> CGImage {
    if case .rectangle = outline, !card.enabled, marks.isEmpty, logo == nil { return base }
    return try renderBitmap(size) { self.draw(in: $0) }
  }
  func draw(in c: CGContext, omittingText id: UUID? = nil) {
    let mask = outline.path(in: base.area)
    if card.enabled {
      let paper = CGRect(origin: .zero, size: size)
      if let gradient = card.gradient {
        gradient.draw(in: paper, context: c)
      } else {
        c.setFillColor(card.color.cgColor)
        c.fill(paper)
      }
    }
    c.saveGState()
    c.translateBy(x: pad, y: pad)
    if card.enabled && card.shadow {
      c.saveGState()
      c.setShadow(
        offset: CGSize(width: 0, height: -5), blur: min(pad, 20),
        color: NSColor.black.withAlphaComponent(0.4).cgColor)
      c.addPath(mask)
      c.setFillColor(NSColor.black.cgColor)
      c.fillPath()
      c.restoreGState()
    }
    c.addPath(mask)
    c.clip()
    drawImage(base, in: base.area, context: c)
    if showTranslations {
      for mark in marks where mark.kind == .translation {
        if let original = mark.replacedRect {
          c.setFillColor(mark.fill.cgColor)
          c.fill(original)
        }
      }
    }
    for mark in marks
    where mark.id != id && mark.kind != .mosaic && (showTranslations || mark.kind != .translation) {
      draw(mark, in: c)
    }
    for mark in marks where mark.kind == .mosaic { draw(mark, in: c) }
    if let logo {
      c.saveGState()
      c.setAlpha(logo.opacity)
      drawImage(logo.image, in: logo.rect(in: base.area), context: c)
      c.restoreGState()
    }
    c.restoreGState()
  }
  private func draw(_ m: Mark, in c: CGContext) {
    guard !m.points.isEmpty else { return }
    c.saveGState()
    defer { c.restoreGState() }
    c.setStrokeColor(m.ink.cgColor)
    c.setLineWidth(m.weight)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    switch m.kind {
    case .pen, .box:
      let centerline = m.kind == .box ? m.shape.path(in: m.bounds) : m.penCenterline
      func stroke(_ color: NSColor, width: CGFloat) {
        if m.points.count == 1 {
          let point = m.points[0]
          c.setFillColor(color.cgColor)
          c.fillEllipse(
            in: CGRect(x: point.x - width / 2, y: point.y - width / 2, width: width, height: width))
        } else {
          c.addPath(centerline)
          c.setStrokeColor(color.cgColor)
          c.setLineWidth(width)
          c.strokePath()
        }
      }
      if let outline = m.outlineColor { stroke(outline, width: m.weight + 2 * m.outlineWidth) }
      stroke(m.ink, width: m.weight)
    case .arrow:
      c.addPath(m.arrowPath)
      c.setFillColor(m.ink.cgColor)
      if let outline = m.outlineColor {
        c.setLineWidth(max(1, m.weight * 0.26))
        c.setStrokeColor(outline.cgColor)
        c.drawPath(using: .fillStroke)
      } else {
        c.fillPath()
      }
    case .mosaic:
      c.addPath(m.strokePath)
      c.clip()
      let block = max(1, m.mosaicBlockSize)
      if mosaics[block] == nil,
        let reduced = bitmap(max(1, base.width / block), max(1, base.height / block))
      {
        reduced.interpolationQuality = .high
        reduced.draw(base, in: CGRect(x: 0, y: 0, width: reduced.width, height: reduced.height))
        mosaics[block] = reduced.makeImage()
      }
      if let mosaic = mosaics[block] {
        c.interpolationQuality = .none
        drawImage(mosaic, in: base.area, context: c)
      } else {
        c.setFillColor(NSColor.black.cgColor)
        c.fill(base.area)
      }
    case .text, .translation:
      var size = m.fontSize
      let rect = m.bounds
      if m.kind == .translation {
        c.setFillColor(m.fill.cgColor)
        c.fill(rect)
      }
      var attrs = m.textAttributes()
      let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
      let str = m.text as NSString
      while m.kind == .translation && size > 8
        && str.boundingRect(
          with: CGSize(width: rect.width, height: 100000), options: options, attributes: attrs
        ).height > rect.height
      {
        size -= 1
        attrs[.font] = NSFont.systemFont(ofSize: size)
      }
      if m.kind == .text, let outline = m.outlineColor {
        // Composite opacity once, after drawing the outside edge and the full glyph fill.
        c.setAlpha(m.opacity)
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        var border = attrs
        border[.strokeWidth] = 200 * m.outlineWidth / m.fontSize
        border[.strokeColor] = outline
        str.draw(with: rect, options: options, attributes: border)
        attrs[.foregroundColor] = m.ink
        str.draw(with: rect, options: options, attributes: attrs)
        c.endTransparencyLayer()
      } else {
        str.draw(with: rect, options: options, attributes: attrs)
      }
      if m.kind == .translation
        && str.boundingRect(
          with: CGSize(width: rect.width, height: 100000), options: options, attributes: attrs
        ).height > rect.height + 1
      {
        ("…" as NSString).draw(
          at: CGPoint(x: rect.maxX - 9, y: rect.maxY - 11),
          withAttributes: [
            .font: NSFont.boldSystemFont(ofSize: 9), .foregroundColor: NSColor.systemOrange,
          ])
      }
    }
  }
}
