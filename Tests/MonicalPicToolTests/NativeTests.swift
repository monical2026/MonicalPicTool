import AppKit
import Testing

@testable import MonicalPicTool

private func sheet(_ width: Int = 380, _ height: Int = 1400) throws -> CGImage {
  try renderBitmap(CGSize(width: width, height: height)) { c in
    // Two-dimensional deterministic texture plus line numbers reveals a wrong seam.
    var rng: UInt64 = 12345
    for y in stride(from: 0, to: height, by: 5) {
      for x in stride(from: 0, to: width, by: 18) {
        rng = rng &* 6_364_136_223_846_793_005 &+ 1
        let shade = CGFloat(rng >> 56) / 255
        c.setFillColor(gray: shade, alpha: 1)
        c.fill(CGRect(x: x, y: y, width: 18, height: 5))
      }
      if y % 35 == 0 {
        ("\(y)" as NSString).draw(
          at: CGPoint(x: 2, y: y),
          withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black])
      }
    }
  }
}
private func pixels(_ im: CGImage) throws -> Data {
  let s = try PixelSampler(im).buffer
  return Data(bytes: s.data!, count: s.height * s.bytesPerRow)
}
private func alpha(_ im: CGImage, _ x: Int, _ y: Int) throws -> UInt8 {
  let c = try PixelSampler(im).buffer
  return c.data!.assumingMemoryBound(to: UInt8.self)[y * c.bytesPerRow + x * 4 + 3]
}
// Finish launching before AppKit opens any test window or enters a modal event loop.
@MainActor private let nativeTestApplication: NSApplication = {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  app.finishLaunching()
  return app
}()

@Suite(.serialized) struct NativeTests {
  @Test func testBidirectionalReplayOfRetinaReader() throws {
    let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let fixture = project.appendingPathComponent(
      "docs/plans/macos-capture/evidence/authorized-scroll.png")
    let source = try #require(CGImageSourceCreateWithURL(fixture as CFURL, nil))
    let original = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let stitcher = try Stitcher()
    let viewportHeight = 960
    let last = original.height - viewportHeight
    let offsets = [
      1000, 770, 510, 250, 0, 230, 470, 700, 950, 1210, 1440, 1290, 1530,
      1770, 2000, 2260, last,
    ]
    for y in offsets {
      let frame = try #require(
        original.cropping(
          to: CGRect(
            x: 0, y: y, width: original.width, height: viewportHeight)))
      _ = try stitcher.append(frame)
    }
    #expect(stitcher.initialFrameOffset == offsets[0])
    #expect(stitcher.height == original.height)
    #expect(try pixels(stitcher.finish()) == pixels(original))
  }

  @Test @MainActor func testOverviewFollowsAcceptedViewportAndToolbarLayout() throws {
    _ = nativeTestApplication
    let src = try sheet(480, 1400)
    let stitch = try Stitcher()
    var lastThumbnail: CGImage?
    for y in [400, 285, 160, 285, 400, 535] {
      let crop = try #require(src.cropping(to: CGRect(x: 0, y: y, width: 480, height: 430)))
      _ = try stitch.append(crop)
      let summary = try #require(stitch.preview)
      let start = y - (400 - stitch.initialFrameOffset)
      #expect(abs(summary.viewport.lowerBound - Double(start) / Double(stitch.height)) < 0.0001)
      #expect(
        abs(summary.viewport.upperBound - Double(start + 430) / Double(stitch.height)) < 0.0001)
      if y == 160 { lastThumbnail = summary.image }
      if y == 285, let lastThumbnail { #expect(lastThumbnail === summary.image) }
    }
    let monitor = CGRect(x: -1000, y: 90, width: 1000, height: 700)
    let mask = ScrollMask(
      screen: monitor, selection: CGRect(x: -820, y: 190, width: 480, height: 430))
    #expect(mask.overview.frame.size == CGSize(width: 232, height: 430))
    #expect(!mask.overview.frame.intersects(mask.selection))
    #expect(mask.bounds.contains(mask.overview.frame))
    let app = Controller()
    app.openLongEditor(Picture(src))
    defer { app.endSession(restore: false) }
    let strip = try #require(app.strip)
    let scroll = try #require(app.scroller)
    let root = try #require(app.editor?.contentView)
    let zoom = try #require(strip.button(named: "缩小"))
    let done = try #require(strip.button(named: "复制整图"))
    let cancel = try #require(strip.button(named: "取消"))
    strip.highlight("文字")
    #expect(cancel.contentTintColor == ToolStrip.cancelColor)
    #expect(done.contentTintColor == ToolStrip.confirmColor)
    #expect(cancel.layer?.backgroundColor?.alpha == 0 && done.layer?.backgroundColor?.alpha == 0)
    #expect(zoom.convert(zoom.bounds, to: root).maxY < scroll.frame.minY)
    #expect(
      abs(zoom.convert(zoom.bounds, to: root).midY - done.convert(done.bounds, to: root).midY) <= 1)
    #expect(done.convert(done.bounds, to: root).maxX <= root.bounds.maxX)
    let old = app.zoomReadout?.stringValue
    app.zoom(by: 0.8)
    #expect(old != app.zoomReadout?.stringValue)
    let floating = app.buildStrip(long: false)
    #expect(floating.buttons.spacing == 10)
  }

  @Test @MainActor func testLongEditorCanvasSizeStaysCenteredAtRight() throws {
    _ = nativeTestApplication
    let app = Controller()
    app.openLongEditor(Picture(try sheet(240, 480)))
    defer { app.endSession(restore: false) }
    let window = try #require(app.editor)
    let accessory = try #require(window.titlebarAccessoryViewControllers.first)
    let label = try #require(accessory.view.subviews.compactMap { $0 as? NSTextField }.first)
    for width in [900, 720] {
      window.setContentSize(NSSize(width: width, height: 450))
      app.updateEditorDimensions(CGSize(width: width, height: 106030))
      window.contentView?.superview?.layoutSubtreeIfNeeded()
      let rect = label.convert(label.bounds, to: nil)
      let titlebarMidY = (window.contentLayoutRect.maxY + window.frame.height) / 2
      #expect(abs(rect.midY - titlebarMidY) <= 1)
      #expect(window.frame.width - rect.maxX <= 16 && rect.maxX <= window.frame.width)
      #expect(label.stringValue == "\(width) × 106030 px")
      #expect(label.frame.width >= label.intrinsicContentSize.width)
    }
  }

  @Test @MainActor func testScrollCaptureToolbarEditAndCancel() async throws {
    _ = nativeTestApplication
    let board = NSPasteboard.withUniqueName()
    let app = Controller(clipboard: board)
    defer {
      app.endSession(restore: false)
      board.releaseGlobally()
    }
    let image = try sheet(240, 180)
    for action in ["编辑", "取消"] {
      let pic = Picture(image)
      app.canvas = Canvas(frame: image.area, picture: pic, app: app)
      app.recorder = try ScrollRecorder(first: image) { _, _, _, _ in }
      let bar = app.buildRecordingStrip(width: image.width, height: image.height)
      #expect(bar.labels == ["编辑", "取消"])
      #expect(app.recordingLabel?.stringValue == "●  滚动中")
      #expect(app.recordingSize?.stringValue == "240 × 180 px")
      app.updateRecordingStatus(.realign)
      #expect(app.recordingLabel?.stringValue.contains("回滚") == true)
      #expect(app.recordingSize?.stringValue == "240 × 180 px")
      let count = board.changeCount
      let button = try #require(bar.button(named: action))
      #expect(button.sendAction(button.action, to: button.target))
      if action == "编辑" {
        let deadline = ContinuousClock.now + .seconds(3)
        while app.editor == nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(app.editor != nil && board.changeCount == count)
        let copy = try #require(app.strip?.button(named: "复制整图"))
        #expect(copy.sendAction(copy.action, to: copy.target))
        #expect(board.data(forType: .png) != nil)
      } else {
        #expect(app.canvas == nil && app.editor == nil && board.changeCount == count)
      }
    }
  }

  @Test func testColorsAndCoordinates() throws {
    let image = try renderBitmap(CGSize(width: 180, height: 100)) { c in
      c.setFillColor(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).cgColor)
      c.fill(CGRect(x: 0, y: 0, width: 180, height: 35))
      c.setFillColor(NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).cgColor)
      c.fill(CGRect(x: 0, y: 35, width: 180, height: 65))
    }
    let s = try PixelSampler(image)
    #expect(s.hex(CGPoint(x: 14, y: 10)) == "#FF0000")
    #expect(s.hex(CGPoint(x: 14, y: 80)) == "#0000FF")
    #expect((try pixels(image)) == (try pixels(Picture(image).render())))
  }
  @Test func testOutsideStrokeKeepsInkAndRoundCaps() throws {
    let base = try renderBitmap(CGSize(width: 160, height: 90)) { c in
      c.setFillColor(NSColor.black.cgColor)
      c.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
    }
    let doc = Picture(base)
    var pen = Mark(
      kind: .pen, points: [CGPoint(x: 30, y: 40), CGPoint(x: 110, y: 40)],
      weight: 12, ink: .red, outlineColor: .white, outlineWidth: 5)
    doc.marks = [pen]
    let rendered = try PixelSampler(doc.render())
    for x in 30...110 {
      #expect(rendered.hex(CGPoint(x: x, y: 40)) == "#FF0000")
      #expect(rendered.hex(CGPoint(x: x, y: 31)) == "#FFFFFF")
      #expect(rendered.hex(CGPoint(x: x, y: 48)) == "#FFFFFF")
    }
    for p in [CGPoint(x: 21, y: 40), CGPoint(x: 118, y: 40), CGPoint(x: 23, y: 34)] {
      #expect(rendered.hex(p) == "#FFFFFF")
      #expect(pen.hit(p, tolerance: 0))
    }
    pen.points = [CGPoint(x: 30, y: 40)]
    doc.marks = [pen]
    let dot = try PixelSampler(doc.render())
    #expect(dot.hex(CGPoint(x: 30, y: 40)) == "#FF0000")
    #expect(dot.hex(CGPoint(x: 30, y: 49)) == "#FFFFFF")
    let box = Mark(kind: .box, points: [CGPoint(x: 25, y: 25), CGPoint(x: 135, y: 65)],
      weight: 10, ink: .red, outlineColor: .white, outlineWidth: 4)
    doc.marks = [box]
    let shape = try PixelSampler(doc.render())
    for x in 34...125 {
      for y in [18, 31] { #expect(shape.hex(CGPoint(x: x, y: y)) == "#FFFFFF") }
      #expect(shape.hex(CGPoint(x: x, y: 21)) == "#FF0000")
      #expect(shape.hex(CGPoint(x: x, y: 28)) == "#FF0000")
    }
    #expect(shape.hex(CGPoint(x: 19, y: 21)) == "#FFFFFF")
    #expect(box.hit(CGPoint(x: 18, y: 40), tolerance: 0))
    var text = Mark(
      kind: .text, points: [.zero, CGPoint(x: 150, y: 85)], text: "重点",
      fontSize: 36, ink: .blue, fontWeight: .bold)
    func colorCounts(_ mark: Mark) throws -> (blue: Int, white: Int) {
      doc.marks = [mark]
      let bitmap = try PixelSampler(doc.render()).buffer
      let data = try #require(bitmap.data?.assumingMemoryBound(to: UInt8.self))
      var blue = 0
      var white = 0
      for y in 0..<bitmap.height {
        for x in 0..<bitmap.width {
          let p = data + y * bitmap.bytesPerRow + 4 * x
          if p[0] == 0 && p[1] == 0 && p[2] == 255 { blue += 1 }
          if p[0] == 255 && p[1] == 255 && p[2] == 255 { white += 1 }
        }
      }
      return (blue, white)
    }
    let plain = try colorCounts(text)
    text.outlineColor = .white
    text.outlineWidth = 2
    let thin = try colorCounts(text)
    text.outlineWidth = 5
    let thick = try colorCounts(text)
    #expect(plain.blue > 0 && plain.blue == thin.blue && thin.blue == thick.blue)
    #expect(thick.white > thin.white && thin.white > 0)
  }
  @Test func testOutlinesPrivacyAndExport() throws {
    let base = try sheet(300, 180)
    let doc = Picture(base, outline: .rounded)
    #expect((try alpha(doc.render(), 0, 0)) == (0))
    doc.outline = .free([CGPoint(x: 5, y: 5), CGPoint(x: 285, y: 5), CGPoint(x: 5, y: 175)])
    #expect((try alpha(doc.render(), 260, 150)) == (0))
    #expect((try alpha(doc.render(), 20, 30)) == (255))
    doc.outline = .rectangle
    doc.marks = [
      Mark(kind: .mosaic, points: [CGPoint(x: 20, y: 25), CGPoint(x: 95, y: 30)], weight: 28),
      Mark(kind: .mosaic, points: [CGPoint(x: 80, y: 100), CGPoint(x: 145, y: 100)], weight: 28),
    ]
    let mosaic = try PixelSampler(doc.render())
    let original = try PixelSampler(base)
    #expect(mosaic.hex(CGPoint(x: 50, y: 25)) != original.hex(CGPoint(x: 50, y: 25)))
    #expect(mosaic.hex(CGPoint(x: 120, y: 100)) != original.hex(CGPoint(x: 120, y: 100)))
    #expect(mosaic.hex(CGPoint(x: 180, y: 150)) == original.hex(CGPoint(x: 180, y: 150)))
    doc.card.enabled = true
    doc.card.margin = 24
    let logo = try renderBitmap(CGSize(width: 40, height: 20)) { c in
      c.setFillColor(NSColor.red.cgColor)
      c.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
    }
    doc.logo = Watermark(image: logo, widthFraction: 0.2, opacity: 1, corner: 0)
    let result = try doc.render()
    let bytes = try pngData(result)
    let src = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
    #expect(CGImageSourceGetCount(src) == 1)
    #expect(result.width == 348)
    #expect(result.height == 228)
    #expect((try pixels(CGImageSourceCreateImageAtIndex(src, 0, nil)!)) == (try pixels(result)))
  }
  @Test func testScrollingRecoveryAndExactPixels() throws {
    let img = try sheet()
    func frame(_ y: Int) -> CGImage {
      img.cropping(to: CGRect(x: 0, y: y, width: img.width, height: 400))!
    }
    let builder = try Stitcher()
    for top in [0, 58, 119, 119, 45, 119, 178, 242, 310, 391, 460] {
      _ = try builder.append(frame(top))
    }
    #expect(builder.height == 860)
    #expect(
      (try pixels(builder.finish()))
        == (try pixels(img.cropping(to: CGRect(x: 0, y: 0, width: img.width, height: 860))!)))
    let before = builder.height
    _ = try builder.append(frame(950))
    #expect(builder.height == before)
    _ = try builder.append(frame(500))
    #expect(builder.height == 900)
  }
  @Test func testBidirectionalStitchingAndOriginalAnnotations() throws {
    let page = try sheet(360, 2400)
    let h = 400
    func frame(_ y: Int) throws -> CGImage {
      try #require(page.cropping(to: CGRect(x: 0, y: y, width: page.width, height: h)))
    }
    for offsets in [
      [680, 590, 490, 310, 170, 40],
      [680, 770, 930, 820, 690, 550, 430, 380],
      [680, 540, 410, 280, 280, 420, 600, 745, 910, 1060, 950, 780, 610, 420, 270, 130, 30],
    ] {
      let stitch = try Stitcher()
      var top = offsets[0]
      var bottom = top + h
      for y in offsets {
        _ = try stitch.append(frame(y))
        top = min(y, top)
        bottom = max(y + h, bottom)
        #expect(stitch.height == bottom - top)
        #expect(stitch.initialFrameOffset == offsets[0] - top)
      }
      let output = try stitch.finish()
      let expected = try #require(
        page.cropping(to: CGRect(x: 0, y: top, width: page.width, height: bottom - top)))
      #expect(try pixels(output) == pixels(expected))
      let original = try Picture(frame(offsets[0]))
      let r = CGRect(x: 20, y: 50, width: 80, height: 25)
      original.marks = [
        Mark(
          kind: .translation, points: [r.origin, CGPoint(x: r.maxX, y: r.maxY)], replacedRect: r),
        Mark(kind: .mosaic, points: [CGPoint(x: 10, y: 80)]),
      ]
      let result = ScrolledImage(image: output, initialFrameOffset: stitch.initialFrameOffset)
        .picture(from: original)
      let dy = CGFloat(offsets[0] - top)
      #expect(result.marks[0].replacedRect == r.offsetBy(dx: 0, dy: dy))
      #expect(result.marks[0].points[0] == r.origin.offset(0, dy))
      #expect(result.marks[1].points[0] == CGPoint(x: 10, y: 80 + dy))
      #expect(original.marks[0].points[0] == r.origin)
    }
  }

  @Test func testPinnedHeaderAndStationaryFrames() throws {
    let src = try sheet(360, 1100)
    let s = try Stitcher()
    for y in [150, 80, 0, 70, 150, 235, 235, 300] {
      let part = src.cropping(to: CGRect(x: 0, y: y, width: 360, height: 400))!
      let frame = try renderBitmap(part.dimensions) { c in
        drawImage(part, in: part.area, context: c)
        c.setFillColor(NSColor.white.cgColor)
        c.fill(CGRect(x: 0, y: 0, width: 360, height: 38))
      }
      _ = try s.append(frame)
    }
    #expect(s.height == 700)
    let lower = try s.finish().cropping(to: CGRect(x: 0, y: 38, width: 360, height: 662))!
    #expect(
      (try pixels(lower))
        == (try pixels(src.cropping(to: CGRect(x: 0, y: 38, width: 360, height: 662))!)))
  }
  @Test func testOCRRegionAndPrivacy() throws {
    let img = try renderBitmap(CGSize(width: 960, height: 360)) { c in
      c.setFillColor(NSColor.white.cgColor)
      c.fill(CGRect(x: 0, y: 0, width: 960, height: 360))
      for (i, t) in ["PUBLIC APPLE", "PRIVATE BANANA", "中文测试"].enumerated() {
        (t as NSString).draw(
          at: CGPoint(x: 20, y: 20 + i * 100),
          withAttributes: [.font: NSFont.systemFont(ofSize: 38), .foregroundColor: NSColor.black])
      }
    }
    let result = try LocalOCR.read(img, area: img.area, excluded: [])
    #expect(result.contains { $0.text.contains("APPLE") })
    #expect(result.contains { $0.text.contains("BANANA") })
    #expect(result.map(\.text).joined().replacingOccurrences(of: " ", with: "").contains("中文"))
    let privateBox = try #require(result.first { $0.text.contains("BANANA") }).rect
    let filtered = try LocalOCR.read(
      img, area: img.area, excluded: [CGPath(rect: privateBox, transform: nil)])
    #expect(!(filtered.contains { $0.text.contains("BANANA") }))
    let selected = try LocalOCR.read(
      img, area: CGRect(x: 0, y: 0, width: 580, height: 95), excluded: [])
    #expect(selected.map(\.text) == ["PUBLIC APPLE"])
  }
  @Test @MainActor func testNativeSessionAndOutputs() throws {
    _ = nativeTestApplication
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let app = Controller(clipboard: pb)
    let img = try sheet(420, 1200)
    let doc = Picture(img)
    app.openLongEditor(doc)
    #expect(app.scroller != nil)
    #expect(app.strip!.labels.contains("复制整图"))
    app.zoom(by: 1.25)
    app.fitWidth()
    let block = Block(text: "Hello", rect: CGRect(x: 12, y: 31, width: 105, height: 25))
    app.applyTranslations([block], ["向月球上的每一位朋友问好"])
    #expect(doc.marks.last?.kind == .translation)
    doc.marks[0].points[1].x += 70
    let expected = try doc.render()
    app.copyPicture()
    #expect(app.canvas == nil)
    let bytes = try #require(pb.data(forType: .png))
    let src = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
    let copy = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    #expect((try pixels(copy)) == (try pixels(expected)))
    let change = pb.changeCount
    app.openLongEditor(doc)
    app.pin()
    #expect(app.editor == nil)
    #expect(app.pins.count == 1)
    let pin = try #require(app.pins.first as? NSPanel)
    #expect(!(pin.hidesOnDeactivate))
    #expect(pin.level == .floating)
    let pinnedImage = try #require(pin.contentView as? DraggableImage)
    #expect(pinnedImage.image?.size == img.dimensions)
    pin.setFrameOrigin(CGPoint(x: 100, y: 100))
    let origin = pin.frame.origin
    func pinEvent(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
      try #require(
        NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: [], timestamp: 0,
          windowNumber: pin.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }
    pinnedImage.mouseDown(with: try pinEvent(.leftMouseDown, CGPoint(x: 30, y: 40)))
    pinnedImage.mouseDragged(with: try pinEvent(.leftMouseDragged, CGPoint(x: 90, y: 20)))
    #expect(pin.frame.origin == CGPoint(x: origin.x + 60, y: origin.y - 20))
    pinnedImage.mouseUp(with: try pinEvent(.leftMouseUp, CGPoint(x: 30, y: 40)))
    pinnedImage.mouseDragged(with: try pinEvent(.leftMouseDragged, CGPoint(x: 90, y: 20)))
    #expect(pin.frame.origin == CGPoint(x: origin.x + 60, y: origin.y - 20))
    pin.close()
    #expect(pb.changeCount == change)
    #expect(app.pins.isEmpty)
    app.copyColor("#F5EFDF")
    #expect(pb.string(forType: .string) == "#F5EFDF")
  }
  @Test @MainActor func testSelectionAndEditableMarks() throws {
    _ = nativeTestApplication
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let app = Controller(clipboard: pb)
    let img = try sheet(600, 400)
    let screenRect = CGRect(x: 35, y: 60, width: 300, height: 200)
    let win = KeyPanel(
      contentRect: screenRect, styleMask: .borderless, backing: .buffered, defer: false)
    win.isReleasedWhenClosed = false
    app.overlays = [win]
    defer { app.endSession(restore: false) }
    let picker = try SelectionView(
      frame: CGRect(origin: .zero, size: screenRect.size), image: img, app: app)
    win.contentView = picker
    func mouse(_ type: NSEvent.EventType, _ view: NSView, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
      NSEvent.mouseEvent(
        with: type, location: view.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [],
        timestamp: 0, windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
        pressure: 1)!
    }
    picker.mouseDown(with: mouse(.leftMouseDown, picker, 20, 15))
    picker.mouseDragged(with: mouse(.leftMouseDragged, picker, 220, 115))
    picker.mouseUp(with: mouse(.leftMouseUp, picker, 220, 115))
    let v = try #require(app.canvas)
    #expect(v.picture.base.width == 400)
    #expect(v.picture.base.height == 200)
    #expect(
      try pixels(v.picture.base)
        == pixels(img.cropping(to: CGRect(x: 40, y: 30, width: 400, height: 200))!))
    #expect(app.strip?.labels.contains("马赛克") == true)
    func drag(_ tool: EditTool, _ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat) {
      v.tool = tool
      v.mouseDown(with: mouse(.leftMouseDown, v, x, y))
      v.mouseDragged(with: mouse(.leftMouseDragged, v, endX, endY))
      v.mouseUp(with: mouse(.leftMouseUp, v, endX, endY))
    }
    drag(.box, 5, 5, 18, 18)
    drag(.arrow, 45, 20, 70, 24)
    drag(.pen, 10, 68, 28, 68)
    drag(.pen, 45, 69, 62, 69)
    let stable = v.picture.marks[3].points
    drag(.arrow, 65, 24, 65, 24)
    drag(.arrow, 70, 24, 83, 35)
    #expect(v.picture.marks[1].points.last == CGPoint(x: 166, y: 70))
    drag(.arrow, 14, 68, 19, 73)
    #expect(v.picture.marks[2].points.first == CGPoint(x: 30, y: 146))
    #expect(v.picture.marks[3].points == stable)
    #expect(app.strip?.labels.contains("选区") == false)
    // Each new capture starts with a fresh selection view.
    func freshPicker(_ mode: SelectMode) throws -> SelectionView {
      let next = try SelectionView(frame: picker.frame, image: img, app: app)
      next.mode = mode
      win.contentView = next
      return next
    }
    let lasso = try freshPicker(.free)
    lasso.mouseDown(with: mouse(.leftMouseDown, lasso, 10, 10))
    lasso.mouseDragged(with: mouse(.leftMouseDragged, lasso, 80, 10))
    lasso.mouseDragged(with: mouse(.leftMouseDragged, lasso, 10, 70))
    lasso.mouseUp(with: mouse(.leftMouseUp, lasso, 10, 10))
    let free = try #require(app.canvas?.picture)
    #expect(free.marks.isEmpty)
    #expect(try alpha(free.render(), 120, 100) == 0)
    let round = try freshPicker(.round)
    round.mouseDown(with: mouse(.leftMouseDown, round, 10, 10))
    round.mouseUp(with: mouse(.leftMouseUp, round, 80, 70))
    #expect(try alpha(app.canvas!.picture.render(), 0, 0) == 0)
  }
  @Test @MainActor func testResizeSelectionAtRetinaScale() throws {
    _ = nativeTestApplication
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let app = Controller(clipboard: pb)
    let source = try sheet(720, 480)
    let frame = CGRect(x: 0, y: 0, width: 360, height: 240)
    let window = KeyPanel(
      contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    app.overlays = [window]
    defer { app.endSession(restore: false) }
    let view = try SelectionView(frame: frame, image: source, app: app)
    window.contentView = view
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
      try #require(
        NSEvent.mouseEvent(
          with: type, location: view.convert(CGPoint(x: x, y: y), to: nil),
          modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    view.mouseDown(with: try mouse(.leftMouseDown, 35, 45))
    view.mouseUp(with: try mouse(.leftMouseUp, 235, 145))
    let border = try #require(view.subviews.compactMap { $0 as? SelectionBorder }.first)
    let canvas = try #require(app.canvas)
    let mark = Mark(kind: .mosaic, points: [CGPoint(x: 85, y: 45)], weight: 24)
    canvas.picture.marks = [mark]
    _ = try canvas.picture.render()
    func dragBorder(_ x: CGFloat, _ y: CGFloat, _ xx: CGFloat, _ yy: CGFloat) throws {
      let point = view.convert(CGPoint(x: x, y: y), to: view.superview)
      #expect(view.hitTest(point) === border)
      border.mouseDown(with: try mouse(.leftMouseDown, x, y))
      border.mouseDragged(with: try mouse(.leftMouseDragged, xx, yy))
      border.mouseUp(with: try mouse(.leftMouseUp, xx, yy))
    }
    try dragBorder(35, 45, 10, 20)
    try dragBorder(235, 82, 210, 82)
    let rect = CGRect(x: 10, y: 20, width: 200, height: 125)
    #expect(view.chosen == rect && app.sourceRect == rect && canvas.frame == rect)
    #expect(view.hitTest(view.convert(CGPoint(x: 100, y: 90), to: view.superview)) === canvas)
    let base = try #require(source.cropping(to: view.pixelRect(rect)))
    let expected = Picture(base)
    var shifted = mark
    shifted.points = [CGPoint(x: 135, y: 95)]
    expected.marks = [shifted]
    #expect(canvas.picture.marks.first?.points == shifted.points)
    app.copyPicture()
    let data = try #require(pb.data(forType: .png))
    let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let exported = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    #expect(try pixels(exported) == pixels(expected.render()))
  }

  @Test @MainActor func testAnnotationToolbarAndInlineTyping() throws {
    _ = nativeTestApplication
    let pb = NSPasteboard.withUniqueName()
    let app = Controller(clipboard: pb)
    defer {
      app.endSession(restore: false)
      pb.releaseGlobally()
    }
    let doc = Picture(try sheet(800, 650))
    app.openLongEditor(doc)
    let canvas = try #require(app.canvas)
    let bar = try #require(app.strip)
    let win = try #require(app.editor)
    func tool(_ name: String) throws {
      let button = try #require(
        bar.buttons.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.title == name })
      #expect(button.sendAction(button.action, to: button.target))
    }
    func choose(_ name: String, _ value: String) throws {
      let controls = try #require(
        app.annotationPopover?.contentViewController?.view.subviews.first as? NSStackView)
      let popup = try #require(
        controls.arrangedSubviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
          .compactMap { $0 as? NSPopUpButton }.first {
            $0.accessibilityLabel() == name
          })
      #expect(popup.itemTitles.contains(value))
      popup.selectItem(withTitle: value)
      #expect(popup.sendAction(popup.action, to: popup.target))
    }
    func mouse(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) throws -> NSEvent {
      try #require(
        NSEvent.mouseEvent(
          with: type, location: canvas.convert(p, to: nil), modifierFlags: [], timestamp: 0,
          windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: clicks,
          pressure: 1))
    }
    func drag(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat, clicks: Int = 1) throws {
      let a = CGPoint(x: x, y: y)
      let b = CGPoint(x: x2, y: y2)
      canvas.mouseDown(with: try mouse(.leftMouseDown, a, clicks: clicks))
      if a != b { canvas.mouseDragged(with: try mouse(.leftMouseDragged, b)) }
      canvas.mouseUp(with: try mouse(.leftMouseUp, b, clicks: clicks))
    }
    #expect(!bar.labels.contains("选区"))
    try tool("形状")
    try choose("类型", "五角星")
    try choose("线色", "蓝")
    try choose("粗细", "10 px")
    try choose("描边", "白")
    try drag(30, 30, 95, 105)
    try tool("形状")
    try choose("类型", "圆形")
    try drag(160, 25, 225, 125)
    #expect(doc.marks.map(\.shape) == [.star, .circle])
    #expect(doc.marks[0].weight == 10 && doc.marks[0].ink == .systemBlue)
    #expect(!bar.labels.contains("移动标注"))
    try drag(62, 30, 72, 36)
    #expect(doc.marks.count == 2 && abs(doc.marks[0].bounds.minX - 40) < 0.001)
    try drag(72, 36, 72, 36)
    try choose("类型", "三角形")
    #expect(doc.marks.map(\.shape) == [.triangle, .circle])
    #expect(doc.marks[0].outlineColor == .white)
    try tool("画笔")
    try choose("粗细", "16 px")
    try choose("颜色", "紫")
    try choose("边宽", "8 px")
    try choose("描边", "白")
    try drag(220, 530, 380, 530)
    try drag(300, 530, 300, 545)
    #expect(doc.marks.count == 3 && doc.marks[2].points.first?.y == 545)
    #expect(
      doc.marks[2].weight == 16 && doc.marks[2].ink == .systemPurple
        && doc.marks[2].outlineColor == .white && doc.marks[2].outlineWidth == 8)
    try tool("箭头")
    try choose("箭头样式", "双向")
    try choose("内部", "黄")
    try choose("描边", "黑")
    try choose("粗细", "16 px")
    try drag(55, 160, 360, 235)
    let arrow = try #require(doc.marks.last)
    #expect(
      arrow.doubleEnded && arrow.ink == .systemYellow && arrow.outlineColor == .black
        && arrow.weight == 16)
    func canvasPixels() throws -> Data {
      try pixels(renderBitmap(doc.size) { _ in canvas.draw(canvas.bounds) })
    }
    #expect(try canvasPixels() == pixels(doc.render()))
    try tool("马赛克")
    canvas.mouseMoved(with: try mouse(.mouseMoved, CGPoint(x: 130, y: 240)))
    try choose("笔刷大小", "48 px")
    #expect(canvas.brushPreview?.width == 48 * canvas.zoom)
    #expect(try canvasPixels() != pixels(doc.render()))
    try choose("色块大小", "24 px")
    try drag(130, 240, 195, 285)
    canvas.mouseExited(with: try mouse(.mouseMoved, CGPoint(x: 130, y: 240)))
    #expect(doc.marks.last?.weight == 48 && doc.marks.last?.mosaicBlockSize == 24)
    #expect(try canvasPixels() == pixels(doc.render()))

    try tool("文字")
    try choose("边宽", "5 px")
    try choose("字号", "36 px")
    try choose("字重", "粗体")
    try choose("不透明度", "50%")
    try choose("描边", "黑")
    try drag(48, 300, 48, 300)
    let inline = try #require(win.firstResponder as? NSTextView)
    inline.insertText("直接输入中文", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(doc.marks.last?.text == "直接输入中文")
    #expect(
      doc.marks.last?.fontWeight == .bold && doc.marks.last?.fontSize == 36
        && doc.marks.last?.opacity == 0.5 && doc.marks.last?.outlineWidth == 5
        && doc.marks.last?.outlineColor == .black)
    try tool("画笔")
    let textID = try #require(doc.marks.last?.id)
    try drag(75, 312, 110, 322)
    #expect(doc.marks.last?.id == textID && abs((doc.marks.last?.bounds.minX ?? 0) - 83) < 0.001)
    try drag(110, 322, 110, 322)
    try choose("不透明度", "75%")
    #expect(doc.marks.last?.opacity == 0.75 && canvas.defaultStyle(for: .text).opacity == 0.5)
    try drag(110, 322, 110, 322, clicks: 2)
    let editing = try #require(win.firstResponder as? NSTextView)
    editing.insertText(
      "改字", replacementRange: NSRange(location: 0, length: (editing.string as NSString).length))
    try tool("文字")
    try drag(280, 375, 425, 415)
    let frameEditor = try #require(win.firstResponder as? NSTextView)
    frameEditor.insertText("框内第一行\n第二行", replacementRange: NSRange(location: NSNotFound, length: 0))
    let textMark = try #require(doc.marks.last)
    #expect(abs(textMark.bounds.width - 145) < 0.001)
    #expect(doc.marks.filter { $0.kind == .text }.map(\.text) == ["改字", "框内第一行\n第二行"])
    try tool("复制整图")
    let data = try #require(pb.data(forType: .png))
    let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    #expect(try pixels(CGImageSourceCreateImageAtIndex(src, 0, nil)!) == pixels(doc.render()))
  }

  @Test @MainActor func testFloatingToolbarAndRetinaInlineText() throws {
    _ = nativeTestApplication
    let pb = NSPasteboard.withUniqueName()
    let app = Controller(clipboard: pb)
    defer {
      app.endSession(restore: false)
      pb.releaseGlobally()
    }
    let screen = CGRect(x: 40, y: 60, width: 640, height: 360)
    let w = KeyPanel(contentRect: screen, styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    app.overlays = [w]
    let picker = try SelectionView(
      frame: CGRect(origin: .zero, size: screen.size), image: sheet(1280, 720), app: app)
    w.contentView = picker
    let rect = CGRect(x: 24, y: 40, width: 500, height: 260)
    let base = try #require(
      picker.image.cropping(to: CGRect(x: 48, y: 80, width: 1000, height: 520)))
    picker.chosen = rect
    app.didSelect(picker, rect: rect, picture: Picture(base))
    let bar = try #require(app.strip)
    let v = try #require(app.canvas)
    func click(_ title: String) throws {
      let button = try #require(
        bar.button(named: title))
      #expect(button.sendAction(button.action, to: button.target))
    }
    try click("箭头")
    let controls = try #require(
      app.annotationPopover?.contentViewController?.view.subviews.first as? NSStackView)
    #expect(controls.arrangedSubviews.first is NSStackView)
    #expect(!controls.arrangedSubviews.contains { $0 is NSTextField })
    if let container = controls.superview {
      container.layoutSubtreeIfNeeded()
      #expect(controls.frame == container.bounds.insetBy(dx: 16, dy: 16))
    }
    bar.layoutSubtreeIfNeeded()
    #expect(
      controls.arrangedSubviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
        .compactMap { $0 as? NSPopUpButton }.count == 4)
    #expect(controls.window !== bar.window && app.annotationPopover?.isShown == true)
    #expect(
      bar.buttons.arrangedSubviews.compactMap { $0 as? NSButton }.allSatisfy {
        $0.imagePosition == .imageOnly && $0.image != nil && $0.toolTip != nil
          && $0.frame.width >= 34
      })
    let firstSheet = try #require(controls.superview?.layer?.backgroundColor)
    #expect(firstSheet.alpha == 1 && (firstSheet.components?.first ?? 1) < 0.18)
    let arrow = Mark(kind: .arrow, points: [CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 100)])
    v.picture.marks.append(arrow)
    app.showAnnotationPopover(for: .arrow, markID: arrow.id)
    #expect(app.annotationPopover?.contentViewController?.view.layer?.backgroundColor == firstSheet)
    try click("文字")
    let p = CGPoint(x: 80, y: 70)
    func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
      try #require(
        NSEvent.mouseEvent(
          with: type, location: v.convert(p, to: nil), modifierFlags: [], timestamp: 0,
          windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    v.mouseDown(with: try mouse(.leftMouseDown))
    v.mouseUp(with: try mouse(.leftMouseUp))
    let field = try #require(w.firstResponder as? NSTextView)
    #expect(field.frame.origin == p)
    field.insertText("截图上写字", replacementRange: NSRange(location: NSNotFound, length: 0))
    let m = try #require(v.picture.marks.last)
    #expect(m.bounds.origin == CGPoint(x: 160, y: 140))
    try click("复制")
    let bytes = try #require(pb.data(forType: .png))
    let src = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
    let result = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    #expect(try pixels(result) == pixels(v.picture.render()))
    #expect(try pixels(result) != pixels(base))
  }

  @Test @MainActor func testSingleRowToolbarAndCardColorControls() throws {
    _ = nativeTestApplication
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let app = Controller(clipboard: pb)
    defer { app.endSession(restore: false) }
    let bar = app.buildStrip(long: false)
    let host = KeyPanel(
      contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    host.isReleasedWhenClosed = false
    host.contentView = bar
    defer { host.close() }
    for available: CGFloat in [870, 490, 330, 870] {
      let size = bar.selectionSize(available: available)
      host.setContentSize(size)
      bar.layoutSubtreeIfNeeded()
      #expect(bar.arrangedSubviews.count == 1 && size.width <= min(660, available))
      let buttons = bar.labels.compactMap { bar.button(named: $0) }
      #expect(buttons.count == 13)
      if available == 870 { #expect(size.width == 660 && bar.buttons.spacing == 10) }
      for b in buttons {
        let frame = b.convert(b.bounds, to: bar)
        let aligned = bar.convert(b.alignmentRect(forFrame: b.frame), from: b.superview)
        #expect(
          b.window === host && bar.bounds.insetBy(dx: -1, dy: -1).contains(frame)
            && frame.width >= 20 && abs(aligned.midY - size.height / 2) <= 1)
      }
    }
    let done = try #require(bar.button(named: "复制"))
    let cancel = try #require(bar.button(named: "取消"))
    bar.highlight("形状")
    #expect(done.contentTintColor == ToolStrip.confirmColor)
    #expect(cancel.contentTintColor == ToolStrip.cancelColor)
    #expect(done.layer?.backgroundColor == cancel.layer?.backgroundColor)
    let pic = Picture(try sheet(200, 130))
    app.openLongEditor(pic)
    app.stylePanel()
    let stack = try #require(app.inspector?.contentView as? NSStackView)
    let menu = try #require(
      stack.arrangedSubviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
        .compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == "卡片背景" })
    for gradient in CardGradient.allCases {
      menu.selectItem(withTitle: gradient.rawValue)
      #expect(menu.sendAction(menu.action, to: menu.target))
      #expect(pic.card.enabled && pic.card.gradient == gradient)
      let sample = try PixelSampler(pic.render())
      #expect(
        sample.hex(.zero) != sample.hex(CGPoint(x: pic.size.width - 2, y: pic.size.height - 2)))
    }
    menu.selectItem(at: 0)
    #expect(menu.sendAction(menu.action, to: menu.target))
    #expect(pic.card.gradient == nil)
    let original = try PixelSampler(pic.render()).hex(.zero)
    menu.selectItem(withTitle: "自选颜色…")
    #expect(menu.sendAction(menu.action, to: menu.target))
    let controls = stack.arrangedSubviews.compactMap { $0 as? NSStackView }
      .flatMap(\.arrangedSubviews).compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
      .compactMap { $0 as? NSSlider }
    let brightness = try #require(controls.first { $0.accessibilityLabel() == "亮度" })
    #expect(!brightness.isHiddenOrHasHiddenAncestor)
    #expect(try PixelSampler(pic.render()).hex(.zero) == original)
    brightness.doubleValue = 0.25
    #expect(brightness.sendAction(brightness.action, to: brightness.target))
    #expect(try PixelSampler(pic.render()).hex(.zero) != original)
    menu.selectItem(withTitle: CardGradient.prism.rawValue)
    #expect(menu.sendAction(menu.action, to: menu.target))
    let rendered = try pic.render()
    app.copyPicture()
    let data = try #require(pb.data(forType: .png))
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    #expect(try pixels(CGImageSourceCreateImageAtIndex(source, 0, nil)!) == pixels(rendered))
  }

  @Test @MainActor func testSaveRetryAndProtectedTranslation() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let doc = Picture(try sheet(300, 250))
    let app = Controller()
    let v = Canvas(frame: doc.base.area, picture: doc, app: app)
    app.canvas = v
    let block = Block(text: "test private", rect: CGRect(x: 15, y: 20, width: 120, height: 25))
    app.applyTranslations([block], ["测试译文"])
    doc.marks[0].points = doc.marks[0].points.map { $0.offset(40, 50) }
    doc.marks.append(
      Mark(kind: .mosaic, points: [CGPoint(x: 15, y: 28), CGPoint(x: 140, y: 28)], weight: 25))
    v.selected = 1
    app.changed()
    #expect(doc.marks.map(\.kind) == [.mosaic])
    #expect(v.selected == 0)
    do {
      try doc.savePNG(to: tmp.appendingPathComponent("missing/image.png"))
      Issue.record("写入不存在的目录应失败")
    } catch {}
    let url = tmp.appendingPathComponent("我的截图.png")
    try doc.savePNG(to: url)
    let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    #expect(try pixels(CGImageSourceCreateImageAtIndex(src, 0, nil)!) == pixels(doc.render()))
    #expect(app.canvas === v)
  }
  @Test func testScrollingOnNumberedArticle() throws {
    let article = try renderBitmap(CGSize(width: 620, height: 1450)) { c in
      c.setFillColor(NSColor.white.cgColor)
      c.fill(CGRect(x: 0, y: 0, width: 620, height: 1450))
      let paragraphs = [
        "当鼠标停下来，长截图仍然等待下一次滚动。", "这一段有更多细节，让阅读器正常响应触控板的惯性。", "保留选区中的内容。",
        "Picture notes from a quiet afternoon on the moon.",
      ]
      for i in 0..<44 {
        let mix: Int = i * i + 3 * i + i / 3
        let line = "\(i+1). " + paragraphs[mix % paragraphs.count]
        (line as NSString).draw(
          at: CGPoint(x: 16, y: 14 + i * 32),
          withAttributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.black])
      }
    }
    let stitcher = try Stitcher()
    for y in [299, 218, 157, 110, 34, 0, 110, 218, 339, 401, 503, 518, 648, 762] {
      _ = try stitcher.append(article.cropping(to: CGRect(x: 0, y: y, width: 620, height: 420))!)
    }
    #expect(stitcher.height == 1182)
    #expect(
      try pixels(stitcher.finish())
        == pixels(article.cropping(to: CGRect(x: 0, y: 0, width: 620, height: 1182))!))
  }
  @Test @MainActor func testLongCaptureBeyondFormerLimitsAndCleanup() throws {
    _ = nativeTestApplication
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let w = 700
    let h = 68_800
    let viewport = 800
    let source = try sheet(w, h)
    var builder: Stitcher? = try Stitcher(temporaryRoot: tmp)
    // Start in the middle, pass both old capture limits, then extend all the way up.
    let offsets =
      Array(stride(from: 34000, through: h - viewport, by: 400))
      + Array(stride(from: h - viewport, through: 0, by: -400))
    for y in offsets {
      try autoreleasepool {
        let crop = try #require(source.cropping(to: CGRect(x: 0, y: y, width: w, height: viewport)))
        _ = try builder!.append(crop)
        let preview = try #require(builder!.preview)
        #expect(preview.image.width == 448)
        #expect(preview.image.height <= 1537)
        #expect(preview.viewport.lowerBound >= 0 && preview.viewport.upperBound <= 1)
      }
    }
    #expect(builder?.height == h)
    #expect(builder?.initialFrameOffset == 34000)
    let result = try builder!.finish()
    builder = nil
    #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.path).isEmpty)
    #expect(result.dimensions == source.dimensions)
    // Compare the entire output without allocating another pair of full-size buffers.
    for y in stride(from: 0, to: h, by: 1024) {
      try autoreleasepool {
        let rect = CGRect(x: 0, y: y, width: w, height: min(1024, h - y))
        let actual = try pixels(result.cropping(to: rect)!)
        let expected = try pixels(source.cropping(to: rect)!)
        #expect(actual == expected)
      }
    }
    let doc = Picture(result)
    let pt = CGPoint(x: 40, y: h - 60)
    doc.marks = [Mark(kind: .pen, points: [pt], weight: 18, ink: .red)]
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let app = Controller(clipboard: pb)
    app.openLongEditor(doc)
    defer { app.endSession(restore: false) }
    let file = tmp.appendingPathComponent("long.png")
    try doc.savePNG(to: file)
    app.copyPicture()
    let data = try #require(pb.data(forType: .png))
    for encoded in [data, try Data(contentsOf: file)] {
      let png = try #require(CGImageSourceCreateWithData(encoded as CFData, nil))
      let image = try #require(CGImageSourceCreateImageAtIndex(png, 0, nil))
      #expect(image.dimensions == source.dimensions)
      let sample = try #require(
        image.cropping(to: CGRect(origin: pt, size: CGSize(width: 1, height: 1))))
      #expect(try PixelSampler(sample).hex(.zero) == "#FF0000")
    }
  }
  @Test @MainActor func testRememberLogoAndLongOutputs() throws {
    let id = "test.monical." + UUID().uuidString
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(id)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false)
    let defaults = try #require(UserDefaults(suiteName: id))
    defer {
      defaults.removePersistentDomain(forName: id)
      try? FileManager.default.removeItem(at: tmp)
    }
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let logo = try renderBitmap(CGSize(width: 70, height: 32)) { c in
      c.setFillColor(NSColor.red.cgColor)
      c.fill(CGRect(x: 0, y: 0, width: 70, height: 32))
    }
    try pngData(logo).write(to: tmp.appendingPathComponent("logo.png"))
    let base = try sheet(360, 1350)
    let doc = Picture(base, outline: .rounded)
    doc.card.enabled = true
    doc.card.margin = 20
    doc.marks = [
      Mark(kind: .arrow, points: [CGPoint(x: 30, y: 500), CGPoint(x: 110, y: 575)]),
      Mark(kind: .mosaic, points: [CGPoint(x: 28, y: 630), CGPoint(x: 160, y: 630)], weight: 32),
    ]
    let first = Controller(clipboard: pb, preferences: defaults, supportDirectory: tmp)
    first.openLongEditor(doc)
    first.loadLogo()
    doc.logo?.move(by: CGPoint(x: -35, y: -200), in: doc.base.area)
    doc.logo?.widthFraction = 0.22
    doc.logo?.opacity = 0.65
    first.rememberLogo()
    first.zoom(by: 1.25)
    let expected = try doc.render()
    first.copyPicture()
    let data = try #require(pb.data(forType: .png))
    let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    #expect(try pixels(CGImageSourceCreateImageAtIndex(src, 0, nil)!) == pixels(expected))
    let url = tmp.appendingPathComponent("长图.png")
    try doc.savePNG(to: url)
    let saved = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    #expect(try pixels(CGImageSourceCreateImageAtIndex(saved, 0, nil)!) == pixels(expected))
    let change = pb.changeCount
    first.openLongEditor(doc)
    first.pin()
    let pin = try #require(first.pins.first)
    let iv = try #require(pin.contentView as? NSImageView)
    #expect(iv.image?.size == expected.dimensions)
    pin.close()
    #expect(change == pb.changeCount)
    let next = Controller(clipboard: pb, preferences: defaults, supportDirectory: tmp)
    let nextDoc = Picture(base)
    next.openLongEditor(nextDoc)
    #expect(nextDoc.logo == nil)
    next.loadLogo()
    defer { next.endSession(restore: false) }
    #expect(nextDoc.logo?.position == doc.logo?.position)
    #expect(nextDoc.logo?.widthFraction == 0.22)
    #expect(nextDoc.logo?.opacity == 0.65)
    #expect(next.inspector!.frame.height > 160)
  }
  @Test @MainActor func testPickerShortcutAndScope() throws {
    _ = nativeTestApplication
    let clipboard = NSPasteboard.withUniqueName()
    defer { clipboard.releaseGlobally() }
    let app = Controller(clipboard: clipboard)
    let base = try renderBitmap(CGSize(width: 200, height: 100)) { c in
      c.setFillColor(NSColor(srgbRed: 0.8, green: 0.4, blue: 0.2, alpha: 1).cgColor)
      c.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
    }
    let picker = try SelectionView(frame: base.area, image: base, app: app)
    let window = KeyPanel(
      contentRect: base.area, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = picker
    app.overlays = [window]
    picker.setBoundsSize(CGSize(width: 100, height: 50))
    let point = picker.pixel(CGPoint(x: 33.75, y: 49.5))
    let readout = picker.sampler.coordinates(at: point)
    #expect(readout.x == 67 && readout.y == 99)
    let edge = picker.sampler.coordinates(at: picker.pixel(CGPoint(x: 100, y: 50)))
    #expect(edge.x == 199 && edge.y == 99)
    picker.cursor = CGPoint(x: 33, y: 49)
    let cmdC = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "c",
        charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
    #expect(picker.performKeyEquivalent(with: cmdC))
    #expect(clipboard.string(forType: .string) == "#CC6633")
    #expect(app.overlays.isEmpty)
    let text = NSTextView()
    #expect(text.readSelection(from: clipboard, type: .string))
    #expect(text.string == "#CC6633")
  }

  @Test @MainActor func testOCRAcrossTileBoundary() async throws {
    let img = try renderBitmap(CGSize(width: 700, height: 2300)) { c in
      c.setFillColor(NSColor.white.cgColor)
      c.fill(CGRect(x: 0, y: 0, width: 700, height: 2300))
      for (y, line) in [
        (1696, "THE FIRST TILE"), (1769, "BOUNDARY ORANGE"), (1950, "THE LAST TILE"),
      ] {
        (line as NSString).draw(
          at: CGPoint(x: 22, y: y),
          withAttributes: [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black])
      }
    }
    let blocks = try LocalOCR.read(img, area: img.area, excluded: [])
    #expect(blocks.map(\.text) == ["THE FIRST TILE", "BOUNDARY ORANGE", "THE LAST TILE"])
    let clipboard = NSPasteboard.withUniqueName()
    defer { clipboard.releaseGlobally() }
    let app = Controller(clipboard: clipboard)
    app.openLongEditor(Picture(img))
    defer { app.endSession(restore: false) }
    app.zoom(by: 1.5)
    let v = try #require(app.canvas)
    v.scrollToVisible(CGRect(x: 0, y: 1720, width: 620, height: 180))
    v.tool = .region
    app.regionAction = { app.runLanguage(region: $0, target: "") }
    func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
      NSEvent.mouseEvent(
        with: type, location: v.convert(p, to: nil), modifierFlags: [], timestamp: 0,
        windowNumber: app.editor!.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
        pressure: 1)!
    }
    v.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 8, y: 1740)))
    v.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 530, y: 1845)))
    v.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 530, y: 1845)))
    await app.languageTask?.value
    #expect(app.languageResults?.0.map(\.text) == ["BOUNDARY ORANGE"])
    let stack = try #require(app.inspector?.contentView as? NSStackView)
    let copy = try #require(
      stack.arrangedSubviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
        .compactMap { $0 as? CopyTextButton }.first)
    #expect(copy.captionView.stringValue == "复制")
    #expect(copy.bounds.width < 103 && copy.bounds.height < 32)
    #expect(app.inspector?.appearance?.name == .aqua)
    #expect(
      !stack.arrangedSubviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "原文" })
    func checkInsets() {
      stack.layoutSubtreeIfNeeded()
      let icon = copy.symbolView.convert(copy.symbolView.bounds, to: copy)
      let label = copy.captionView.convert(copy.captionView.bounds, to: copy)
      #expect(icon.minX >= 12 && copy.bounds.maxX - label.maxX >= 12)
      #expect(label.minX - icon.maxX >= 7)
      #expect(abs(icon.midY - label.midY) <= 1)
    }
    let editor = try #require(stack.arrangedSubviews.compactMap { $0 as? NSScrollView }
      .compactMap { $0.documentView as? NSTextView }.first)
    #expect(editor.isEditable)
    editor.insertText("校正后的正文", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    checkInsets()
    copy.performClick(nil)
    checkInsets()
    #expect(clipboard.string(forType: .string) == "校正后的正文")
    #expect(copy.captionView.stringValue == "已复制")
    #expect(copy.layer?.backgroundColor == ToolStrip.accent.cgColor)
    func waitForFeedbackReset() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 2.15)) }
    waitForFeedbackReset()
    #expect(copy.captionView.stringValue == "复制")
    v.picture.marks.append(
      Mark(kind: .mosaic, points: [CGPoint(x: 10, y: 1782), CGPoint(x: 490, y: 1782)], weight: 30))
    app.changed()
    #expect(app.languageResults == nil)
    #expect(app.inspector == nil)

  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MONICAL_TEST_PANELS"] == "1"))
  @MainActor func testSystemSavePanelInTemporaryFolder() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let name = "截图验收-" + UUID().uuidString + ".png"
    let doc = Picture(try sheet(280, 160))
    let app = Controller()
    app.canvas = Canvas(frame: doc.base.area, picture: doc, app: app)
    // The system owns the confirmation button in an XPC service. Exercise its real cancel
    // action, then exercise the same accepted-URL path with a temporary destination.
    var cancelled = false
    let until = Date().addingTimeInterval(6)
    let timer = Timer(timeInterval: 0.15, repeats: true) { timer in
      MainActor.assumeIsolated {
        if let dialog = NSApp.modalWindow as? NSSavePanel {
          cancelled = true
          timer.invalidate()
          dialog.cancel(nil)
        } else if Date() > until {
          timer.invalidate()
          NSApp.abortModal()
        }
      }
    }
    RunLoop.main.add(timer, forMode: .modalPanel)
    defer { timer.invalidate() }
    app.save()
    #expect(cancelled)
    #expect(app.canvas?.picture === doc)
    app.save(doc, to: tmp.appendingPathComponent(name))
    #expect(app.canvas == nil)
    let source = try #require(
      CGImageSourceCreateWithURL(tmp.appendingPathComponent(name) as CFURL, nil))
    #expect(try pixels(CGImageSourceCreateImageAtIndex(source, 0, nil)!) == pixels(doc.render()))
  }

  @Test func testRequestAndBothTranslationDirections() async throws {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [FakeTranslation.self]
    let session = URLSession(configuration: cfg)
    defer { session.invalidateAndCancel() }
    let en = try await Translator.translate(
      ["你好"], target: "EN-US", key: "fixture:fx", session: session)
    let zh = try await Translator.translate(
      ["Hello"], target: "ZH-HANS", key: "fixture", session: session)
    #expect(en == ["Hello"])
    #expect(zh == ["你好"])
    let req = try Translator.request(
      texts: ["visible selection"], target: "EN-US", key: "fixture:fx")
    let obj = try #require(JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
    #expect(Set(obj.keys) == ["text", "target_lang"])
    #expect(obj["text"] as? [String] == ["visible selection"])
    do {
      _ = try await Translator.translate(["fail"], target: "EN-US", key: "bad", session: session)
      Issue.record("应报告错误")
    } catch { #expect(error.localizedDescription.contains("403")) }
  }
}
private final class FakeTranslation: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let invalid = request.value(forHTTPHeaderField: "Authorization") == "DeepL-Auth-Key bad"
    let response = HTTPURLResponse(
      url: request.url!, statusCode: invalid ? 403 : 200, httpVersion: nil, headerFields: nil)!
    let targetEnglish = request.url?.host == "api-free.deepl.com"
    let data = try! JSONSerialization.data(withJSONObject: [
      "translations": [["text": targetEnglish ? "Hello" : "你好"]]
    ])
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
