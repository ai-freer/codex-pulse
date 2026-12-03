import Foundation
import SQLite3

struct Usage: Equatable {
  var input: Int?
  var cached: Int?
  var output: Int?
  var window: Int?
  var totalIn: Int?
  var totalCached: Int?
  var totalOut: Int?
  var speed: Double?
  var ttft: Int?
  var limits = [String]()
  var context: Double? { percent(input, window) }
  var cache: Double? { percent(totalCached, totalIn) }
  var stepCache: Double? { percent(cached, input) }
}

func percent(_ n: Int?, _ d: Int?) -> Double? {
  guard let n, let d, d > 0 else { return nil }
  return Double(n) * 100 / Double(d)
}

final class LogReader {
  private var path = ""
  private var offset: UInt64 = 0
  private var inode: UInt64 = 0
  private var pending = Data()
  private var skipLine = false
  private(set) var usage = Usage()

  func read(_ url: URL) -> Usage {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
      let size = attributes[.size] as? NSNumber
    else { return Usage() }
    let number = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    if path != url.path || inode != number || size.uint64Value < offset {
      path = url.path
      inode = number
      offset = 0
      pending.removeAll()
      skipLine = false
      usage = Usage()
    }
    guard size.uint64Value != offset else { return usage }
    guard let file = try? FileHandle(forReadingFrom: url) else { return Usage() }
    defer { try? file.close() }
    do {
      try file.seek(toOffset: offset)
      while offset < size.uint64Value {
        guard let block = try file.read(upToCount: Int(min(524288, size.uint64Value - offset))),
          !block.isEmpty
        else { break }
        offset += UInt64(block.count)
        var start = block.startIndex
        while start < block.endIndex {
          let newline = block[start...].firstIndex(of: 10)
          let end = newline ?? block.endIndex
          if !skipLine {
            if pending.count + end - start > 16 * 1024 * 1024 {
              pending.removeAll()
              skipLine = true
            } else {
              pending.append(contentsOf: block[start..<end])
            }
          }
          guard let newline else { break }
          if !skipLine { consume(pending) }
          pending.removeAll(keepingCapacity: pending.count < 65536)
          skipLine = false
          start = newline + 1
        }
      }
    } catch { return Usage() }
    return usage
  }

  private func consume(_ line: Data) {
    // Skip large tool-result rows without deserializing their contents.
    let prefix = String(decoding: line.prefix(360), as: UTF8.self)
    guard
      ["token_count", "item_completed", "task_complete", "compacted"].contains(
        where: prefix.contains),
      let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
    else { return }
    if row["type"] as? String == "compacted" {
      usage.input = nil
      usage.cached = nil
      usage.output = nil
      return
    }
    guard row["type"] as? String == "event_msg", let p = row["payload"] as? [String: Any] else {
      return
    }
    switch p["type"] as? String {
    case "item_completed":
      guard (p["item"] as? [String: Any])?["type"] as? String == "AgentMessage" else { return }
      usage.speed = nil
      if let n = p["content_token_count"] as? Int, n > 0, let a = p["started_at_ms"] as? Int,
        let b = p["completed_at_ms"] as? Int, b - a >= 500
      {
        usage.speed = Double(n) * 1000 / Double(b - a)
      }
    case "task_complete":
      usage.ttft = p["time_to_first_token_ms"] as? Int
    case "token_count":
      if let info = p["info"] as? [String: Any],
        let last = info["last_token_usage"] as? [String: Int]
      {
        usage.input = last["input_tokens"]
        usage.cached = last["cached_input_tokens"]
        usage.output = last["output_tokens"]
        usage.window = info["model_context_window"] as? Int
        let total = info["total_token_usage"] as? [String: Int]
        usage.totalIn = total?["input_tokens"]
        usage.totalCached = total?["cached_input_tokens"]
        usage.totalOut = total?["output_tokens"]
      }
      if let limits = p["rate_limits"] as? [String: Any] {
        usage.limits = ["primary", "secondary"].compactMap { key in
          guard let item = limits[key] as? [String: Any], let m = item["window_minutes"] as? Int,
            let used = item["used_percent"] as? Double
          else { return nil }
          let name = m % 1440 == 0 ? "\(m/1440)d" : m % 60 == 0 ? "\(m/60)h" : "\(m)m"
          return "\(name) remaining " + String(format: "%.0f%%", max(0, 100 - used))
        }
      }
    default: break
    }
  }
}

struct Session {
  var id: String
  var path: URL
  var title: String
}

final class Catalog {
  private var db: OpaquePointer?
  init() {
    let dir =
      ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    let names = files.filter {
      $0.range(of: #"^state_[0-9]+\.sqlite$"#, options: .regularExpression) != nil
    }
    guard
      let name = names.sorted(by: { $0.localizedStandardCompare($1) == .orderedDescending }).first
    else { return }
    if sqlite3_open_v2(dir.appendingPathComponent(name).path, &db, SQLITE_OPEN_READONLY, nil)
      != SQLITE_OK
    {
      sqlite3_close(db)
      db = nil
    }
  }
  deinit { sqlite3_close(db) }
  func sideID(parent: String, title: String) -> String? {
    guard !title.isEmpty, let db else {return nil}
    var stmt: OpaquePointer?
    let query = "SELECT id FROM threads WHERE attached_thread_parent_id=? AND archived=0 AND (name=? OR title=?) LIMIT 2"
    guard sqlite3_prepare_v2(db,query,-1,&stmt,nil)==SQLITE_OK else {return nil}
    defer { sqlite3_finalize(stmt) }
    for (index,text) in [parent,title,title].enumerated() {
      sqlite3_bind_text(stmt,Int32(index+1),text,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))
    }
    guard sqlite3_step(stmt)==SQLITE_ROW, let ptr=sqlite3_column_text(stmt,0) else {return nil}
    let id=String(cString:ptr)
    return sqlite3_step(stmt)==SQLITE_DONE ? id : nil
  }
  func focusedSession(parent:String?, pane:PaneSelection) -> (Session?,String) {
    guard let parent else {return (nil,"Waiting")}
    switch pane {
    case .side(let title):
      return (sideID(parent:parent,title:title).flatMap { session(id:$0) },"Side")
    case .main,.unavailable: return (session(id:parent),"Main")
    case .single: return (session(id:parent),"Current chat")
    }
  }
  func session(id: String?) -> Session? {
    guard let db else { return nil }
    let filter =
      id == nil
      ? "source='vscode' AND originator='Codex Desktop' AND archived=0 ORDER BY updated_at DESC"
      : "id=?"
    var stmt: OpaquePointer?
    guard
      sqlite3_prepare_v2(
        db, "SELECT id, rollout_path, COALESCE(NULLIF(name,''),title) FROM threads WHERE \(filter) LIMIT 1", -1, &stmt, nil)
        == SQLITE_OK
    else { return nil }
    defer { sqlite3_finalize(stmt) }
    if let id {
      sqlite3_bind_text(stmt, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }
    guard sqlite3_step(stmt) == SQLITE_ROW, let idPtr = sqlite3_column_text(stmt, 0),
      let p = sqlite3_column_text(stmt, 1)
    else { return nil }
    return Session(
      id: String(cString: idPtr), path: URL(fileURLWithPath: String(cString: p)),
      title: sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? "")
  }
}
