import AppKit

private final class AnnotationChoice: NSPopUpButton {
  var choose: ((Int) -> Void)?
  @objc func applyChoice() { choose?(indexOfSelectedItem) }
}

extension MarkKind {
  var toolTitle: String? {
    switch self {
    case .box: return "形状"
    case .arrow: return "箭头"
    case .pen: return "画笔"
    case .text: return "文字"
    case .mosaic: return "马赛克"
    case .translation: return nil
    }
  }
}

extension Controller {
  func closeAnnotationPopover() {
    annotationPopover?.close()
    annotationPopover = nil
  }

  func showAnnotationPopover(for kind: MarkKind, markID: UUID? = nil) {
    closeAnnotationPopover()
    guard let v = canvas, let name = kind.toolTitle,
      let button = strip?.button(named: name), button.window != nil
    else { return }
    let existing = v.picture.marks.first { $0.id == markID }
    var style = existing?.style ?? v.defaultStyle(for: kind)
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    weak var borderWidthControl: NSPopUpButton?
    weak var brushSample: NSImageView?
    func brushImage(_ width: CGFloat) -> NSImage {
      NSImage(size: CGSize(width: 100, height: 50), flipped: false) { r in
        let d = min(r.height - 2, width / 2)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: CGRect(x: r.midX - d/2, y: r.midY - d/2, width: d, height: d)).fill()
        return true
      }
    }
    let heading = NSTextField(labelWithString: markID == nil ? name : "修改" + name)
    heading.font = .systemFont(ofSize: 12, weight: .semibold)
    stack.addArrangedSubview(heading)

    func change(_ edit: (inout AnnotationStyle) -> Void) {
      edit(&style)
      borderWidthControl?.isEnabled = style.outline != nil
      if let markID {
        guard let i = v.picture.marks.firstIndex(where: { $0.id == markID }) else { return }
        v.picture.marks[i].style = style
        if kind == .text {
          let mark = v.picture.marks[i]
          let bounds = mark.bounds
          let bottom = max(
            bounds.maxY,
            min(v.picture.base.area.maxY, bounds.minY + mark.textHeight(width: bounds.width)))
          v.picture.marks[i].points = [bounds.origin, CGPoint(x: bounds.maxX, y: bottom)]
        }
        self.changed()
        self.refreshThumbnail()
        v.needsDisplay = true
      } else {
        v.styles[kind] = style
        if kind == .mosaic { brushSample?.image = brushImage(style.weight) }
        v.needsDisplay = true
      }
    }
    @discardableResult
    func choice(
      _ title: String, _ names: [String], selected: String,
      _ apply: @escaping (Int) -> Void
    ) -> AnnotationChoice {
      let label = NSTextField(labelWithString: title)
      label.widthAnchor.constraint(equalToConstant: 62).isActive = true
      let popup = AnnotationChoice()
      popup.widthAnchor.constraint(equalToConstant: 108).isActive = true
      popup.addItems(withTitles: names)
      popup.selectItem(withTitle: selected)
      popup.setAccessibilityLabel(title)
      popup.choose = apply
      popup.target = popup
      popup.action = #selector(AnnotationChoice.applyChoice)
      stack.addArrangedSubview(NSStackView(views: [label, popup]))
      return popup
    }
    @discardableResult
    func number(
      _ title: String, _ values: [CGFloat], _ key: WritableKeyPath<AnnotationStyle, CGFloat>,
      unit: String
    ) -> AnnotationChoice {
      let current = style[keyPath: key]
      let options = Array(Set(values + [current])).sorted()
      func label(_ value: CGFloat) -> String { "\(Int(value.rounded()))" + unit }
      return choice(title, options.map(label), selected: label(current)) { i in
        change { $0[keyPath: key] = options[i] }
      }
    }
    func color(_ title: String, outline: Bool = false) {
      let palette: [(String, NSColor?)] =
        (outline ? [("无", nil)] : []) + [
          ("橙", .systemOrange), ("红", .systemRed), ("黄", .systemYellow), ("绿", .systemGreen),
          ("蓝", .systemBlue), ("紫", .systemPurple), ("白", .white), ("黑", .black),
        ]
      let current = outline ? style.outline : style.color
      let selected = palette.first { $0.1 == current }?.0 ?? palette[0].0
      let popup = choice(title, palette.map(\.0), selected: selected) { i in
        change {
          if outline { $0.outline = palette[i].1 } else if let ink = palette[i].1 { $0.color = ink }
        }
      }
      for (item, entry) in zip(popup.itemArray, palette) {
        guard let ink = entry.1 else { continue }
        item.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { r in
          ink.setFill()
          NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2)).fill()
          return true
        }
      }
    }
    switch kind {
    case .box:
      let shapes = AnnotationShape.allCases
      choice("形状", shapes.map(\.rawValue), selected: style.shape.rawValue) { i in
        change { $0.shape = shapes[i] }
      }
    case .arrow:
      choice("箭头样式", ["单向", "双向"], selected: style.doubleEnded ? "双向" : "单向") { i in
        change { $0.doubleEnded = i == 1 }
      }
    case .text:
      number("字号", [12, 16, 22, 28, 36, 48, 64, 96], \.fontSize, unit: " px")
      let weights = AnnotationFontWeight.allCases
      choice("字重", weights.map(\.rawValue), selected: style.fontWeight.rawValue) { i in
        change { $0.fontWeight = weights[i] }
      }
    case .mosaic:
      let blocks = [6, 10, 14, 24, 40]
      choice("色块大小", blocks.map { "\($0) px" }, selected: "\(style.mosaicBlockSize) px") { i in
        change { $0.mosaicBlockSize = blocks[i] }
      }
      number("笔刷大小", [8, 16, 24, 32, 48, 64, 96], \.weight, unit: " px")
      let sample = NSImageView(image: brushImage(style.weight))
      sample.setAccessibilityLabel("笔刷大小预览")
      stack.addArrangedSubview(sample)
      brushSample = sample
    default: break
    }
    if kind == .box || kind == .arrow || kind == .pen {
      if kind == .pen { color("颜色") }
      number("粗细", [2, 4, 7, 10, 12, 16, 24], \.weight, unit: " px")
    }
    if kind != .mosaic {
      if kind != .pen { color(kind == .arrow ? "内部" : kind == .box ? "线色" : "颜色") }
      color("描边", outline: true)
    }
    if kind == .box || kind == .pen || kind == .text {
      borderWidthControl = number("边宽", [1, 2, 3, 4, 5, 6, 8, 12], \.outlineWidth, unit: " px")
      borderWidthControl?.isEnabled = style.outline != nil
    }
    if kind == .text {
      let values = [10, 25, 50, 75, 100]
      choice("不透明度", values.map { "\($0)%" }, selected: "\(Int((style.opacity * 100).rounded()))%")
      { i in
        change { $0.opacity = CGFloat(values[i]) / 100 }
      }
    }
    let padding: CGFloat = 16
    let size = stack.fittingSize
    let container = NSView(
      frame: CGRect(
        x: 0, y: 0, width: size.width + 2 * padding,
        height: size.height + 2 * padding))
    stack.translatesAutoresizingMaskIntoConstraints = false
    container.appearance = NSAppearance(named: .darkAqua)
    container.wantsLayer = true
    container.layer?.backgroundColor =
      NSColor(srgbRed: 0.135, green: 0.15, blue: 0.15, alpha: 1).cgColor
    container.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: padding),
      stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -padding),
      stack.topAnchor.constraint(equalTo: container.topAnchor, constant: padding),
      stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -padding),
    ])
    let vc = NSViewController()
    vc.view = container
    let popover = NSPopover()
    popover.animates = false
    popover.behavior = .semitransient
    popover.contentViewController = vc
    popover.appearance = NSAppearance(named: .darkAqua)
    popover.contentSize = container.frame.size
    annotationPopover = popover
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
    if let parent = button.window, let window = stack.window {
      window.level = max(parent.level, window.level)
    }
  }
}
