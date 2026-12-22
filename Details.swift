import Cocoa
import SwiftUI

extension Color {
  static func dyn(_ light: UInt32, _ dark: UInt32, _ la: CGFloat = 1, _ da: CGFloat = 1) -> Color {
    Color(
      nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let hex = isDark ? dark : light
        return NSColor(
          srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
          blue: CGFloat(hex & 0xFF) / 255, alpha: isDark ? da : la)
      })
  }
}

enum Tone {
  static let bg = Color.dyn(0xFFFFFF, 0x232323)
  static let surface = Color.dyn(0xF6F7F9, 0x2C2C2C)
  static let hairline = Color.dyn(0x0F172A, 0xFFFFFF, 0.075, 0.08)
  static let border = Color.dyn(0x0F172A, 0xFFFFFF, 0.10, 0.10)
  static let ink = Color.dyn(0x0D0F12, 0xF5F5F5)
  static let ink2 = Color.dyn(0x4B5563, 0xB0B0B0)
  static let ink3 = Color.dyn(0x8B94A3, 0x808080)
  static let track = Color.dyn(0x0F172A, 0xFFFFFF, 0.075, 0.09)
  static let chip = Color.dyn(0x0F172A, 0xFFFFFF, 0.055, 0.08)
  static let brand = Color.dyn(0x2B7FFF, 0x4D8DF6)
  static let indigo = Color.dyn(0x6366F1, 0x818CF8)
  static let emerald = Color.dyn(0x059669, 0x34D399)
  static let mist = Color.dyn(0xCBD5E1, 0x737373)
  static let slate = Color.dyn(0x94A3B8, 0x64748B)
  static let amber = Color.dyn(0xD97706, 0xFBBF24)
  static let rose = Color.dyn(0xE11D48, 0xFB7185)
  static let contextWarning = Color.dyn(0xB45309, 0xFBBF24)
  static let contextCritical = Color.dyn(0xDC2626, 0xF87171)
}

struct ContextDisplay {
  let percentage: String
  let color: Color?
  let weight: Font.Weight

  init(_ usage: Usage) {
    // Match the warning level to the whole percentage visible in both views.
    let rounded = usage.context?.rounded()
    percentage = rounded.map { String(format: "%.0f%%", $0) } ?? "—"
    if usage.compacted {
      color = Tone.emerald
      weight = .semibold
    } else if let rounded, rounded >= 90 {
      color = Tone.contextCritical
      weight = .bold
    } else if let rounded, rounded >= 75 {
      color = Tone.contextWarning
      weight = .semibold
    } else {
      color = nil
      weight = .medium
    }
  }
}

func tok(_ n: Int?) -> String {
  guard let n else { return "—" }
  let v = Double(n)
  if v >= 1_000_000 { return String(format: v >= 10_000_000 ? "%.1fM" : "%.2fM", v / 1_000_000) }
  if v >= 1000 { return String(format: v >= 100_000 ? "%.0fk" : "%.1fk", v / 1000) }
  return "\(n)"
}

func secs(_ ms: Int?) -> String {
  guard let ms else { return "—" }
  let s = Double(ms) / 1000
  if s >= 100 { return "\(Int(s) / 60)m\(Int(s) % 60)s" }
  return String(format: s >= 10 ? "%.1fs" : "%.2fs", s)
}

func untilReset(_ date: Date?, now: Date) -> String? {
  guard let date else { return nil }
  let left = max(0, Int(date.timeIntervalSince(now)))
  if left >= 86400 { return "\(left / 86400)d \((left % 86400) / 3600)h" }
  return String(format: "%d:%02d", left / 3600, (left % 3600) / 60)
}

struct Segment {
  var value: Double
  var color: Color
}

struct Track: View {
  var segments: [Segment]
  var total: Double? = nil
  var body: some View {
    GeometryReader { geo in
      let shown = segments.filter { $0.value > 0 }
      let sum = max(total ?? 0, shown.reduce(0) { $0 + $1.value })
      let gaps = CGFloat(max(0, shown.count - 1)) * 1.5
      HStack(spacing: 1.5) {
        ForEach(Array(shown.enumerated()), id: \.offset) { _, segment in
          Rectangle().fill(segment.color)
            .frame(width: sum > 0 ? max(2, (geo.size.width - gaps) * segment.value / sum) : 0)
        }
        Spacer(minLength: 0)
      }
    }
    .frame(height: 5)
    .background(Tone.track)
    .clipShape(Capsule())
  }
}

struct Legend: View {
  var color: Color?
  var text: String
  var body: some View {
    HStack(spacing: 4) {
      if let color {
        Circle().fill(color).frame(width: 5, height: 5)
      } else {
        Circle().strokeBorder(Tone.ink3, lineWidth: 1).frame(width: 5, height: 5)
      }
      Text(text)
    }
  }
}

struct BarBlock: View {
  var name: String
  var meta: Text
  var segments: [Segment]
  var total: Double? = nil
  var legend: [Legend]
  var trailing: Legend? = nil
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(name).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Tone.ink)
          .lineLimit(1)
        Spacer(minLength: 0)
        meta.font(.system(size: 10)).foregroundStyle(Tone.ink2).lineLimit(1)
      }
      Track(segments: segments, total: total)
      HStack(spacing: 7) {
        ForEach(Array(legend.enumerated()), id: \.offset) { $0.element }
        Spacer(minLength: 0)
        if let trailing { trailing }
      }
      .font(.system(size: 9.5)).foregroundStyle(Tone.ink2).lineLimit(1)
    }
  }
}

func strong(_ s: String) -> Text { Text(s).fontWeight(.semibold).foregroundColor(Tone.ink) }

struct Chip: View {
  var text: String
  var color: Color = Tone.ink2
  var fill: Color = Tone.chip
  var body: some View {
    Text(text).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(color)
      .lineLimit(1)
      .padding(.horizontal, 6).padding(.vertical, 1.5)
      .background(fill, in: RoundedRectangle(cornerRadius: 5))
  }
}

struct DetailsCard: View {
  @ObservedObject var data: Display
  var body: some View {
    let u = data.usage
    let context = ContextDisplay(u)
    VStack(alignment: .leading, spacing: 9) {
      if data.navigationLogMissing {
        Label("Codex navigation log missing", systemImage: "exclamationmark.triangle")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(Tone.amber)
        Text("Pulse needs this log to identify the current chat.")
          .font(.system(size: 11))
          .foregroundStyle(Tone.ink2)
        Text("Quit Codex with ⌘Q, then reopen it. Pulse will read the new log automatically.")
          .font(.system(size: 11))
          .foregroundStyle(Tone.ink)
          .fixedSize(horizontal: false, vertical: true)
      } else if data.isChatGPTConversation {
        Label("ChatGPT metrics unavailable", systemImage: "info.circle")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(Tone.amber)
        Text("Pulse reads speed, context, and cache from local Codex session logs. Metrics are available for local conversations in Codex mode.")
          .font(.system(size: 11))
          .foregroundStyle(Tone.ink2)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        header(u)
        bento(u, context: context)
        contextBar(u, level: context.color ?? Tone.brand)
        if data.detailed { details(u) }
        footer(u)
        if !u.limits.isEmpty {
          Rectangle().fill(Tone.hairline).frame(height: 1)
          limits(u)
        }
      }
    }
    .monospacedDigit()
    .padding(.horizontal, 12).padding(.vertical, 10)
    .frame(width: 312)
    .background(Tone.bg, in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Tone.border))
  }

  func footer(_ u: Usage) -> some View {
    VStack(spacing: 8) {
      Rectangle().fill(Tone.hairline).frame(height: 1)
      HStack {
        Text("\(u.turns) turns · \(u.calls) calls · " + secs(u.duration))
          .font(.system(size: 10)).foregroundStyle(Tone.ink3)
        Spacer()
        Button(action: { data.toggleDetails() }) {
          HStack(spacing: 3) {
            Text(data.detailed ? "Less" : "Details")
            Image(systemName: data.detailed ? "chevron.up" : "chevron.down")
              .font(.system(size: 8, weight: .bold))
          }
          .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Tone.brand)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(data.detailed ? "Hide the full breakdown" : "Show latency, output, and session totals")
      }
    }
  }

  @ViewBuilder func details(_ u: Usage) -> some View {
      HStack(alignment: .top, spacing: 14) {
        BarBlock(
          name: "Latency", meta: strong(secs(u.duration)),
          segments: [
            Segment(value: Double(u.ttft ?? 0), color: Tone.slate),
            Segment(value: Double(max(0, (u.duration ?? 0) - (u.ttft ?? 0))), color: Tone.brand),
          ],
          legend: [
            Legend(color: Tone.slate, text: "TTFT " + secs(u.ttft)),
            Legend(
              color: Tone.brand,
              text: "Run " + secs(u.duration.map { max(0, $0 - (u.ttft ?? 0)) })),
          ])
        BarBlock(
          name: "Step Output", meta: strong(count(u.stepOut)),
          segments: [
            Segment(value: Double(u.reasoning ?? 0), color: Tone.indigo),
            Segment(value: Double(u.stepText ?? 0), color: Tone.brand),
          ],
          legend: [
            Legend(color: Tone.indigo, text: "Think " + tok(u.reasoning)),
            Legend(color: Tone.brand, text: "Text " + tok(u.stepText)),
          ])
      }
      BarBlock(
        name: "Turn Total (\(u.turnCalls) calls)",
        meta: Text("Out \(strong(count(u.turnOutput)))"),
        segments: [
          Segment(value: Double(u.turnThink), color: Tone.indigo),
          Segment(value: Double(u.turnText), color: Tone.brand),
        ],
        legend: [
          Legend(color: Tone.indigo, text: "Think " + count(u.turnThink)),
          Legend(color: Tone.brand, text: "Response " + count(u.turnText)),
        ])
      Rectangle().fill(Tone.hairline).frame(height: 1)
      HStack {
        Text("Session Total").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Tone.ink3)
        Spacer()
        Chip(text: "\(u.turns) turns / \(u.calls) calls")
      }
      totalInput(u)
      BarBlock(
        name: "Total Output", meta: Text("Total \(strong(tok(u.totalOutput)))"),
        segments: [
          Segment(value: Double(u.totalReasoning ?? 0), color: Tone.indigo),
          Segment(value: Double(u.totalText ?? 0), color: Tone.brand),
        ],
        legend: [
          Legend(color: Tone.indigo, text: "Thinking " + tok(u.totalReasoning)),
          Legend(color: Tone.brand, text: "Text/Tools " + tok(u.totalText)),
        ])
  }

  func header(_ u: Usage) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 5) {
        Text("Latest Call").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Tone.ink)
        Spacer()
        if u.running {
          TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = u.startedAt.map { max(0, Int(context.date.timeIntervalSince($0))) }
            Chip(
              text: "Running"
                + (elapsed.map { " · \($0 / 60):" + String(format: "%02d", $0 % 60) } ?? ""),
              color: Tone.brand, fill: Tone.brand.opacity(0.13))
          }
        }
        Chip(text: data.source)
      }
      if !data.title.isEmpty {
        Text(data.title).font(.system(size: 10)).foregroundStyle(Tone.ink3)
          .lineLimit(1).truncationMode(.tail)
      }
    }
  }

  func bento(_ u: Usage, context: ContextDisplay) -> some View {
    HStack(spacing: 0) {
      cell(
        "Speed", value: (u.speed ?? u.e2e).map { String(format: "%.1f", $0) } ?? "—", unit: "t/s",
        color: Tone.ink,
        sub: u.speed == nil
          ? (u.e2e == nil ? "TTFT " + secs(u.ttft) : "E2E average")
          : "E2E " + (u.e2e.map { String(format: "%.1f", $0) } ?? "—"))
      divider
      cell(
        "Context Window", value: context.percentage,
        unit: u.compacted ? "est." : nil, color: context.color ?? Tone.brand,
        sub: u.compacted
          ? "Compacted"
          : "Left " + tok(u.window.flatMap { w in u.input.map { max(0, w - $0) } }) + " / "
            + tok(u.window))
      divider
      cell(
        "Cache Hit Rate", value: pct(u.cache), unit: nil,
        color: (u.cache ?? 0) > 0 ? Tone.emerald : Tone.ink, sub: "Step " + pct(u.stepCache))
    }
    .padding(.vertical, 7)
    .background(Tone.surface, in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Tone.hairline))
  }

  var divider: some View { Rectangle().fill(Tone.hairline).frame(width: 1).padding(.vertical, 1) }

  func cell(_ label: String, value: String, unit: String?, color: Color, sub: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.system(size: 9.5, weight: .medium)).foregroundStyle(Tone.ink3)
      HStack(alignment: .firstTextBaseline, spacing: 2.5) {
        Text(value).font(.system(size: 17, weight: .semibold)).foregroundStyle(color)
        if let unit {
          Text(unit).font(.system(size: 9.5, weight: .medium)).foregroundStyle(Tone.ink3)
        }
      }
      Text(sub).font(.system(size: 9.5)).foregroundStyle(Tone.ink2).lineLimit(1)
    }
    .padding(.horizontal, 9).frame(maxWidth: .infinity, alignment: .leading)
  }

  func contextBar(_ u: Usage, level: Color) -> some View {
    let left = Legend(
      color: nil, text: "Left " + tok(u.window.flatMap { w in u.input.map { max(0, w - $0) } }))
    if u.compacted {
      return BarBlock(
        name: "Current Context",
        meta: Text("~\(strong(count(u.input))) / \(tok(u.window))"),
        segments: [Segment(value: Double(u.input ?? 0), color: Tone.emerald)],
        total: u.window.map(Double.init),
        legend: [Legend(color: Tone.emerald, text: "Compacted · exact after next call")],
        trailing: left)
    }
    let cached = u.cached ?? 0
    let write = u.cacheWrite ?? 0
    let fresh = max(0, (u.input ?? 0) - cached - write)
    var legend = [Legend(color: level.opacity(0.5), text: "New " + tok(fresh))]
    if write > 0 { legend.append(Legend(color: Tone.slate, text: "Write " + tok(write))) }
    legend.append(Legend(color: level, text: "Cached " + tok(cached) + " (" + pct(u.stepCache) + ")"))
    return BarBlock(
      name: "Current Context",
      meta: Text("\(strong(count(u.input))) / \(tok(u.window))"),
      segments: [
        Segment(value: Double(cached), color: level),
        Segment(value: Double(write), color: Tone.slate),
        Segment(value: Double(fresh), color: level.opacity(0.5)),
      ],
      total: u.window.map(Double.init),
      legend: legend,
      trailing: left)
  }

  func totalInput(_ u: Usage) -> some View {
    let cached = u.totalCached ?? 0
    let write = u.totalCacheWrite ?? 0
    let fresh = max(0, (u.totalIn ?? 0) - cached - write)
    var legend = [Legend(color: Tone.mist, text: "New " + tok(fresh))]
    if write > 0 { legend.append(Legend(color: Tone.slate, text: "Write " + tok(write))) }
    legend.append(Legend(color: Tone.emerald, text: "Cache Read " + tok(cached)))
    return BarBlock(
      name: "Total Input",
      meta: Text("Total \(strong(tok(u.totalIn))) · Hit \(pct(u.cache))"),
      segments: [
        Segment(value: Double(fresh), color: Tone.mist),
        Segment(value: Double(write), color: Tone.slate),
        Segment(value: Double(cached), color: Tone.emerald),
      ],
      legend: legend)
  }

  func limits(_ u: Usage) -> some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      HStack(spacing: 8) {
        Chip(
          text: u.plan.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Limits",
          color: Tone.ink)
        ForEach(Array(u.limits.enumerated()), id: \.offset) { _, limit in
          let color = limit.left <= 10 ? Tone.rose : limit.left <= 30 ? Tone.amber : Tone.emerald
          HStack(spacing: 5) {
            Chip(text: limit.name)
            Track(segments: [Segment(value: limit.left, color: color)], total: 100).frame(width: 34)
            Text(String(format: "%.0f%%", limit.left)).font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(Tone.ink)
            if let reset = untilReset(limit.resetsAt, now: context.date) {
              Text(reset).font(.system(size: 9.5)).italic().foregroundStyle(Tone.ink3)
            }
          }
        }
        Spacer(minLength: 0)
      }
    }
  }
}
