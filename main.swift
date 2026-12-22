import ApplicationServices
import Cocoa
import SwiftUI

func pct(_ n: Double?) -> String { n.map { String(format: "%.1f%%", $0) } ?? "—" }
func count(_ n: Int?) -> String { n.map { $0.formatted() } ?? "—" }

final class Display: ObservableObject {
  @Published var usage = Usage()
  @Published var title = ""
  @Published var source = "Connecting"
  @Published var navigationLogMissing = false
  var isChatGPTConversation: Bool { source == "ChatGPT" }
  @Published var expanded = false {
    didSet { if !expanded { detailed = false } }
  }
  @Published var detailed = false
  var toggle: () -> Void = {}
  var toggleDetails: () -> Void = {}
  var snap: () -> Void = {}
  var dragBegan: () -> Void = {}
  var dragEnded: () -> Void = {}
}

struct Meter: View {
  @ObservedObject var data: Display
  var body: some View {
    let u = data.usage
    VStack(alignment: .trailing, spacing: 3) {
      if data.expanded {
        DetailsCard(data: data)
          .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
          .padding([.top, .leading], 12)
      }
      HStack(spacing: 0) {
        HStack(spacing: 5) {
          Circle().fill(data.source == "Waiting" || data.isChatGPTConversation ? Color.orange : Color.mint).frame(
            width: 5, height: 5)
          if data.isChatGPTConversation {
            Text("ChatGPT · No metrics")
          } else {
            if data.source != "Current chat" {
              Text(data.source)
            }
            Text((u.speed.map { String(format: "%.1f", $0) } ?? "—") + " tok/s")
            Text("·").foregroundStyle(.secondary)
            let context = ContextDisplay(u)
            if u.compacted {
              Text("Ctx Compacted").foregroundColor(context.color).fontWeight(context.weight)
            } else {
              let value = Text(context.percentage).foregroundColor(context.color).fontWeight(context.weight)
              Text("Ctx \(value)")
            }
            Text("·").foregroundStyle(.secondary)
            Text("Cache " + pct(u.cache))
          }
        }.font(.system(size: 11, weight: .medium)).monospacedDigit().padding(.horizontal, 7)
          .frame(height: 21).contentShape(Rectangle())
          .overlay(PillInput(data: data))
          .accessibilityLabel("Codex Pulse usage details")
          .help("Hover to show usage details · " + data.source)
        Divider().frame(height: 11)
        Button(action: { data.snap() }) {
          Image(systemName: "arrow.down.right")
            .font(.system(size: 11, weight: .semibold))
            .frame(width: 24, height: 21).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Snap to bottom right and resume automatic positioning")
        .accessibilityLabel("Snap to bottom right")
      }.background(.regularMaterial, in: Capsule())
    }.fixedSize()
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
    if dragged { data.dragEnded() }
  }
}

final class MeterHost: NSHostingView<Meter> {
  private var hoverArea: NSTrackingArea?
  var pointerChanged: () -> Void = {}

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    guard hoverArea == nil else { return }
    // Track the strip, the expanded card, and the gap between them as one area.
    let area = NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    if event.trackingArea === hoverArea { pointerChanged() }
    else { super.mouseEntered(with: event) }
  }

  override func mouseExited(with event: NSEvent) {
    if event.trackingArea === hoverArea { pointerChanged() }
    else { super.mouseExited(with: event) }
  }
}

final class Panel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

final class Controller: NSObject, NSApplicationDelegate {
  let data = Display(), placement = Placement(), reader = LogReader()
  let queue = DispatchQueue(label: "CodexPulse.metrics", qos: .utility)
  let catalog = Catalog(), routeLog = DesktopRoute(), paneFocus = PaneFocus()
  var panel: Panel!, host: MeterHost!, tray: NSStatusItem!
  let events = WindowEvents()
  let updates = UpdateChecker()
  var timer: Timer?, pendingGeometry: Timer?, loading = false, lastGeometry = Date.distantPast
  private var hoverCloseTimer: Timer?
  var visibleTarget: Target?, displayedID: String?
  var trackedTarget: Target?, dragging = false
  static let snapInterval: TimeInterval = 300
  // Store the strip’s bottom-right point in screen coordinates. The details grow up and left.
  var manualPoint: NSPoint? {
    didSet {
      if let manualPoint {
        prefs.set([manualPoint.x, manualPoint.y], forKey: "manualScreenPoint")
      } else {
        prefs.removeObject(forKey: "manualScreenPoint")
      }
    }
  }
  let prefs = UserDefaults.standard
  private let didHandleInitialAccessibilityPrompt = "didHandleInitialAccessibilityPrompt"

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
    host = MeterHost(rootView: Meter(data: data))
    host.pointerChanged = { [weak self] in self?.updateHover() }
    panel.contentView = host
    data.toggle = { [weak self] in
      guard let self else { return }
      self.cancelHoverClose()
      self.data.expanded.toggle()
      self.layout()
    }
    data.toggleDetails = { [weak self] in
      guard let self else { return }
      self.data.detailed.toggle()
      self.layout()
    }
    if let point = prefs.array(forKey: "manualScreenPoint") as? [Double], point.count == 2 {
      manualPoint = NSPoint(x: point[0], y: point[1])
    }
    data.snap = { [weak self] in self?.resetPosition() }
    data.dragBegan = { [weak self] in
      self?.dragging = true
      self?.cancelHoverClose()
    }
    data.dragEnded = { [weak self] in
      guard let self else { return }
      manualPoint = NSPoint(x: panel.frame.maxX, y: panel.frame.minY)
      dragging = false
      layout()
      updateHover()
    }
    tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    tray.button?.image = NSImage(
      systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Codex Pulse")
    let menu = NSMenu()
    let about = menu.addItem(
      withTitle: "About Codex Pulse", action: #selector(showAbout), keyEquivalent: "")
    about.target = self
    menu.addItem(updates.menuItem)
    menu.addItem(.separator())
    let reset = menu.addItem(
      withTitle: "Reset to Bottom Right", action: #selector(resetPosition), keyEquivalent: "")
    reset.target = self
    if !AXIsProcessTrusted() {
      let enable = menu.addItem(
        withTitle: "Enable Split Chat Focus…", action: #selector(openAccessibilitySettings),
        keyEquivalent: "")
      enable.target = self
    }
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
    if !prefs.bool(forKey: didHandleInitialAccessibilityPrompt) {
      prefs.set(true, forKey: didHandleInitialAccessibilityPrompt)
      if !AXIsProcessTrusted() {
        DispatchQueue.main.async { self.requestAccessibilityOnFirstLaunch() }
      }
    }
  }
  @objc func hostTerminated(_ notification: Notification) {
    guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
          app.bundleIdentifier == "com.openai.codex" else { return }
    let otherHostIsRunning = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
      .contains { $0.processIdentifier != app.processIdentifier && !$0.isTerminated }
    if !otherHostIsRunning { NSApp.terminate(nil) }
  }

  @objc func focusChanged() {
    DispatchQueue.main.async { [weak self] in self?.updates.checkAutomatically() }
    timer?.invalidate()
    timer = nil
    guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.openai.codex" else {
      pendingGeometry?.invalidate()
      pendingGeometry = nil
      events.detach()
      hidePanel()
      return
    }
    updateGeometry()
    poll()
    timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
      guard let self else { return }
      if self.manualPoint == nil && Date().timeIntervalSince(self.lastGeometry) >= Self.snapInterval {
        self.updateGeometry()
      } else if let target = self.trackedTarget,
                let state = self.placement.windowState(number: target.number) {
        if state.isOnScreen {
          if self.visibleTarget == nil || (self.manualPoint == nil && state.frame != target.window) {
            self.updateGeometry()
          }
        } else if self.visibleTarget != nil {
          self.hidePanel()
        }
      } else {
        // Discover the first window, or replace a closed one.
        self.updateGeometry()
      }
      self.poll()
    }
    timer?.tolerance = 0.3
    RunLoop.main.add(timer!, forMode: .common)
  }
  private func requestAccessibilityOnFirstLaunch() {
    guard !AXIsProcessTrusted() else { return }
    if #available(macOS 27.3, *) {
      let alert = NSAlert()
      alert.messageText = "Enable Split Chat Focus?"
      alert.informativeText = "Pulse uses this optional permission to identify the active pane in Codex. In System Settings, choose only Codex. You can keep using the main-chat overlay without this permission."
      alert.addButton(withTitle: "Open System Settings")
      alert.addButton(withTitle: "Not Now").keyEquivalent = "\u{1b}"
      alert.window.level = .floating
      alert.window.hidesOnDeactivate = false
      NSApp.activate()
      if alert.runModal() == .alertFirstButtonReturn {
        openAccessibilitySettings()
      }
    } else {
      let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
      _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }
  }

  @objc func showAbout() {
    NSApp.activate()
    NSApp.orderFrontStandardAboutPanel(nil)
  }

  @objc func openAccessibilitySettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
      NSWorkspace.shared.open(url)
    }
  }
  @objc func resetPosition() {
    manualPoint = nil
    prefs.removeObject(forKey: "manualAnchor")
    updateGeometry()
  }
  func updateGeometry() {
    guard !dragging else { return }
    lastGeometry = Date()
    events.attach(NSWorkspace.shared.frontmostApplication)
    guard let target = placement.target() else {
      hidePanel()
      return
    }
    trackedTarget = target
    if manualPoint == nil, let offset = prefs.array(forKey: "manualAnchor") as? [Double], offset.count == 2 {
      manualPoint = NSPoint(x: target.window.minX + offset[0], y: target.window.minY + offset[1])
      prefs.removeObject(forKey: "manualAnchor")
    }
    show(target)
  }
  func hidePanel() {
    cancelHoverClose()
    visibleTarget = nil
    panel.orderOut(nil)
    data.expanded = false
  }
  func show(_ target: Target) {
    visibleTarget = target
    layout()
    if !panel.isVisible { panel.orderFrontRegardless() }
  }
  private func updateHover() {
    guard panel.isVisible, visibleTarget != nil, !dragging else { return }
    if panel.frame.contains(NSEvent.mouseLocation) {
      cancelHoverClose()
      if !data.expanded {
        data.expanded = true
        layout()
      }
    } else if data.expanded, hoverCloseTimer == nil {
      let timer = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in
        guard let self else { return }
        self.hoverCloseTimer = nil
        guard !self.panel.frame.contains(NSEvent.mouseLocation) else { return }
        self.data.expanded = false
        self.layout()
      }
      hoverCloseTimer = timer
      RunLoop.main.add(timer, forMode: .common)
    }
  }
  private func cancelHoverClose() {
    hoverCloseTimer?.invalidate()
    hoverCloseTimer = nil
  }
  func poll() {
    guard let target = visibleTarget, !loading else { return }
    loading = true
    queue.async { [self] in
      let route = target.singleWindow ? routeLog.update(pid: target.pid) : .waiting
      let id = route.threadID
      let logMissing = route == .missingLog
      let pane = id.map { paneFocus.selection(pid:target.pid,route:$0) } ?? .unavailable
      let (session, label) = catalog.focusedSession(parent:id,pane:pane)
      let source = route == .chatGPT ? "ChatGPT" : label
      let usage = session.map { reader.read($0.path) } ?? Usage()
      DispatchQueue.main.async { [self] in
        loading = false
        guard visibleTarget?.number == target.number else {return}
        let title = session?.title ?? ""
        guard
          displayedID != session?.id || data.usage != usage || data.source != source
            || data.title != title || data.navigationLogMissing != logMissing
        else { return }
        if logMissing || displayedID != session?.id {
          data.detailed = false
        }
        displayedID = session?.id
        data.navigationLogMissing = logMissing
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
    let screens = NSScreen.screens
    guard !screens.isEmpty else { return }
    let screenFrames = screens.map(\.frame)
    let screenIndex = Placement.screenIndex(for: frame, in: screenFrames) ?? 0
    let right = frame.maxX - 10
    let bottom = frame.minY + 5
    let automaticFrame = NSRect(
      x: max(frame.minX, right - size.width), y: bottom, width: size.width, height: size.height)
    var desired = Placement.constrain(automaticFrame, to: screens[screenIndex].visibleFrame)
    if let point = manualPoint {
      let manualFrame = NSRect(x: point.x - size.width, y: point.y, width: size.width, height: size.height)
      let grip = NSRect(x: point.x - 42, y: point.y, width: 42, height: 21)
      // Fall back to the automatic frame if the display containing the grip is gone.
      if let index = Placement.screenIndex(for: grip, in: screenFrames) {
        let reachableGrip = Placement.constrain(grip, to: screens[index].visibleFrame)
        desired = manualFrame.offsetBy(dx: reachableGrip.minX - grip.minX, dy: reachableGrip.minY - grip.minY)
      }
      let anchor = NSPoint(x: desired.maxX, y: desired.minY)
      if anchor != point {
        manualPoint = anchor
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
  let route = target.flatMap { $0.singleWindow ? DesktopRoute().update(pid: $0.pid) : nil }
  let routedID = route?.threadID
  if case .missingLog? = route { print("Codex navigation log missing") }
  if case .chatGPT? = route { print("ChatGPT conversation: local usage metrics unavailable") }
  let pane = routedID.flatMap { id in target.map { PaneFocus().selection(pid:$0.pid,route:id) } } ?? .unavailable
  let (selected,label) = catalog.focusedSession(parent:routedID,pane:pane)
  if let session = selected {
    let u = LogReader().read(session.path)
    print(
      "source:", label, "id:", session.id, "context:",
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
