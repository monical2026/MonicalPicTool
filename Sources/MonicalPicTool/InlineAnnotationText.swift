import AppKit

@MainActor
final class InlineAnnotationText: NSTextView {
  weak var canvas: Canvas?
  override func keyDown(with event: NSEvent) {
    if !hasMarkedText() {
      if event.keyCode == 53 {
        canvas?.finishTyping(cancel: true)
        return
      }
      if (event.keyCode == 36 || event.keyCode == 76) && event.modifierFlags.contains(.command) {
        canvas?.finishTyping()
        return
      }
    }
    super.keyDown(with: event)
  }
  override func didChangeText() {
    super.didChangeText()
    canvas?.syncTypedText()
  }
}

extension Canvas {
  func beginTyping(at index: Int, isNew: Bool) {
    let m = picture.marks[index]
    originalText = isNew ? nil : m
    editingTextID = m.id
    selected = index
    textMinimumHeight = m.bounds.height
    let v = InlineAnnotationText(frame: .zero)
    inlineText = v
    v.canvas = self
    v.isRichText = false
    v.drawsBackground = false
    v.isHorizontallyResizable = false
    v.isVerticallyResizable = false
    v.textContainerInset = .zero
    v.textContainer?.lineFragmentPadding = 0
    v.textContainer?.widthTracksTextView = true
    var attrs = m.textAttributes(scale: zoom)
    if m.outlineColor != nil { attrs[.foregroundColor] = NSColor.clear }
    v.textStorage?.setAttributedString(NSAttributedString(string: m.text, attributes: attrs))
    v.typingAttributes = attrs
    v.insertionPointColor = m.ink
    v.setAccessibilityLabel("标注文字")
    addSubview(v)
    layoutTypedText(m.bounds)
    v.setSelectedRange(NSRange(location: (m.text as NSString).length, length: 0))
    window?.makeFirstResponder(v)
    needsDisplay = true
  }
  private func layoutTypedText(_ r: CGRect) {
    inlineText?.frame = CGRect(
      x: (r.minX + picture.pad) * zoom, y: (r.minY + picture.pad) * zoom, width: r.width * zoom,
      height: r.height * zoom)
  }
  func syncTypedText() {
    guard let v = inlineText, let i = picture.marks.firstIndex(where: { $0.id == editingTextID })
    else { return }
    let rect = picture.marks[i].bounds
    picture.marks[i].text = v.string
    let height = picture.marks[i].textHeight(width: rect.width)
    picture.marks[i].points[1] = CGPoint(
      x: rect.maxX,
      y: min(picture.base.area.maxY, rect.minY + max(textMinimumHeight, height)))
    layoutTypedText(picture.marks[i].bounds)
    app.changed()
    needsDisplay = true
  }
  func finishTyping(cancel: Bool = false) {
    guard let v = inlineText, let i = picture.marks.firstIndex(where: { $0.id == editingTextID })
    else { return }
    if v.hasMarkedText() { v.unmarkText() }
    if !cancel { syncTypedText() }
    if cancel, let originalText {
      picture.marks[i] = originalText
    } else if cancel || v.string.isEmpty {
      picture.marks.remove(at: i)
      selected = nil
    }
    editingTextID = nil
    originalText = nil
    inlineText = nil
    v.removeFromSuperview()
    window?.makeFirstResponder(self)
    needsDisplay = true
    app.refreshThumbnail()
  }
}
