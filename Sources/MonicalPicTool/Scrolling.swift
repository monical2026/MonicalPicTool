import AppKit
import CoreImage
import ImageIO
import ScreenCaptureKit

// Match actual overlapping pixels, independently of wheel speed or device.
private struct Signature {
  let width = 48
  let height: Int
  let pixels: [UInt8]
  init(_ image: CGImage, height: Int) throws {
    self.height = height
    guard
      let c = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else { throw ToolError("无法分析滚动帧。") }
    c.interpolationQuality = .high
    c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    pixels = Array(
      UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: width * height)
    )
  }
  func difference(from before: Signature, shift: Int, dense: Bool = false) -> Double {
    let top = height / 8
    let bottom = height - height / 16
    let start = max(top, top - shift)
    let end = min(bottom, bottom - shift)
    guard end - start >= max(4, height / 7) else { return .infinity }
    var total = 0
    var samples = 0
    let strideY = dense ? 1 : max(1, (end - start) / 48)
    for y in stride(from: start, to: end, by: strideY) {
      let a = y * width
      let b = (y + shift) * width
      for x in 0..<width {
        total += abs(Int(pixels[a + x]) - Int(before.pixels[b + x]))
        samples += 1
      }
    }
    return Double(total) / Double(max(1, samples))
  }
}
struct ScrollPreview: Sendable {
  let image: CGImage
  let viewport: Range<Double>
}

final class Stitcher {
  private var coarse: Signature?, fine: Signature?
  // All row coordinates are relative to the top of the first viewport.
  private var chunks: [(file: URL, y: Int, height: Int)] = []
  private var topEdge: CGImage?, bottomEdge: CGImage?
  private var top = 0
  var initialFrameOffset: Int { -top }
  private let dir: URL
  private var position = 0
  private var thumbnail: CGImage?
  private var previewRows = 0..<0
  var preview: ScrollPreview? {
    guard let thumbnail, let fine, !previewRows.isEmpty else { return nil }
    let start = Double(position - previewRows.lowerBound) / Double(previewRows.count)
    let end = Double(position - previewRows.lowerBound + fine.height) / Double(previewRows.count)
    return ScrollPreview(image: thumbnail, viewport: start..<end)
  }

  // Cache a readable neighborhood, not a bitmap whose height grows with the whole capture.
  private func updateOverview(_ frame: CGImage, at row: Int, replacing fresh: Range<Int>? = nil) {
    let scale = min(1, 448 / CGFloat(width), 768 / CGFloat(frame.height))
    func px(_ y: Int) -> Int { Int((CGFloat(y) * scale).rounded()) }
    let span = min(height, Int(1536 / scale))
    let margin = (span - frame.height) / 4
    if fresh == nil, previewRows.lowerBound <= max(top, row - margin),
      previewRows.upperBound >= min(top + height, row + frame.height + margin)
    {
      return
    }
    let start = min(max(top, row - (span - frame.height) / 2), top + height - span)
    let window = start..<(start + span)
    let w = max(1, px(width))
    guard let context = bitmap(w, max(1, px(window.upperBound) - px(start))) else { return }
    func dest(_ rows: Range<Int>) -> CGRect {
      CGRect(
        x: 0, y: px(window.upperBound) - px(rows.upperBound), width: w,
        height: px(rows.upperBound) - px(rows.lowerBound))
    }
    let incoming = fresh ?? previewRows
    let canReuse =
      thumbnail != nil && incoming.lowerBound <= previewRows.upperBound
      && incoming.upperBound >= previewRows.lowerBound
      && min(previewRows.lowerBound, incoming.lowerBound) <= start
      && max(previewRows.upperBound, incoming.upperBound) >= window.upperBound
    if canReuse, let thumbnail {
      context.draw(thumbnail, in: dest(previewRows))
      if let fresh {
        context.clip(to: dest(fresh))
        context.interpolationQuality = .medium
        context.draw(frame, in: dest(row..<(row + frame.height)))
      }
    } else if let fresh, fresh.lowerBound <= start, fresh.upperBound >= window.upperBound {
      context.draw(frame, in: dest(row..<(row + frame.height)))
    } else {
      // Returning to an older passage: read just the strips that intersect this window.
      guard let topEdge, let bottomEdge else { return }
      context.interpolationQuality = .medium
      context.draw(topEdge, in: dest(top..<(top + topEdge.height)))
      context.draw(bottomEdge, in: dest((top + height - bottomEdge.height)..<(top + height)))
      for chunk in chunks where window.overlaps(chunk.y..<(chunk.y + chunk.height)) {
        autoreleasepool {
          if let image = try? readStrip(chunk.file) {
            context.draw(image, in: dest(chunk.y..<(chunk.y + chunk.height)))
          }
        }
      }
    }
    thumbnail = context.makeImage()
    previewRows = window
  }
  private(set) var height = 0, width = 0
  init(temporaryRoot: URL = FileManager.default.temporaryDirectory) throws {
    dir = temporaryRoot.appendingPathComponent(
      "MonicalPicTool-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  }
  deinit { try? FileManager.default.removeItem(at: dir) }
  func append(_ image: CGImage) throws -> ScrollStatus {
    guard image.height >= 32, image.width >= 16 else { throw ToolError("滚动选区太小。") }
    let current = try Signature(image, height: min(320, image.height))
    let native = try Signature(image, height: image.height)
    let head = image.height / 8
    let foot = image.height / 16
    func rows(_ y: Int, _ count: Int) throws -> CGImage {
      guard let band = image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: count))
      else {
        throw ToolError("无法读取滚动帧。")
      }
      return band
    }
    guard let coarse, let fine else {
      width = image.width
      let header = try rows(0, head)
      let footer = try rows(image.height - foot, foot)
      try store(rows(head, image.height - head - foot), at: head)
      topEdge = header
      bottomEdge = footer
      height = image.height
      updateOverview(image, at: 0, replacing: 0..<height)
      self.coarse = current
      self.fine = native
      return .capturing
    }
    guard image.width == width, native.height == fine.height else { throw ToolError("滚动区域尺寸已变化。") }
    if native.difference(from: fine, shift: 0) < 0.35 { return .capturing }
    let limit = current.height * 2 / 3
    // Repeated lines of text often rank ahead of the true match after downsampling.
    // Refine several distinct peaks at native row resolution before deciding uniqueness.
    let candidates = (-limit...limit).map { ($0, current.difference(from: coarse, shift: $0)) }
      .sorted { $0.1 < $1.1 }
    let ratio = Double(native.height) / Double(current.height)
    let radius = Int(ceil(ratio)) * 2
    var peaks: [Int] = []
    var matches: [(shift: Int, error: Double)] = []
    for (shift, score) in candidates where score < 22 {
      guard peaks.allSatisfy({ abs($0 - shift) > 3 }) else { continue }
      peaks.append(shift)
      let guess = Int((Double(shift) * ratio).rounded())
      if let best = ((guess - radius)...(guess + radius)).map({
        (shift: $0, error: native.difference(from: fine, shift: $0, dense: true))
      }).min(by: { $0.error < $1.error }) {
        matches.append(best)
      }
      if peaks.count == 10 { break }
    }
    guard let exact = matches.min(by: { $0.error < $1.error }), exact.error < 12 else {
      return .realign
    }
    let runner = matches.filter { abs($0.shift - exact.shift) > 3 }.map(\.error).min() ?? .infinity
    guard runner > exact.error * 1.22 + 0.08 else { return .realign }
    let next = position + exact.shift
    let previousTop = top
    let bottom = top + height
    let above = max(0, top - next)
    let below = max(0, next + image.height - bottom)
    // Keep viewport edges only at the two extremes, so fixed toolbars do not repeat at seams.
    if above > 0 {
      let header = try rows(0, head)
      try store(rows(head, above), at: next + head)
      topEdge = header
      top = next
      height += above
      updateOverview(
        image, at: next, replacing: next..<(previousTop + head))
    } else if below > 0 {
      let footer = try rows(image.height - foot, foot)
      try store(rows(image.height - foot - below, below), at: bottom - foot)
      bottomEdge = footer
      height += below
      updateOverview(
        image, at: next, replacing: (bottom - foot)..<(next + image.height))
    } else {
      updateOverview(image, at: next)
    }
    position = next
    self.coarse = current
    self.fine = native
    return .capturing
  }
  private func readStrip(_ url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw ToolError("无法读取临时条带。") }
    return image
  }
  private func store(_ image: CGImage, at y: Int) throws {
    let url = dir.appendingPathComponent(String(chunks.count) + ".png")
    try pngData(image).write(to: url, options: .atomic)
    chunks.append((url, y, image.height))
  }
  func finish() throws -> CGImage {
    guard let topEdge, let bottomEdge else {
      throw ToolError("尚未取得有效的滚动内容。")
    }
    guard let c = bitmap(width, height) else { throw ToolError("无法合成长图，请检查可用磁盘空间和内存。") }
    func draw(_ strip: CGImage, at row: Int) {
      c.draw(
        strip, in: CGRect(x: 0, y: height - row - strip.height, width: width, height: strip.height))
    }
    draw(topEdge, at: 0)
    draw(bottomEdge, at: height - bottomEdge.height)
    for chunk in chunks.sorted(by: { $0.y < $1.y }) {
      try autoreleasepool { draw(try readStrip(chunk.file), at: chunk.y - top) }
    }
    guard let image = c.makeImage() else { throw ToolError("无法合成长图。") }
    return image
  }
}
struct ScrolledImage {
  let image: CGImage
  let initialFrameOffset: Int

  func picture(from original: Picture) -> Picture {
    var outline = original.outline
    if case .free(let points) = outline {
      let extra = CGFloat(image.height - original.base.height)
      let mid = CGFloat(original.base.height) / 2
      outline = .free(points.map { $0.y >= mid ? $0.offset(0, extra) : $0 })
    }
    let result = Picture(image, outline: outline)
    let dy = CGFloat(initialFrameOffset)
    result.marks = original.marks.map { old in
      var mark = old
      mark.points = old.points.map { $0.offset(0, dy) }
      mark.replacedRect = old.replacedRect?.offsetBy(dx: 0, dy: dy)
      return mark
    }
    result.card = original.card
    result.logo = original.logo
    return result
  }
}

enum ScrollStatus {
  case capturing, realign, interrupted(String), finishing, retry

  var label: String {
    switch self {
    case .capturing: return "滚动中"
    case .realign: return "请回滚衔接"
    case .interrupted: return "采集中断"
    case .finishing: return "合成中"
    case .retry: return "点编辑重试"
    }
  }
  var hint: String {
    switch self {
    case .capturing: return "可向上或向下滚动"
    case .realign: return "请回滚到上一段，再慢慢滚动。"
    case .interrupted(let message): return message
    case .finishing: return "正在合成长图…"
    case .retry: return "已保留条带，点编辑重试"
    }
  }
  var needsAttention: Bool {
    switch self {
    case .realign, .interrupted, .retry: return true
    default: return false
    }
  }
}

final class ScrollRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  private let worker = DispatchQueue(label: "monical.scroll.frames")
  private let ci = CIContext(options: [.cacheIntermediates: false])
  private let stitcher: Stitcher
  // Session lifecycle is MainActor-isolated. Frame buffers and stitching belong to worker.
  @MainActor private var stream: SCStream?
  @MainActor private var startup: Task<Void, Error>?
  @MainActor private var ended = false
  private var accepting = true
  let report: @Sendable (ScrollStatus, Int, Int, ScrollPreview?) -> Void
  init(first: CGImage, report: @escaping @Sendable (ScrollStatus, Int, Int, ScrollPreview?) -> Void) throws {
    self.report = report
    stitcher = try Stitcher()
    super.init()
    _ = try stitcher.append(first)
    report(.capturing, first.width, first.height, stitcher.preview)
  }
  @MainActor func start(filter: SCContentFilter, rect: CGRect, width: Int, height: Int) async throws
  {
    guard !ended else { throw CancellationError() }
    let config = SCStreamConfiguration()
    config.sourceRect = rect
    config.width = width
    config.height = height
    config.showsCursor = false
    config.capturesAudio = false
    config.queueDepth = 3
    config.minimumFrameInterval = CMTime(value: 1, timescale: 12)
    config.pixelFormat = kCVPixelFormatType_32BGRA
    let s = SCStream(filter: filter, configuration: config, delegate: self)
    stream = s
    try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: worker)
    let job = Task { try await s.startCapture() }
    startup = job
    try await job.value
  }
  func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard accepting, type == .screen, sampleBuffer.isValid, let buffer = sampleBuffer.imageBuffer
    else { return }
    if let attachments = CMSampleBufferGetSampleAttachmentsArray(
      sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
      let status = attachments.first?[.status] as? Int, status != SCFrameStatus.complete.rawValue
    {
      return
    }
    autoreleasepool {
      let frame = CIImage(cvPixelBuffer: buffer)
      guard let image = ci.createCGImage(frame, from: frame.extent) else { return }
      do {
        let state = try stitcher.append(image)
        report(state, stitcher.width, stitcher.height, stitcher.preview)
      } catch {
        accepting = false
        report(.interrupted(error.localizedDescription), stitcher.width, stitcher.height, nil)
      }
    }
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    worker.async {
      self.accepting = false
      self.report(.interrupted("采集中断，可以保留已截内容。"), self.stitcher.width, self.stitcher.height, nil)
    }
  }
  @MainActor func stop(keep: Bool) async throws -> ScrolledImage? {
    if !ended {
      ended = true
      if let startup { _ = try? await startup.value }
      if let stream {
        try? await stream.stopCapture()
        try? stream.removeStreamOutput(self, type: .screen)
      }
      stream = nil
      startup = nil
    }
    return try await withCheckedThrowingContinuation { continuation in
      worker.async {
        self.accepting = false
        do {
          continuation.resume(
            returning: try keep
              ? ScrolledImage(
                image: self.stitcher.finish(), initialFrameOffset: self.stitcher.initialFrameOffset)
              : nil)
        } catch {
          continuation.resume(throwing: error)
        }
      }
    }
  }
}
