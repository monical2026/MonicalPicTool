import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import UniformTypeIdentifiers

@MainActor
final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let clipboard: NSPasteboard
  let preferences: UserDefaults
  let supportDirectory: URL
  init(
    clipboard: NSPasteboard = .general, preferences: UserDefaults = .standard,
    supportDirectory: URL = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
        "MonicalPicTool")
  ) {
    self.clipboard = clipboard
    self.preferences = preferences
    self.supportDirectory = supportDirectory
    super.init()
  }
  var status: NSStatusItem!
  var hotkey: EventHotKeyRef?
  var generation = 0, revision = 0
  var previousApp: NSRunningApplication?
  var overlays: [NSWindow] = []
  var filters: [ObjectIdentifier: SCContentFilter] = [:]
  weak var overlay: SelectionView?
  var sourceRect: CGRect?
  var filter: SCContentFilter?
  var canvas: Canvas?
  var toolbar: NSPanel?
  var strip: ToolStrip?
  var editor: NSWindow?
  var annotationPopover: NSPopover?
  var inspector: NSPanel?
  var inspectorActions: [ActionTarget] = []
  var scroller: NSScrollView?
  weak var zoomReadout: NSTextField?
  var minimap: MiniMap?
  var pins: [NSWindow] = []
  var recorder: ScrollRecorder?
  var recordingLabel: NSTextField?
  var recordingSize: NSTextField?
  var languageTask: Task<Void, Never>?
  var regionAction: ((CGRect?) -> Void)?
  var languageResults: ([Block], [String])?
  var requesting = false

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    let appMenu = NSMenu()
    let editItem = NSMenuItem()
    let edit = NSMenu(title: "编辑")
    for (name, key, action) in [
      ("剪切", "x", "cut:"), ("复制", "c", "copy:"), ("粘贴", "v", "paste:"), ("全选", "a", "selectAll:"),
    ] {
      edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
    }
    editItem.submenu = edit
    appMenu.addItem(editItem)
    NSApp.mainMenu = appMenu
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    status.button?.image = NSImage(
      systemSymbolName: "viewfinder", accessibilityDescription: "MonicalPicTool 截图")
    status.button?.toolTip = "MonicalPicTool · 截图"
    let menu = NSMenu()
    let start = menu.addItem(
      withTitle: "开始截图　⇧⌘2", action: #selector(startCapture), keyEquivalent: "")
    start.target = self
    let credential = menu.addItem(
      withTitle: "设置翻译密钥…", action: #selector(setKey), keyEquivalent: "")
    credential.target = self
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "退出 MonicalPicTool", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    status.menu = menu
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let handler = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        guard let event else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x4d50_5443,
          id.id == 1
        else { return OSStatus(eventNotHandledErr) }
        Task { @MainActor in (NSApp.delegate as? Controller)?.startCapture() }
        return noErr
      }, 1, &type, nil, nil)
    let registered = RegisterEventHotKey(
      UInt32(kVK_ANSI_2), UInt32(cmdKey | shiftKey), EventHotKeyID(signature: 0x4d50_5443, id: 1),
      GetApplicationEventTarget(), 0, &hotkey)
    if handler != noErr || registered != noErr { start.title = "开始截图（快捷键不可用）" }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if editor == nil && overlays.isEmpty { startCapture() }
    return true
  }
  func applicationWillTerminate(_ notification: Notification) {
    if let hotkey { UnregisterEventHotKey(hotkey) }
    endSession(restore: false)
  }
  func alert(_ message: String) {
    let a = NSAlert()
    a.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
    a.messageText = "MonicalPicTool"
    a.informativeText = message
    a.addButton(withTitle: "好")
    a.runModal()
  }
  func input(_ title: String, initial: String, secure: Bool = false) -> String? {
    let a = NSAlert()
    a.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
    a.messageText = title
    let f: NSTextField =
      secure
      ? NSSecureTextField(frame: CGRect(x: 0, y: 0, width: 300, height: 24))
      : NSTextField(frame: CGRect(x: 0, y: 0, width: 300, height: 24))
    f.stringValue = initial
    a.accessoryView = f
    a.addButton(withTitle: "确定")
    a.addButton(withTitle: "取消")
    a.window.initialFirstResponder = f
    return a.runModal() == .alertFirstButtonReturn ? f.stringValue : nil
  }
  @objc func setKey() {
    guard
      let key = input("输入个人 DeepL API 密钥", initial: "", secure: true)?.trimmingCharacters(
        in: .whitespacesAndNewlines), !key.isEmpty
    else { return }
    do { try Credential.save(key) } catch { alert(error.localizedDescription) }
  }
  func menu(_ options: [(String, () -> Void)]) {
    let m = NSMenu()
    let targets = options.map { ActionTarget($0.1) }
    for (i, option) in options.enumerated() {
      m.addItem(withTitle: option.0, action: #selector(ActionTarget.invoke(_:)), keyEquivalent: "")
        .target = targets[i]
    }
    _ = withExtendedLifetime(targets) {
      m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
  }
  @objc func startCapture() {
    guard !requesting else { return }
    endSession(restore: false)
    previousApp = NSWorkspace.shared.frontmostApplication
    let token = generation
    requesting = true
    Task {
      defer { requesting = false }
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(
          false, onScreenWindowsOnly: false)
        let excluded = content.applications.filter {
          $0.processID == ProcessInfo.processInfo.processIdentifier
        }
        var snapshots: [(NSScreen, SCContentFilter, CGImage)] = []
        for screen in NSScreen.screens {
          guard
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
              as? NSNumber,
            let d = content.displays.first(where: { $0.displayID == id.uint32Value })
          else { continue }
          let f = SCContentFilter(display: d, excludingApplications: excluded, exceptingWindows: [])
          let cfg = SCStreamConfiguration()
          cfg.width = Int(screen.frame.width * CGFloat(f.pointPixelScale))
          cfg.height = Int(screen.frame.height * CGFloat(f.pointPixelScale))
          cfg.showsCursor = false
          let img = try await SCScreenshotManager.captureImage(contentFilter: f, configuration: cfg)
          snapshots.append((screen, f, img))
        }
        guard generation == token else { return }
        guard !snapshots.isEmpty else { throw ToolError("未找到可捕获的显示器。") }
        NSApp.activate(ignoringOtherApps: true)
        for (screen, f, img) in snapshots {
          let view = try SelectionView(
            frame: CGRect(origin: .zero, size: screen.frame.size), image: img, app: self)
          let win = KeyPanel(
            contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
          win.isReleasedWhenClosed = false
          win.level = .statusBar
          win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
          win.contentView = view
          win.acceptsMouseMovedEvents = true
          win.orderFrontRegardless()
          overlays.append(win)
          filters[ObjectIdentifier(view)] = f
          if screen.frame.contains(NSEvent.mouseLocation) {
            win.makeKeyAndOrderFront(nil)
            win.makeFirstResponder(view)
            view.cursor = view.convert(win.mouseLocationOutsideOfEventStream, from: nil)
          }
        }
      } catch {
        guard generation == token else { return }
        endSession(restore: false)
        if !CGPreflightScreenCaptureAccess() {
          let a = NSAlert()
          a.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
          a.messageText = "需要屏幕录制权限"
          a.informativeText = "请在系统设置中允许 MonicalPicTool 录制屏幕，按系统提示重新打开应用，再按 ⇧⌘2。"
          a.addButton(withTitle: "打开系统设置")
          a.addButton(withTitle: "稍后")
          if a.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(
              URL(
                string:
                  "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
          }
        } else {
          alert(error.localizedDescription)
        }
      }
    }
  }
  func endSession(restore: Bool = true) {
    closeAnnotationPopover()
    generation += 1
    changed()
    regionAction = nil
    if let rec = recorder { Task { _ = try? await rec.stop(keep: false) } }
    recorder = nil
    recordingLabel = nil
    recordingSize = nil
    toolbar?.orderOut(nil)
    toolbar = nil
    strip = nil
    inspector?.orderOut(nil)
    inspector = nil
    inspectorActions = []
    editor?.delegate = nil
    editor?.close()
    editor = nil
    scroller = nil
    minimap = nil
    for win in overlays { win.close() }
    overlays = []
    filters = [:]
    overlay = nil
    canvas = nil
    filter = nil
    sourceRect = nil
    if restore, previousApp?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
      previousApp?.activate(options: [])
    }
    previousApp = nil
  }
  func changed() {
    if let v = canvas, v.picture.marks.contains(where: { $0.kind == .translation }) {
      let covered = v.picture.marks.filter { $0.kind == .mosaic }.map {
        $0.strokePath.boundingBoxOfPath
      }
      let selectedID = v.selected.flatMap {
        v.picture.marks.indices.contains($0) ? v.picture.marks[$0].id : nil
      }
      v.picture.marks.removeAll { mark in
        guard mark.kind == .translation, let source = mark.replacedRect else { return false }
        return covered.contains { $0.intersects(source) }
      }
      v.selected = v.picture.marks.firstIndex { $0.id == selectedID }
    }
    revision += 1
    languageTask?.cancel()
    languageTask = nil
    if inspector?.identifier?.rawValue == "language" { closeInspector() }
  }
  func copyColor(_ value: String) {
    clipboard.clearContents()
    if clipboard.setString(value, forType: .string) { endSession() } else { alert("无法写入剪贴板。") }
  }
  func didSelect(_ view: SelectionView, rect: CGRect, picture: Picture) {
    guard let window = view.window else { return }
    for win in overlays where win !== window { win.orderOut(nil) }
    overlay = view
    filter = filters[ObjectIdentifier(view)]
    sourceRect = rect
    let v = Canvas(frame: rect, picture: picture, app: self)
    canvas = v
    view.addSubview(v)
    view.addSubview(SelectionBorder(selection: view))
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(v)
    setupFloatingTools()
  }
  func buildStrip(long: Bool) -> ToolStrip {
    let bar = ToolStrip(editing: true, floatingSelection: !long)
    bar.beforeAction = { [weak self] in
      self?.closeAnnotationPopover()
      self?.canvas?.finishTyping()
    }
    func tool(_ name: String, _ icon: String, _ t: EditTool, tip: String? = nil) {
      bar.add(name, icon, tip: tip) { [weak self, weak bar] in
        guard let self, let v = self.canvas else { return }
        v.tool = t
        v.selected = nil
        v.region = nil
        v.draftTextBounds = nil
        self.regionAction = nil
        bar?.highlight(name)
        v.window?.makeKeyAndOrderFront(nil)
        v.window?.makeFirstResponder(v)
        v.needsDisplay = true
        if let kind = t.markKind { self.showAnnotationPopover(for: kind) }
      }
    }
    if long {
      bar.add("缩小", "minus") { [weak self] in self?.zoom(by: 0.8) }
      let percent = NSTextField(labelWithString: "100%")
      percent.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
      percent.alignment = .center
      percent.textColor = .white
      percent.widthAnchor.constraint(equalToConstant: 41).isActive = true
      bar.buttons.addArrangedSubview(percent)
      zoomReadout = percent
      bar.add("放大", "plus") { [weak self] in self?.zoom(by: 1.25) }
      bar.add("适合宽度", "arrow.left.and.right") { [weak self] in self?.fitWidth() }
      bar.separator()
    }
    tool("形状", "square.on.circle", .box)
    tool("箭头", "arrow.up.right", .arrow)
    tool("文字", ToolbarGlyph.insertText.rawValue, .text)
    tool("画笔", "pencil.and.scribble", .pen)
    tool("马赛克", ToolbarGlyph.mosaicTiles.rawValue, .mosaic)
    if !long { bar.separator() }
    bar.add("提字", "text.viewfinder") { [weak self] in self?.languageMenu(translate: false) }
    bar.add("翻译", ToolbarGlyph.translateText.rawValue) { [weak self] in
      self?.languageMenu(translate: true)
    }
    bar.add("外观", ToolbarGlyph.cardLayers.rawValue) { [weak self] in self?.stylePanel() }
    if !long {
      bar.add("滚动", ToolbarGlyph.scrollSelection.rawValue, tip: "上下滚动截图") { [weak self] in
        self?.startScrolling()
      }
    }
    bar.separator()
    bar.add("钉图", ToolbarGlyph.diagonalPin.rawValue) { [weak self] in self?.pin() }
    bar.add("保存", "square.and.arrow.down") { [weak self] in self?.save() }
    bar.add("取消", "xmark", tint: ToolStrip.cancelColor) { [weak self] in self?.endSession() }
    bar.add(long ? "复制整图" : "复制", "checkmark", tint: ToolStrip.confirmColor) { [weak self] in self?.copyPicture() }
    return bar
  }
  func anchor() -> CGRect {
    guard let v = canvas, let w = v.window else { return editor?.frame ?? .zero }
    return w.convertToScreen(v.convert(v.bounds, to: nil))
  }
  func place(_ panel: NSPanel, near rect: CGRect) {
    let s =
      overlay?.window?.screen?.visibleFrame ?? editor?.screen?.visibleFrame ?? NSScreen.main?
      .visibleFrame ?? rect
    if let bar = panel.contentView as? ToolStrip, bar.floatingSelection {
      panel.setContentSize(bar.selectionSize(available: s.width - 16))
    }
    let size = panel.frame.size
    let x = min(max(s.minX, rect.midX - size.width / 2), max(s.minX, s.maxX - size.width))
    let below = rect.minY - size.height - 7
    let above = rect.maxY + 7
    let y = below >= s.minY ? below : min(above, s.maxY - size.height)
    panel.setFrameOrigin(CGPoint(x: x, y: max(s.minY, y)))
  }
  func setupFloatingTools() {
    toolbar?.orderOut(nil)
    let bar = buildStrip(long: false)
    strip = bar
    let w = KeyPanel(
      contentRect: CGRect(origin: .zero, size: bar.fittingSize),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.contentView = bar
    w.isOpaque = false
    w.backgroundColor = .clear
    w.hasShadow = true
    w.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    toolbar = w
    place(w, near: anchor())
    w.orderFrontRegardless()
  }
  func copyPicture() {
    guard let pic = canvas?.picture else { return }
    do {
      let bytes = try pngData(pic.render())
      let item = NSPasteboardItem()
      guard item.setData(bytes, forType: .png) else { throw ToolError("PNG 数据不可用。") }
      let p = clipboard
      p.clearContents()
      guard p.writeObjects([item]) else { throw ToolError("剪贴板写入失败，可以重试。") }
      endSession()
    } catch { alert(error.localizedDescription) }
  }
  func save() {
    guard let pic = canvas?.picture else { return }
    let dlg = NSSavePanel()
    dlg.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
    dlg.allowedContentTypes = [.png]
    dlg.canCreateDirectories = true
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd-HHmmss"
    dlg.nameFieldStringValue = "截图-" + formatter.string(from: Date()) + ".png"
    guard dlg.runModal() == .OK, let url = dlg.url else { return }
    save(pic, to: url)
  }
  func save(_ pic: Picture, to url: URL) {
    do {
      try pic.savePNG(to: url)
      endSession()
    } catch { alert("保存失败，可以重新选择位置。" + error.localizedDescription) }
  }
  func pin() {
    guard let pic = canvas?.picture else { return }
    do {
      let image = try pic.render()
      let maxSize = canvas?.window?.screen?.visibleFrame.size ?? CGSize(width: 800, height: 600)
      let factor = min(
        1,
        min(
          maxSize.width * 0.55 / CGFloat(image.width), maxSize.height * 0.65 / CGFloat(image.height)
        ))
      let size = CGSize(
        width: max(40, CGFloat(image.width) * factor),
        height: max(28, CGFloat(image.height) * factor))
      let w = NSPanel(
        contentRect: CGRect(origin: anchor().origin, size: size),
        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow],
        backing: .buffered, defer: false)
      w.title = "桌面钉图"
      w.level = .floating
      w.hidesOnDeactivate = false
      w.isMovableByWindowBackground = true
      w.isReleasedWhenClosed = false
      w.delegate = self
      let iv = DraggableImage(frame: CGRect(origin: .zero, size: size))
      iv.image = NSImage(cgImage: image, size: image.dimensions)
      iv.imageScaling = .scaleProportionallyUpOrDown
      w.contentView = iv
      w.setFrame(w.constrainFrameRect(w.frame, to: canvas?.window?.screen), display: false)
      pins.append(w)
      endSession()
      w.orderFrontRegardless()
    } catch { alert(error.localizedDescription) }
  }
  func windowWillClose(_ notification: Notification) {
    guard let w = notification.object as? NSWindow else { return }
    pins.removeAll { $0 === w }
    if w === inspector {
      inspector = nil
      inspectorActions = []
      languageResults = nil
      revision += 1
      languageTask?.cancel()
      languageTask = nil
    }
    if w === editor {
      editor = nil
      endSession()
    }
  }
  func closeInspector() {
    inspector?.orderOut(nil)
    inspector = nil
    inspectorActions = []
    languageResults = nil
  }
  func refreshThumbnail() { minimap?.update() }
}
final class DraggableImage: NSImageView {
  private var grabPoint: NSPoint?

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    grabPoint = event.locationInWindow
  }

  override func mouseDragged(with event: NSEvent) {
    guard let window, let grabPoint else { return }
    let pointer = window.convertPoint(toScreen: event.locationInWindow)
    window.setFrameOrigin(NSPoint(x: pointer.x - grabPoint.x, y: pointer.y - grabPoint.y))
  }

  override func mouseUp(with event: NSEvent) {
    grabPoint = nil
  }
}
