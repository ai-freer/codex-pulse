import Foundation

/// Some desktop builds no longer serve the legacy IPC socket. The main process
/// logs its local route when its browser sidebar follows a navigation.
final class DesktopRoute {
  private let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Logs/com.openai.codex")
  private var file: URL?
  private var process: Int32 = 0
  private var inspected = Date.distantPast
  private var offset: UInt64 = 0
  private var partial = Data()
  private(set) var threadID: String?

  func update(pid: Int32) -> String? {
    if pid != process {
      process = pid
      file = nil
      threadID = nil
      inspected = .distantPast
      offset = 0
      partial.removeAll()
    }
    if Date().timeIntervalSince(inspected) > (file == nil ? 5 : 60) {
      inspected = Date()
      let needle = "-\(pid)-t0-"
      let urls = FileManager.default.enumerator(
        at: logs, includingPropertiesForKeys: [.contentModificationDateKey],
        options: [.skipsHiddenFiles])
      var newest: URL?
      var date = Date.distantPast
      while let url = urls?.nextObject() as? URL {
        guard url.pathExtension == "log", url.lastPathComponent.contains(needle) else { continue }
        if let m = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
          .contentModificationDate, m > date
        {
          newest = url
          date = m
        }
      }
      if newest != file {
        file = newest
        offset = 0
        partial.removeAll()
      }
    }
    guard let file, let h = try? FileHandle(forReadingFrom: file) else { return nil }
    defer { try? h.close() }
    guard let end = try? h.seekToEnd() else { return nil }
    if end < offset {
      offset = 0
      partial.removeAll()
      threadID = nil
    }
    guard end > offset else { return threadID }
    try? h.seek(toOffset: offset)
    while offset < end {
      guard let d = try? h.read(upToCount: Int(min(end - offset, 262144))), !d.isEmpty else {
        break
      }
      offset += UInt64(d.count)
      partial.append(d)
      while let newline = partial.firstIndex(of: 10) {
        let line = partial[..<newline]
        if line.range(of: Data("IAB_LIFECYCLE received browser sidebar owner sync ".utf8)) != nil {
          let route = String(decoding: line, as: UTF8.self).split(separator: " ").first {
            $0.hasPrefix("ownerRoutePath=")
          }
          threadID = route.flatMap { token in
            let raw = token.dropFirst("ownerRoutePath=".count)
            guard raw.hasPrefix("/local/"), let route = URLComponents(string: String(raw)),
              route.queryItems?.contains(where: { $0.name == "hostId" && $0.value != "local" }) != true
            else { return nil }
            return UUID(uuidString: String(route.path.dropFirst("/local/".count)))?.uuidString.lowercased()
          }
        }
        partial.removeSubrange(...newline)
      }
      if partial.count > 1_048_576 { partial.removeAll() }
    }
    return threadID
  }
}
