import ApplicationServices
import Cocoa
import SwiftUI

func pct(_ n: Double?) -> String { n.map { String(format: "%.1f%%", $0) } ?? "—" }
func count(_ n: Int?) -> String { n.map { $0.formatted() } ?? "—" }

final class Display: ObservableObject {
  @Published var usage = Usage()
  @Published var title = ""
  @Published var source = "Connecting"
  @Published var expanded = false
  var toggle: () -> Void = {}
  var dragBegan: () -> Void = {}
  var dragEnded: () -> Void = {}
}

struct Meter: View {
  @ObservedObject var data: Display
  var body: some View {
    let u = data.usage
    VStack(alignment: .trailing, spacing: 3) {
      if data.expanded {
        VStack(alignment: .leading, spacing: 9) {
          HStack {
            Text("Codex Pulse").fontWeight(.semibold)
            Spacer()
            Text(data.source).foregroundStyle(.secondary)
          }
          Text(data.title.isEmpty ? "Waiting for usage" : data.title).lineLimit(1).truncationMode(
            .tail)
          Divider()
          row("Reply speed", u.speed.map { String(format: "%.1f tok/s", $0) } ?? "—")
          row(
            "Last turn · first token",
            u.ttft.map { String(format: "%.2f s", Double($0) / 1000) } ?? "—")
          row("Input / context window", count(u.input) + " / " + count(u.window))
          row("Context remaining", count(u.window.flatMap { w in u.input.map { max(0, w - $0) } }))
          row("Cached / input", count(u.cached) + " / " + count(u.input))
          row("Cache · last / overall", pct(u.stepCache) + " / " + pct(u.cache))
          row("Total input / output", count(u.totalIn) + " / " + count(u.totalOut))
          if !u.limits.isEmpty {
            Divider()
            Text(u.limits.joined(separator: "   ·   ")).foregroundStyle(.secondary)
          }
        }.font(.system(size: 12)).padding(13).frame(width: 302).background(
          .regularMaterial, in: RoundedRectangle(cornerRadius: 12))
      }
      HStack(spacing: 5) {
        Circle().fill(data.source == "Current chat" ? Color.mint : Color.orange).frame(
          width: 5, height: 5)
        if data.source != "Current chat" {
          Text(data.source == "Recent activity" ? "Recent" : "Waiting")
        }
        Text((u.speed.map { String(format: "%.1f", $0) } ?? "—") + " tok/s")
        Text("·").foregroundStyle(.secondary)
        Text("Ctx " + (u.context.map { String(format: "%.0f%%", $0) } ?? "—"))
        Text("·").foregroundStyle(.secondary)
        Text("Cache " + pct(u.cache))
      }.font(.system(size: 12, weight: .medium)).monospacedDigit().padding(.horizontal, 7)
        .frame(height: 21).background(.regularMaterial, in: Capsule()).contentShape(Capsule())
        .overlay(PillInput(data: data))
        .accessibilityLabel("Codex Pulse usage details")
        .help("Show usage details · " + data.source)
    }.fixedSize()
  }
  func row(_ title: String, _ value: String) -> some View {
    HStack {
      Text(title).foregroundStyle(.secondary)
      Spacer()
      Text(value).monospacedDigit()
    }
  }
}

struct PillInput: NSViewRepresentable {
  let data: Display
  func makeNSView(context: Context) -> DragSurface { DragSurface(data) }
  func updateNSView(_ view: DragSurface, context: Context) {}
}
final class DragSurface: NSView {
  let data: Display
  var start = CGPoint.zero, origin = CGPoint.zero
  var dragged = false
  init(_ data: Display) {
    self.data = data
    super.init(frame: .zero)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel("Codex Pulse usage details")
  }
  required init?(coder: NSCoder) { fatalError() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func accessibilityPerformPress() -> Bool {
    data.toggle()
    return true
  }
  override func mouseDown(with event: NSEvent) {
    start = NSEvent.mouseLocation
    origin = window?.frame.origin ?? .zero
    dragged = false
  }
  override func mouseDragged(with event: NSEvent) {
    let p = NSEvent.mouseLocation
    if !dragged && hypot(p.x - start.x, p.y - start.y) < 3 { return }
    if !dragged {
      data.dragBegan()
      dragged = true
    }
    window?.setFrameOrigin(CGPoint(x: origin.x + p.x - start.x, y: origin.y + p.y - start.y))
  }
  override func mouseUp(with event: NSEvent) {
    if dragged { data.dragEnded() } else { data.toggle() }
  }
}
final class Panel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

final class Controller: NSObject, NSApplicationDelegate {
  let data = Display(), placement = Placement(), reader = LogReader()
  let queue = DispatchQueue(label: "CodexPulse.metrics", qos: .utility)
  let catalog = Catalog(), routeLog = DesktopRoute()
  var panel: Panel!, host: NSHostingView<Meter>!, tray: NSStatusItem!
  let events = WindowEvents()
  var timer: Timer?, pendingGeometry: Timer?, loading = false, lastGeometry = Date.distantPast
  var visibleTarget: Target?, displayedID: String?
  var observedNumber: Int?, dragging = false
  let prefs = UserDefaults.standard
  func applicationDidFinishLaunching(_ note: Notification) {
    panel = Panel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    host = NSHostingView(rootView: Meter(data: data))
    panel.contentView = host
    data.toggle = { [weak self] in
      guard let self else { return }
      self.data.expanded.toggle()
      self.layout()
    }
    data.dragBegan = { [weak self] in self?.dragging = true }
    data.dragEnded = { [weak self] in
      guard let self else { return }
      let target = placement.target() ?? visibleTarget
      if let target {
        prefs.set(
          [panel.frame.maxX - target.window.minX, panel.frame.minY - target.window.minY],
          forKey: "manualAnchor")
        visibleTarget = target
        observedNumber = target.number
      }
      dragging = false
      layout()
    }
    tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    tray.button?.image = NSImage(
      systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Codex Pulse")
    let menu = NSMenu()
    menu.addItem(withTitle: "Codex Pulse", action: nil, keyEquivalent: "")
    let reset = menu.addItem(
      withTitle: "Reset to Bottom Right", action: #selector(resetPosition), keyEquivalent: "")
    reset.target = self
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "Quit Codex Pulse", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    tray.menu = menu
    events.changed = { [weak self] in
      guard let self, self.pendingGeometry == nil else { return }
      self.pendingGeometry = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: false) {
        [weak self] _ in
        self?.pendingGeometry = nil
        self?.updateGeometry()
      }
    }
    let nc = NSWorkspace.shared.notificationCenter
    nc.addObserver(self, selector: #selector(hostTerminated(_:)),
                   name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    for name in [
      NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
      NSWorkspace.didWakeNotification,
    ] {
      nc.addObserver(self, selector: #selector(focusChanged), name: name, object: nil)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(focusChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    focusChanged()
  }
  @objc func hostTerminated(_ notification: Notification) {
    guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
          app.bundleIdentifier == "com.openai.codex" else { return }
    let otherHostIsRunning = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
      .contains { $0.processIdentifier != app.processIdentifier && !$0.isTerminated }
    if !otherHostIsRunning { NSApp.terminate(nil) }
  }

  @objc func focusChanged() {
    timer?.invalidate()
    timer = nil
    guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.openai.codex" else {
      pendingGeometry?.invalidate()
      pendingGeometry = nil
      events.detach()
      panel.orderOut(nil)
      visibleTarget = nil
      data.expanded = false
      return
    }
    updateGeometry()
    poll()
    timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
      guard let self else { return }
      if Date().timeIntervalSince(self.lastGeometry) >= 60 {
        self.updateGeometry()
      } else if let number = self.observedNumber {
        let shown = self.placement.isOnScreen(number: number)
        if !shown && self.visibleTarget != nil {
          self.panel.orderOut(nil)
          self.data.expanded = false
          self.visibleTarget = nil
          // Another Codex window may now be frontmost.
          self.updateGeometry()
        } else if shown && self.visibleTarget == nil {
          self.updateGeometry()
        }
      } else if self.visibleTarget == nil {
        // The app can activate before its first window appears.
        self.updateGeometry()
      }
      self.poll()
    }
    timer?.tolerance = 0.3
    RunLoop.main.add(timer!, forMode: .common)
  }
  @objc func resetPosition() {
    prefs.removeObject(forKey: "manualAnchor")
    updateGeometry()
  }
  func updateGeometry() {
    guard !dragging else { return }
    lastGeometry = Date()
    events.attach(NSWorkspace.shared.frontmostApplication)
    visibleTarget = placement.target()
    guard visibleTarget != nil else {
      panel.orderOut(nil)
      data.expanded = false
      return
    }
    observedNumber = visibleTarget?.number
    layout()
    if !panel.isVisible { panel.orderFrontRegardless() }
  }
  func poll() {
    guard let target = visibleTarget, !loading else { return }
    loading = true
    queue.async { [self] in
      let id = target.singleWindow ? routeLog.update(pid: target.pid) : nil
      let session = catalog.session(id: id)
      let usage = session.map { reader.read($0.path) } ?? Usage()
      DispatchQueue.main.async { [self] in
        loading = false
        if displayedID != session?.id { data.expanded = false }
        let title = session?.title ?? ""
        let source = session == nil ? "Waiting" : id == nil ? "Recent activity" : "Current chat"
        guard
          displayedID != session?.id || data.usage != usage || data.source != source
            || data.title != title
        else { return }
        displayedID = session?.id
        data.title = title
        data.source = source
        data.usage = usage
        layout()
      }
    }
  }
  func layout() {
    guard !dragging, let target = visibleTarget else { return }
    host.layoutSubtreeIfNeeded()
    let size = host.fittingSize
    guard size.width > 0, size.height > 0 else { return }
    let frame = target.window
    let right = frame.maxX - 10
    let bottom = frame.minY + 5
    var desired = NSRect(
      x: max(frame.minX, right - size.width), y: bottom, width: size.width, height: size.height)
    if let offset = prefs.array(forKey: "manualAnchor") as? [Double], offset.count == 2 {
      desired.origin = NSPoint(x: frame.minX + offset[0] - size.width, y: frame.minY + offset[1])
      if !NSScreen.screens.contains(where: { $0.frame.intersects(desired) }) {
        desired.origin = NSPoint(x: right - size.width, y: bottom)
      }
    }
    if panel.frame != desired { panel.setFrame(desired, display: true) }
  }
}

if CommandLine.arguments.contains("--probe") {
  let placement = Placement()
  let target = placement.target()
  print("AX:", AXIsProcessTrusted(), "window:", target?.window.debugDescription ?? "hidden")
  let catalog = Catalog()
  let routedID = target.flatMap { $0.singleWindow ? DesktopRoute().update(pid: $0.pid) : nil }
  if let session = catalog.session(id: routedID) {
    let u = LogReader().read(session.path)
    print(
      "source:", routedID == nil ? "latest" : "selected", "id:", session.id, "context:",
      pct(u.context), "cache:", pct(u.cache), "reply tok/s:",
      u.speed.map { String(format: "%.1f", $0) } ?? "—")
  }
} else {
  let app = NSApplication.shared
  let delegate = Controller()
  app.setActivationPolicy(.accessory)
  app.delegate = delegate
  app.run()
}
