import AppKit

extension Controller {
  func panel(_ title: String, width: CGFloat = 285) -> (NSPanel, NSStackView) {
    closeInspector()
    let p = NSPanel(
      contentRect: CGRect(x: 0, y: 0, width: width, height: 220),
      styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
    p.title = title
    p.delegate = self
    p.isReleasedWhenClosed = false
    p.hidesOnDeactivate = false
    p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 9
    stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 12, right: 12)
    stack.widthAnchor.constraint(equalToConstant: width).isActive = true
    p.contentView = stack
    inspector = p
    return (p, stack)
  }
  func showPanel(_ p: NSPanel, _ stack: NSStackView) {
    p.setContentSize(stack.fittingSize)
    let r = anchor()
    let visible = canvas?.window?.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
    let x =
      r.maxX + p.frame.width + 8 <= visible.maxX
      ? r.maxX + 8 : max(visible.minX, r.minX - p.frame.width - 8)
    p.setFrameOrigin(
      CGPoint(
        x: x, y: min(visible.maxY - p.frame.height, max(visible.minY, r.midY - p.frame.height / 2)))
    )
    p.orderFrontRegardless()
  }
  func bind(_ control: NSControl, _ fn: @escaping () -> Void) {
    let t = ActionTarget(fn)
    inspectorActions.append(t)
    control.target = t
    control.action = #selector(ActionTarget.invoke(_:))
  }
  func addButton(_ s: NSStackView, _ name: String, _ fn: @escaping () -> Void) {
    let b = NSButton(title: name, target: nil, action: nil)
    bind(b, fn)
    s.addArrangedSubview(b)
  }
  func stylePanel() {
    guard let pic = canvas?.picture else { return }
    let (p, s) = panel("卡片外观与水印")
    func toggle(_ title: String, _ on: Bool, _ change: @escaping (Bool) -> Void) -> NSButton {
      let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
      b.state = on ? .on : .off
      bind(b) { [weak b] in
        change(b?.state == .on)
        self.appearanceChanged()
      }
      s.addArrangedSubview(b)
      return b
    }
    func slider(
      _ title: String, _ value: Double, _ range: ClosedRange<Double>,
      _ update: @escaping (Double) -> Void
    ) {
      s.addArrangedSubview(NSTextField(labelWithString: title))
      let b = NSSlider(
        value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: nil,
        action: nil)
      b.widthAnchor.constraint(equalToConstant: 240).isActive = true
      b.isContinuous = true
      bind(b) { [weak b] in
        if let b {
          update(b.doubleValue)
          self.appearanceChanged()
        }
      }
      s.addArrangedSubview(b)
    }
    let cardToggle = toggle("添加有色卡片背景", pic.card.enabled) { pic.card.enabled = $0 }
    let colors = NSPopUpButton()
    colors.setAccessibilityLabel("卡片背景")
    colors.addItems(withTitles: ["鼠尾草绿", "暖沙色", "雾蓝色", "丁香紫"])
    let palette: [NSColor] = [
      .init(srgbRed: 0.77, green: 0.83, blue: 0.68, alpha: 1),
      .init(srgbRed: 0.84, green: 0.75, blue: 0.65, alpha: 1),
      .init(srgbRed: 0.74, green: 0.81, blue: 0.87, alpha: 1),
      .init(srgbRed: 0.83, green: 0.75, blue: 0.84, alpha: 1),
    ]
    for gradient in CardGradient.allCases {
      colors.addItem(withTitle: gradient.rawValue)
      colors.lastItem?.image = NSImage(size: NSSize(width: 30, height: 14), flipped: true) { rect in
        if let c = NSGraphicsContext.current?.cgContext { gradient.draw(in: rect, context: c) }
        return true
      }
    }
    colors.addItem(withTitle: "自选颜色…")
    if let gradient = pic.card.gradient {
      colors.selectItem(withTitle: gradient.rawValue)
    } else {
      colors.selectItem(at: palette.firstIndex(of: pic.card.color) ?? colors.numberOfItems - 1)
    }
    let swatch = NSView()
    swatch.wantsLayer = true
    swatch.layer?.cornerRadius = 4
    swatch.widthAnchor.constraint(equalToConstant: 28).isActive = true
    swatch.heightAnchor.constraint(equalToConstant: 18).isActive = true
    s.addArrangedSubview(NSStackView(views: [colors, swatch]))
    let adjustments = NSStackView()
    adjustments.orientation = .vertical
    adjustments.alignment = .leading
    adjustments.spacing = 4
    s.addArrangedSubview(adjustments)
    func component(_ name: String) -> NSSlider {
      let label = NSTextField(labelWithString: name)
      label.widthAnchor.constraint(equalToConstant: 48).isActive = true
      let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
      slider.widthAnchor.constraint(equalToConstant: 166).isActive = true
      slider.isContinuous = true
      slider.setAccessibilityLabel(name)
      adjustments.addArrangedSubview(NSStackView(views: [label, slider]))
      return slider
    }
    let hue = component("色相")
    let saturation = component("饱和度")
    let brightness = component("亮度")
    func syncControls() {
      let color = pic.card.color.usingColorSpace(.sRGB) ?? palette[0]
      hue.doubleValue = color.hueComponent
      saturation.doubleValue = color.saturationComponent
      brightness.doubleValue = color.brightnessComponent
      swatch.layer?.backgroundColor = color.cgColor
      swatch.isHidden = pic.card.gradient != nil
      adjustments.isHidden = colors.indexOfSelectedItem != colors.numberOfItems - 1
    }
    syncControls()
    for slider in [hue, saturation, brightness] {
      bind(slider) {
        let adjusted = NSColor(colorSpace: .sRGB, hue: hue.doubleValue, saturation: saturation.doubleValue,
          brightness: brightness.doubleValue, alpha: 1)
        pic.card.color = adjusted
        swatch.layer?.backgroundColor = adjusted.cgColor
        pic.card.enabled = true
        cardToggle.state = .on
        self.appearanceChanged()
      }
    }
    bind(colors) {
      let i = colors.indexOfSelectedItem
      pic.card.gradient = colors.titleOfSelectedItem.flatMap(CardGradient.init(rawValue:))
      if palette.indices.contains(i) { pic.card.color = palette[i] }
      pic.card.enabled = true
      cardToggle.state = .on
      syncControls()
      self.appearanceChanged()
      self.showPanel(p, s)
    }
    slider("四周留白（像素）", pic.card.margin, 0...120) { pic.card.margin = $0.rounded() }
    _ = toggle("柔和阴影", pic.card.shadow) { pic.card.shadow = $0 }
    addButton(s, pic.logo == nil ? "添加 Logo…" : "更换 Logo…") { self.pickLogo() }
    if pic.logo == nil, FileManager.default.fileExists(atPath: logoURL.path) {
      addButton(s, "沿用上次的 Logo 和样式") { self.loadLogo() }
    }
    if let logo = pic.logo {
      let pos = NSPopUpButton()
      pos.addItems(withTitles: ["右下", "左下", "右上", "左上"])
      if logo.position != nil {
        pos.addItem(withTitle: "自由位置")
        pos.selectItem(at: 4)
      } else {
        pos.selectItem(at: logo.corner)
      }
      bind(pos) { [weak pos] in
        guard let i = pos?.indexOfSelectedItem, i < 4 else { return }
        pic.logo?.corner = i
        pic.logo?.position = nil
        self.rememberLogo()
        self.appearanceChanged()
      }
      s.addArrangedSubview(pos)
      slider("Logo 宽度（占图宽）", logo.widthFraction, 0.04...0.6) {
        pic.logo?.widthFraction = $0
        self.rememberLogo()
      }
      slider("Logo 不透明度", logo.opacity, 0.05...1) {
        pic.logo?.opacity = $0
        self.rememberLogo()
      }
      addButton(s, "移除此图水印") {
        pic.logo = nil
        self.appearanceChanged()
        self.stylePanel()
      }
    }
    showPanel(p, s)
  }
  var logoURL: URL { supportDirectory.appendingPathComponent("logo.png") }
  func pickLogo() {
    let dlg = NSOpenPanel()
    dlg.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
    dlg.allowedContentTypes = [.image]
    dlg.allowsMultipleSelection = false
    guard dlg.runModal() == .OK, let url = dlg.url else { return }
    do {
      guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
        let img = CGImageSourceCreateThumbnailAtIndex(
          src, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
          ] as CFDictionary)
      else { throw ToolError("无法读取这张 Logo 图片。") }
      try FileManager.default.createDirectory(
        at: logoURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try pngData(img).write(to: logoURL, options: .atomic)
      loadLogo()
    } catch { alert(error.localizedDescription) }
  }
  func rememberLogo() {
    guard let logo = canvas?.picture.logo else { return }
    let d = preferences
    d.set(logo.position.map { [$0.x, $0.y] }, forKey: "logo.position")
    d.set(logo.corner, forKey: "logo.corner")
    d.set(logo.opacity, forKey: "logo.opacity")
    d.set(logo.widthFraction, forKey: "logo.width")
  }
  func loadLogo() {
    guard let src = CGImageSourceCreateWithURL(logoURL as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
    else {
      alert("无法读取 Logo，请重新选择图片。")
      return
    }
    let d = preferences
    canvas?.picture.logo = Watermark(
      image: img, widthFraction: d.object(forKey: "logo.width") as? Double ?? 0.16,
      opacity: d.object(forKey: "logo.opacity") as? Double ?? 0.8,
      corner: d.integer(forKey: "logo.corner"))
    if let xy = d.array(forKey: "logo.position") as? [Double], xy.count == 2 {
      canvas?.picture.logo?.position = CGPoint(x: xy[0], y: xy[1])
    }
    appearanceChanged()
    stylePanel()
  }
  func appearanceChanged() {
    changed()
    if let v = canvas {
      if editor != nil {
        v.setFrameSize(v.picture.size)
        updateEditorDimensions(v.picture.size)
      } else if let r = sourceRect, let overlay {
        let pad = v.picture.pad / overlay.sx
        v.frame = r.insetBy(dx: -pad, dy: -pad)
        overlay.subviews.compactMap { $0 as? SelectionBorder }.first?.needsDisplay = true
        if let toolbar { place(toolbar, near: anchor()) }
      }
      v.needsDisplay = true
      refreshThumbnail()
    }
  }
  func languageMenu(translate: Bool) {
    var options: [(String, () -> Void)] = []
    for (label, target) in (translate ? [("译成中文", "ZH-HANS"), ("译成英文", "EN-US")] : [("提取文字", "")]) {
      options.append(("整图" + label, { self.runLanguage(region: nil, target: target) }))
      options.append(
        (
          "框选区域" + label,
          {
            self.changed()
            self.closeInspector()
            self.regionAction = { self.runLanguage(region: $0, target: target) }
            self.canvas?.tool = .region
            self.canvas?.selected = nil
            self.closeAnnotationPopover()
            self.canvas?.window?.makeFirstResponder(self.canvas)
            self.strip?.highlight(translate ? "翻译" : "提字")
          }
        ))
    }
    menu(options)
  }
  func regionReady(_ rect: CGRect) {
    let run = regionAction
    regionAction = nil
    run?(rect)
  }
  func runLanguage(region: CGRect?, target: String) {
    guard let v = canvas else { return }
    var apiKey = ""
    if !target.isEmpty {
      if let existing = Credential.read() {
        apiKey = existing
      } else {
        setKey()
        guard let existing = Credential.read() else { return }
        apiKey = existing
      }
    }
    changed()
    closeInspector()
    let job = revision
    let token = generation
    let pic = v.picture
    let source = Picture(pic.base, outline: pic.outline)
    source.marks = pic.marks.filter { $0.kind != .translation }
    let blocked = source.marks.filter { $0.kind == .mosaic }.map(\.strokePath)
    do {
      let image = try source.render()
      let area = region ?? pic.base.area
      let (p, s) = panel(target.isEmpty ? "本机提字" : "文字翻译")
      p.identifier = NSUserInterfaceItemIdentifier("language")
      s.addArrangedSubview(NSTextField(labelWithString: "正在本机识别文字…"))
      addButton(s, "取消") {
        self.changed()
        self.closeInspector()
      }
      showPanel(p, s)
      languageTask = Task {
        do {
          let blocks = try await Task.detached(priority: .userInitiated) {
            try LocalOCR.read(image, area: area, excluded: blocked)
          }.value
          guard !Task.isCancelled, job == revision, token == generation else { return }
          guard !blocks.isEmpty else { throw ToolError("此范围内没有可用文字。") }
          if target.isEmpty {
            showText(blocks, translations: [])
            return
          }
          let lines = try await Translator.translate(
            blocks.map(\.text), target: target, key: apiKey)
          guard !Task.isCancelled, job == revision, token == generation else { return }
          applyTranslations(blocks, lines)
          showText(blocks, translations: lines)
        } catch {
          if !Task.isCancelled, job == revision, token == generation {
            closeInspector()
            alert(error.localizedDescription)
          }
        }
      }
    } catch { alert(error.localizedDescription) }
  }
  func applyTranslations(_ blocks: [Block], _ values: [String]) {
    guard let v = canvas else { return }
    v.picture.marks.removeAll { $0.kind == .translation }
    v.picture.showTranslations = true
    v.selected = nil
    let sample = try? PixelSampler(v.picture.base)
    for (b, line) in zip(blocks, values) {
      let r = b.rect.insetBy(dx: -2, dy: -2).intersection(v.picture.base.area)
      let fill = sample?.color(CGPoint(x: r.minX, y: r.minY)) ?? .white
      let brightness =
        fill.redComponent * 0.299 + fill.greenComponent * 0.587 + fill.blueComponent * 0.114
      let m = Mark(
        kind: .translation, points: [r.origin, CGPoint(x: r.maxX, y: r.maxY)], text: line,
        fontSize: max(10, min(86, r.height * 0.77)), replacedRect: r, fill: fill,
        ink: brightness > 0.53 ? .black : .white)
      v.picture.marks.append(m)
    }
    v.tool = .select
    strip?.highlight("")
    if let last = v.picture.marks.indices.last { v.selected = last }
    v.needsDisplay = true
    refreshThumbnail()
  }
  func showText(_ blocks: [Block], translations: [String], comparison: Bool = false) {
    let (p, s) = panel(translations.isEmpty ? "提取文字" : "文字翻译", width: 360)
    let extracting = translations.isEmpty
    p.appearance = NSAppearance(named: extracting ? .aqua : .darkAqua)
    p.titlebarAppearsTransparent = true
    p.backgroundColor =
      extracting
      ? NSColor(srgbRed: 0.97, green: 0.97, blue: 0.94, alpha: 1)
      : NSColor(srgbRed: 0.14, green: 0.16, blue: 0.16, alpha: 1)
    s.wantsLayer = true
    s.layer?.backgroundColor = p.backgroundColor.cgColor
    s.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 14, right: 16)
    p.identifier = NSUserInterfaceItemIdentifier("language")
    languageResults = (blocks, translations)
    func textSection(_ title: String, _ value: String) {
      if !translations.isEmpty { s.addArrangedSubview(NSTextField(labelWithString: title)) }
      let sc = NSScrollView()
      sc.drawsBackground = false
      sc.autohidesScrollers = true
      sc.hasVerticalScroller = true
      let tv = NSTextView(frame: CGRect(x: 0, y: 0, width: 252, height: 85))
      tv.drawsBackground = false
      tv.textColor = extracting ? NSColor(white: 0.13, alpha: 1) : .white
      tv.isEditable = extracting
      tv.isRichText = false
      tv.allowsUndo = extracting
      tv.isSelectable = true
      tv.isVerticallyResizable = true
      tv.autoresizingMask = [.width]
      tv.textContainer?.widthTracksTextView = true
      tv.font = .systemFont(ofSize: 13)
      tv.string = value
      sc.documentView = tv
      sc.widthAnchor.constraint(equalToConstant: 328).isActive = true
      sc.heightAnchor.constraint(equalToConstant: 85).isActive = true
      s.addArrangedSubview(sc)
      let copy = CopyTextButton(
        label: translations.isEmpty ? "复制" : "复制" + title, textView: tv, clipboard: clipboard,
        light: extracting)
      let row = NSStackView(views: [NSView(), copy])
      s.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: sc.widthAnchor).isActive = true
    }
    if translations.isEmpty {
      textSection("原文", blocks.map(\.text).joined(separator: "\n"))
    } else {
      addButton(s, comparison ? "返回原位翻译" : "切换原译对照") {
        self.canvas?.picture.showTranslations = comparison
        self.canvas?.selected = nil
        self.canvas?.needsDisplay = true
        self.refreshThumbnail()
        self.showText(blocks, translations: translations, comparison: !comparison)
      }
      if comparison { textSection("原文", blocks.map(\.text).joined(separator: "\n")) }
      textSection("译文", translations.joined(separator: "\n"))
    }
    showPanel(p, s)
  }
}

@MainActor
final class CopyTextButton: NSButton {
  private let label: String
  private weak var textView: NSTextView?
  private let clipboard: NSPasteboard
  private let light: Bool
  private var reset: Timer?
  let symbolView = NSImageView()
  let captionView = NSTextField(labelWithString: "")

  override var intrinsicContentSize: NSSize {
    let font = captionView.font ?? .systemFont(ofSize: 13, weight: .semibold)
    let textWidth =
      [label, "已复制", "复制失败"].map {
        ceil(($0 as NSString).size(withAttributes: [.font: font]).width)
      }.max() ?? 0
    return NSSize(
      width: 12 + 14 + 9 + textWidth + 12, height: ceil(font.ascender - font.descender) + 11)
  }
  override func hitTest(_ point: NSPoint) -> NSView? {
    super.hitTest(point) == nil ? nil : self
  }

  init(label: String, textView: NSTextView, clipboard: NSPasteboard, light: Bool) {
    self.light = light
    self.label = label
    self.textView = textView
    self.clipboard = clipboard
    super.init(frame: .zero)
    target = self
    action = #selector(copyText)
    isBordered = false
    title = ""
    wantsLayer = true
    layer?.cornerRadius = 7
    captionView.font = .systemFont(ofSize: 12, weight: .semibold)
    symbolView.imageScaling = .scaleProportionallyUpOrDown
    let content = NSStackView(views: [symbolView, captionView])
    content.alignment = .centerY
    content.spacing = 9
    content.translatesAutoresizingMaskIntoConstraints = false
    addSubview(content)
    NSLayoutConstraint.activate([
      symbolView.widthAnchor.constraint(equalToConstant: 14),
      symbolView.heightAnchor.constraint(equalToConstant: 14),
      content.centerXAnchor.constraint(equalTo: centerXAnchor),
      content.centerYAnchor.constraint(equalTo: centerYAnchor),
      content.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
      content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
    ])
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
    update(label, symbol: "doc.on.doc", success: false)
  }

  required init?(coder: NSCoder) { nil }
  private func update(_ caption: String, symbol: String, success: Bool) {
    captionView.stringValue = caption
    let ink = success || light ? NSColor(white: 0.12, alpha: 1) : .white
    captionView.textColor = ink
    symbolView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    symbolView.contentTintColor = ink
    layer?.backgroundColor =
      (success ? ToolStrip.accent : NSColor(white: light ? 0.88 : 0.23, alpha: 1)).cgColor
    setAccessibilityLabel(caption)
  }
  @objc private func copyText() {
    guard let value = textView?.string else { return }
    reset?.invalidate()
    clipboard.clearContents()
    let ok = clipboard.setString(value, forType: .string)
    update(ok ? "已复制" : "复制失败", symbol: ok ? "checkmark" : "exclamationmark.circle", success: ok)
    let timer = Timer(timeInterval: 2, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.update(self.label, symbol: "doc.on.doc", success: false)
      }
    }
    reset = timer
    RunLoop.main.add(timer, forMode: .common)
  }
}
