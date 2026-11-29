import AppKit
import CoreImage
import ImageIO
import ScreenCaptureKit

// Match actual overlapping pixels, independently of wheel speed or device.
private struct Signature {
  let width = 24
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
      for x in 2..<(width - 2) {
        total += abs(Int(pixels[a + x]) - Int(before.pixels[b + x]))
        samples += 1
      }
    }
    return Double(total) / Double(max(1, samples))
  }
}
final class Stitcher {
  private var coarse: Signature?, fine: Signature?
  private var chunks: [(URL, Int)] = []
  private let dir: URL
  private var position = 0
  private(set) var height = 0, width = 0
  init(temporaryRoot: URL = FileManager.default.temporaryDirectory) throws {
    dir = temporaryRoot.appendingPathComponent(
      "MonicalPicTool-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  }
  deinit { try? FileManager.default.removeItem(at: dir) }
  func append(_ image: CGImage) throws -> String {
    guard image.height >= 32, image.width >= 16 else { throw ToolError("滚动选区太小。") }
    let current = try Signature(image, height: min(320, image.height))
    let native = try Signature(image, height: image.height)
    guard let coarse, let fine else {
      width = image.width
      try appendStrip(image)
      self.coarse = current
      self.fine = native
      return "手动滚动"
    }
    guard image.width == width, native.height == fine.height else { throw ToolError("滚动区域尺寸已变化。") }
    if native.difference(from: fine, shift: 0) < 0.35 { return "等待滚动" }
    let limit = current.height * 2 / 3
    let candidates = (-limit...limit).map { ($0, current.difference(from: coarse, shift: $0)) }
    guard let best = candidates.min(by: { $0.1 < $1.1 }) else { return "请慢慢回滚衔接" }
    let runner = candidates.filter { abs($0.0 - best.0) > 3 }.map(\.1).min() ?? .infinity
    guard best.1 < 22, runner > best.1 * 1.22 + 0.45 else { return "位置不确定，请回滚到上一段再慢滚" }
    let ratio = Double(native.height) / Double(current.height)
    let guess = Int((Double(best.0) * ratio).rounded())
    let radius = Int(ceil(ratio)) * 2
    guard
      let exact = ((guess - radius)...(guess + radius)).map({
        ($0, native.difference(from: fine, shift: $0, dense: true))
      }).min(by: { $0.1 < $1.1 }), exact.1 < 12
    else { return "接缝不清，请回滚衔接" }
    let next = position + exact.0
    guard next >= 0 else { return "已到本次截图起点" }
    let extra = next + image.height - height
    if extra > 0 {
      guard extra <= image.height,
        let band = image.cropping(
          to: CGRect(x: 0, y: image.height - extra, width: width, height: extra))
      else { return "请回滚衔接" }
      try appendStrip(band)
    }
    position = next
    self.coarse = current
    self.fine = native
    return extra > 0 ? "已接续" : "已去除重复段"
  }
  private func appendStrip(_ image: CGImage) throws {
    guard height + image.height <= 32000, width * (height + image.height) <= 24_000_000 else {
      throw ToolError("已达本次长图尺寸上限，可保留现有内容。")
    }
    let url = dir.appendingPathComponent(String(chunks.count) + ".png")
    try pngData(image).write(to: url, options: .atomic)
    chunks.append((url, image.height))
    height += image.height
  }
  func finish() throws -> CGImage {
    guard height > 0, let c = bitmap(width, height) else { throw ToolError("尚未取得有效的滚动内容。") }
    var y = height
    for (url, h) in chunks {
      try autoreleasepool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let strip = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ToolError("无法读取临时条带。") }
        y -= h
        c.draw(strip, in: CGRect(x: 0, y: y, width: width, height: h))
      }
    }
    guard let image = c.makeImage() else { throw ToolError("无法合成长图。") }
    return image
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
  let report: @Sendable (String) -> Void
  init(first: CGImage, report: @escaping @Sendable (String) -> Void) throws {
    self.report = report
    stitcher = try Stitcher()
    super.init()
    _ = try stitcher.append(first)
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
        report("\(stitcher.width) × \(stitcher.height) · " + state)
      } catch {
        accepting = false
        report(error.localizedDescription)
      }
    }
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    worker.async {
      self.accepting = false
      self.report("采集中断，可以保留已截内容。")
    }
  }
  @MainActor func stop(keep: Bool) async throws -> CGImage? {
    guard !ended else { return nil }
    ended = true
    if let startup { _ = try? await startup.value }
    if let stream {
      try? await stream.stopCapture()
      try? stream.removeStreamOutput(self, type: .screen)
    }
    stream = nil
    startup = nil
    return try await withCheckedThrowingContinuation { continuation in
      worker.async {
        self.accepting = false
        do { continuation.resume(returning: try keep ? self.stitcher.finish() : nil) } catch {
          continuation.resume(throwing: error)
        }
      }
    }
  }
}
