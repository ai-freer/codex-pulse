import Foundation
import SQLite3

struct Usage: Equatable {
  var input: Int?
  var cached: Int?
  var cacheWrite: Int?
  var output: Int?
  var reasoning: Int?
  var includesReasoning = true
  var window: Int?
  var totalIn: Int?
  var totalCached: Int?
  var totalCacheWrite: Int?
  var totalOut: Int?
  var totalReasoning: Int?
  var speed: Double?
  var e2e: Double?
  var ttft: Int?
  var duration: Int?
  var turnOut = 0
  var turnThink = 0
  var turnCalls = 0
  var turns = 0
  var calls = 0
  var running = false
  var startedAt: Date?
  var plan: String?
  var compacted = false
  var limits = [Limit]()
  var context: Double? { percent(input, window) }
  var cache: Double? { percent(totalCached, totalIn) }
  var stepCache: Double? { percent(cached, input) }
  var stepText: Int? { output.map { includesReasoning ? max(0, $0 - (reasoning ?? 0)) : $0 } }
  var stepOut: Int? { output.map { includesReasoning ? $0 : $0 + (reasoning ?? 0) } }
  var totalText: Int? {
    totalOut.map { includesReasoning ? max(0, $0 - (totalReasoning ?? 0)) : $0 }
  }
  var totalOutput: Int? { totalOut.map { includesReasoning ? $0 : $0 + (totalReasoning ?? 0) } }
  var turnText: Int { includesReasoning ? max(0, turnOut - turnThink) : turnOut }
  var turnOutput: Int { includesReasoning ? turnOut : turnOut + turnThink }
}

struct Limit: Equatable {
  var name: String
  var left: Double
  var resetsAt: Date?
}

func percent(_ n: Int?, _ d: Int?) -> Double? {
  guard let n, let d, d > 0 else { return nil }
  return Double(n) * 100 / Double(d)
}

final class LogReader {
  private struct Stamp: Equatable {
    let inode: UInt64
    let size: UInt64
    let modified: Date?
  }

  private struct Entry {
    let path: String
    let stamp: Stamp
    let cursor: Cursor
  }

  // Keep incremental state for the active chat and three recently visited ones.
  // An inactive file that changed is replayed, including a truncate-and-regrow.
  private var recent: [Entry] = []

  func read(_ url: URL) -> Usage {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
      let size = attributes[.size] as? NSNumber
    else { return Usage() }
    let stamp = Stamp(
      inode: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0,
      size: size.uint64Value, modified: attributes[.modificationDate] as? Date)
    let path = url.path
    if let last = recent.last, last.path == path, last.stamp == stamp {
      return last.cursor.read(url, size: stamp.size)
    }
    let active = recent.last?.path == path
    if !active && recent.last?.cursor.hasLargePartialLine == true { recent.removeLast() }
    var cursor = Cursor()
    if let index = recent.firstIndex(where: { $0.path == path }) {
      let old = recent.remove(at: index)
      if old.stamp == stamp ||
        (active && old.stamp.inode == stamp.inode && stamp.size > old.stamp.size) {
        cursor = old.cursor
      }
    }
    recent.append(Entry(path: path, stamp: stamp, cursor: cursor))
    if recent.count > 4 { recent.removeFirst() }
    return cursor.read(url, size: stamp.size)
  }
}

private final class Cursor {
  private var offset: UInt64 = 0
  private var pending = Data()
  private var skipLine = false
  private var baseOut = 0, baseThink = 0, lastTotal = -1
  private var usage = Usage()
  var hasLargePartialLine: Bool { pending.count > 65536 }

  func read(_ url: URL, size: UInt64) -> Usage {
    guard size != offset else { return usage }
    guard let file = try? FileHandle(forReadingFrom: url) else { return Usage() }
    defer { try? file.close() }
    do {
      try file.seek(toOffset: offset)
      while offset < size {
        let count = Int(min(65536, size - offset))
        let bytesRead = try autoreleasepool {
          guard let block = try file.read(upToCount: count) else { return 0 }
          scan(block)
          return block.count
        }
        guard bytesRead > 0 else { break }
        offset += UInt64(bytesRead)
      }
    } catch { return Usage() }
    return usage
  }

  private func scan(_ block: Data) {
    var start = block.startIndex
    while start < block.endIndex {
      let newline = block[start...].firstIndex(of: 10)
      let end = newline ?? block.endIndex
      let fragment = block[start..<end]
      if !skipLine {
        if pending.isEmpty && newline != nil {
          if isRelevant(fragment) { consume(fragment) }
        } else {
          appendFragment(fragment)
          if newline != nil && !skipLine && isRelevant(pending) { consume(pending) }
        }
      }
      guard let newline else { return }
      pending.removeAll(keepingCapacity: pending.count < 65536)
      skipLine = false
      start = newline + 1
    }
  }

  private func appendFragment(_ fragment: Data) {
    // Decide from the same prefix used for complete records. Discard an unrelated
    // row as soon as its prefix is available, even across reads or file appends.
    let prefixLength = min(fragment.count, max(0, 360 - pending.count))
    if prefixLength > 0 {
      pending.append(fragment.prefix(prefixLength))
      if pending.count == 360 && !isRelevant(pending) {
        pending.removeAll()
        skipLine = true
        return
      }
    }
    let rest = fragment.dropFirst(prefixLength)
    guard pending.count + rest.count <= 16 * 1024 * 1024 else {
      pending.removeAll()
      skipLine = true
      return
    }
    pending.append(rest)
  }

  private func isRelevant(_ line: Data) -> Bool {
    let prefix = String(decoding: line.prefix(360), as: UTF8.self)
    return ["token_count", "item_completed", "task_started", "task_complete", "turn_aborted", "compacted"]
      .contains(where: prefix.contains)
  }

  private func markCompacted() {
    usage.input = nil
    usage.cached = nil
    usage.cacheWrite = nil
    usage.output = nil
    usage.reasoning = nil
    usage.compacted = true
  }

  private struct RecordHeader: Decodable {
    let type: String
  }

  private func consume(_ line: Data) {
    // Compaction records can embed a full replacement history. Read just the
    // top-level type instead of materializing every message in that history.
    if line.count > 65536,
      (try? JSONDecoder().decode(RecordHeader.self, from: line))?.type == "compacted" {
      markCompacted()
      return
    }
    guard let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
    if row["type"] as? String == "compacted" {
      markCompacted()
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
    case "task_started":
      usage.turns += 1
      usage.running = true
      usage.startedAt = (p["started_at"] as? Double).map { Date(timeIntervalSince1970: $0) }
      usage.turnCalls = 0
      baseOut = usage.totalOut ?? 0
      baseThink = usage.totalReasoning ?? 0
      usage.turnOut = 0
      usage.turnThink = 0
    case "task_complete":
      usage.running = false
      usage.ttft = p["time_to_first_token_ms"] as? Int
      usage.duration = p["duration_ms"] as? Int
      usage.e2e = usage.duration.flatMap { ms in
        ms > 0 && usage.turnOutput > 0 ? Double(usage.turnOutput) * 1000 / Double(ms) : nil
      }
    case "turn_aborted":
      usage.running = false
    case "token_count":
      if let info = p["info"] as? [String: Any],
        let last = info["last_token_usage"] as? [String: Int]
      {
        usage.input = last["input_tokens"]
        usage.cached = last["cached_input_tokens"]
        usage.cacheWrite = last["cache_write_input_tokens"]
        usage.output = last["output_tokens"]
        usage.reasoning = last["reasoning_output_tokens"]
        usage.window = info["model_context_window"] as? Int
        if let input = usage.input, input > 0, usage.context != nil {
          usage.compacted = false
        }
        if last["input_tokens"] == 0, let estimate = last["total_tokens"], estimate > 0 {
          usage.compacted = true
          usage.input = estimate
          usage.cached = nil
          usage.cacheWrite = nil
        }
        usage.includesReasoning = info["last_usage_includes_reasoning"] as? Bool ?? true
        let total = info["total_token_usage"] as? [String: Int]
        usage.totalIn = total?["input_tokens"]
        usage.totalCached = total?["cached_input_tokens"]
        usage.totalCacheWrite = total?["cache_write_input_tokens"]
        usage.totalOut = total?["output_tokens"]
        usage.totalReasoning = total?["reasoning_output_tokens"]
        if let sum = total?["total_tokens"], sum != lastTotal {
          lastTotal = sum
          usage.calls += 1
          usage.turnCalls += 1
        }
        usage.turnOut = max(0, (usage.totalOut ?? 0) - baseOut)
        usage.turnThink = max(0, (usage.totalReasoning ?? 0) - baseThink)
      }
      if let limits = p["rate_limits"] as? [String: Any] {
        usage.plan = limits["plan_type"] as? String
        usage.limits = ["primary", "secondary"].compactMap { key in
          guard let item = limits[key] as? [String: Any], let m = item["window_minutes"] as? Int,
            m > 0, let used = item["used_percent"] as? Double
          else { return nil }
          let name = m % 1440 == 0 ? "\(m/1440)d" : m % 60 == 0 ? "\(m/60)h" : "\(m)m"
          return Limit(
            name: name, left: max(0, 100 - used),
            resetsAt: (item["resets_at"] as? Double).map { Date(timeIntervalSince1970: $0) })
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
    case .unresolvedTab: return (nil,"Waiting")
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
