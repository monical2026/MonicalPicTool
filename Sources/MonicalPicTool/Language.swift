import AppKit
import Security
import Vision

struct Block {
  let text: String
  let rect: CGRect
}
enum LocalOCR {
  static func read(_ image: CGImage, area: CGRect, excluded: [CGPath]) throws -> [Block] {
    let area = area.integral.intersection(image.area)
    guard !area.isNull, area.width >= 2, area.height >= 2 else { return [] }
    var results: [Block] = []
    var top = Int(area.minY)
    let overlap = 120
    while top < Int(area.maxY) {
      let h = min(1800, Int(area.maxY) - top)
      let tile = CGRect(x: area.minX, y: CGFloat(top), width: area.width, height: CGFloat(h))
      guard let crop = image.cropping(to: tile) else { throw ToolError("无法读取文字选区。") }
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      let langs = try request.supportedRecognitionLanguages()
      request.recognitionLanguages = ["zh-Hans", "en-US"].filter { langs.contains($0) }
      try VNImageRequestHandler(cgImage: crop).perform([request])
      for item in request.results ?? [] {
        guard let value = item.topCandidates(1).first?.string, !value.isEmpty else { continue }
        let b = item.boundingBox
        let rect = CGRect(
          x: tile.minX + b.minX * tile.width, y: tile.minY + (1 - b.maxY) * tile.height,
          width: b.width * tile.width, height: b.height * tile.height)
        // Assign the overlap by geometry: a clipped line can yield a different string.
        let halfOverlap = CGFloat(overlap) / 2
        if tile.minY > area.minY && rect.midY < tile.minY + halfOverlap { continue }
        if tile.maxY < area.maxY && rect.midY >= tile.maxY - halfOverlap { continue }
        // Conservatively suppress every block whose bounds meet a privacy stroke.
        guard !excluded.contains(where: { $0.boundingBoxOfPath.intersects(rect) }) else { continue }
        if !results.contains(where: { $0.text == value && $0.rect.intersects(rect) }) {
          results.append(Block(text: value, rect: rect))
        }
      }
      if top + h >= Int(area.maxY) { break }
      top += h - overlap
    }
    return results.sorted { a, b in
      a.rect.midY == b.rect.midY ? a.rect.minX < b.rect.minX : a.rect.midY < b.rect.midY
    }
  }
}
enum Credential {
  private static let item: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "app.monical.pictool.translation",
    kSecAttrAccount as String: "DeepL",
  ]
  static func read() -> String? {
    var query = item
    query[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    else { return nil }
    return String(data: data, encoding: .utf8)
  }
  static func save(_ key: String) throws {
    let data = Data(key.utf8)
    let update = SecItemUpdate(
      item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if update == errSecItemNotFound {
      var add = item
      add[kSecValueData as String] = data
      add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
      guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else {
        throw ToolError("钥匙串写入失败。")
      }
    } else if update != errSecSuccess {
      throw ToolError("钥匙串更新失败。")
    }
  }
}
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
enum Translator {
  static func request(texts: [String], target: String, key: String) throws -> URLRequest {
    let host = key.hasSuffix(":fx") ? "api-free.deepl.com" : "api.deepl.com"
    var req = URLRequest(url: URL(string: "https://" + host + "/v2/translate")!)
    req.httpMethod = "POST"
    req.timeoutInterval = 25
    req.setValue("DeepL-Auth-Key " + key, forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONSerialization.data(withJSONObject: [
      "text": texts, "target_lang": target,
    ])
    return req
  }
  static func translate(_ texts: [String], target: String, key: String, session: URLSession? = nil)
    async throws -> [String]
  {
    let client =
      session ?? URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    defer { if session == nil { client.finishTasksAndInvalidate() } }
    var output: [String] = []
    var batch: [String] = []
    var bytes = 0
    func send(_ group: [String]) async throws -> [String] {
      try Task.checkCancellation()
      let (data, response) = try await client.data(
        for: try request(texts: group, target: target, key: key))
      guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        throw ToolError("翻译未完成（HTTP \(code)），请检查网络、密钥或服务额度。")
      }
      struct Reply: Decodable {
        struct Entry: Decodable { let text: String }
        let translations: [Entry]
      }
      let values = try JSONDecoder().decode(Reply.self, from: data).translations.map(\.text)
      guard values.count == group.count else { throw ToolError("译文与文字块数量不一致。") }
      return values
    }
    for text in texts {
      let length = try JSONEncoder().encode(text).count
      guard length <= 100_000 else { throw ToolError("单个文字块较长，请缩小翻译选区。") }
      if !batch.isEmpty && (batch.count >= 50 || bytes + length > 100_000) {
        output += try await send(batch)
        batch = []
        bytes = 0
      }
      batch.append(text)
      bytes += length + 1
    }
    if !batch.isEmpty { output += try await send(batch) }
    return output
  }
}
