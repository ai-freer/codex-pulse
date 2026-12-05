import Foundation

/// Some desktop builds no longer serve the legacy IPC socket. The main process
/// logs its local route when its browser sidebar follows a navigation.
final class DesktopRoute {
  enum State: Equatable {
    case waiting, missingLog, chat(String)

    var threadID: String? {
      if case .chat(let id) = self { return id }
      return nil
    }
  }

  private let logs: URL
  private var file: URL?
  private var logDisappeared = false
  private var process: Int32 = 0
  private var inspected = Date.distantPast
  private var offset: UInt64 = 0
  private var partial = Data()
  private var threadID: String?

  init(logs: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Logs/com.openai.codex")) {
    self.logs = logs
  }

  func update(pid: Int32) -> State {
    if pid != process {
      process = pid
      file = nil
      logDisappeared = false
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
      if let newest, newest != file {
        file = newest
        offset = 0
        partial.removeAll()
      }
    }
    guard let file else {
      if logDisappeared { return .missingLog }
      do {
        _ = try FileManager.default.attributesOfItem(atPath: logs.path)
        return .waiting
      } catch {
        return Self.isMissing(error) ? .missingLog : .waiting
      }
    }
    let h: FileHandle
    do {
      h = try FileHandle(forReadingFrom: file)
      logDisappeared = false
    } catch {
      guard Self.isMissing(error) else { return .waiting }
      self.file = nil
      threadID = nil
      offset = 0
      partial.removeAll()
      inspected = .distantPast
      logDisappeared = true
      return .missingLog
    }
    defer { try? h.close() }
    guard let end = try? h.seekToEnd() else { return .waiting }
    if end < offset {
      offset = 0
      partial.removeAll()
      threadID = nil
    }
    if end > offset, (try? h.seek(toOffset: offset)) != nil {
      read(h, end: end)
    }
    return threadID.map(State.chat) ?? .waiting
  }

  private static func isMissing(_ error: Error) -> Bool {
    let cocoa = error as NSError
    return cocoa.domain == NSCocoaErrorDomain &&
      (cocoa.code == NSFileNoSuchFileError || cocoa.code == NSFileReadNoSuchFileError)
  }

  private func read(_ h: FileHandle, end: UInt64) {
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
  }
}
