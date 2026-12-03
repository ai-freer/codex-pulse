import AppKit
import ApplicationServices

struct Target {
  let window: CGRect
  let number: Int
  let pid: Int32
  let singleWindow: Bool
}

final class Placement {
  func target() -> Target? {
    guard let host = NSWorkspace.shared.frontmostApplication,
      host.bundleIdentifier == "com.openai.codex",
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
      !windows.isEmpty
    else { return nil }
    let eligible = windows.compactMap { win -> (CGRect, Int)? in
      guard (win[kCGWindowOwnerPID as String] as? Int) == Int(host.processIdentifier),
        (win[kCGWindowLayer as String] as? Int) == 0,
        let raw = win[kCGWindowBounds as String] as? NSDictionary,
        let r = CGRect(dictionaryRepresentation: raw), r.width > 280, r.height > 180
      else { return nil }
      return (r, win[kCGWindowNumber as String] as? Int ?? 0)
    }
    guard let (rect, number) = eligible.first else { return nil }
    return Target(
      window: flip(rect), number: number, pid: host.processIdentifier,
      singleWindow: eligible.count == 1)
  }
  func isOnScreen(number: Int) -> Bool {
    guard
      let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number))
        as? [[String: Any]],
      let row = rows.first
    else { return false }
    return row[kCGWindowIsOnscreen as String] as? Bool == true
  }
  private func flip(_ rect: CGRect) -> CGRect {
    let top = CGDisplayBounds(CGMainDisplayID()).height
    return CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
  }
}

// Listen for geometry changes only while the host is frontmost.
final class WindowEvents {
  private var observer: AXObserver?
  private var pid: pid_t = 0
  private var window: AXUIElement?
  var changed: () -> Void = {}

  func attach(_ host: NSRunningApplication?) {
    guard let host, AXIsProcessTrusted() else {
      detach()
      return
    }
    if pid != host.processIdentifier || observer == nil {
      detach()
      let callback: AXObserverCallback = { _, _, _, info in
        guard let info else { return }
        let monitor = Unmanaged<WindowEvents>.fromOpaque(info).takeUnretainedValue()
        monitor.changed()
      }
      guard AXObserverCreate(host.processIdentifier, callback, &observer) == .success, let observer
      else { return }
      pid = host.processIdentifier
      let app = AXUIElementCreateApplication(pid)
      let context = Unmanaged.passUnretained(self).toOpaque()
      AXObserverAddNotification(
        observer, app, kAXFocusedWindowChangedNotification as CFString, context)
      AXObserverAddNotification(observer, app, kAXWindowCreatedNotification as CFString, context)
      CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
    guard let observer else { return }
    let app = AXUIElementCreateApplication(pid)
    var value: CFTypeRef?
    guard
      AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
      let value
    else { return }
    let focused = value as! AXUIElement
    if let window, CFEqual(window, focused) { return }
    let names = [kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification]
    if let window {
      for name in names { AXObserverRemoveNotification(observer, window, name as CFString) }
    }
    window = focused
    for name in names {
      AXObserverAddNotification(
        observer, focused, name as CFString, Unmanaged.passUnretained(self).toOpaque())
    }
  }
  func detach() {
    if let observer {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
    observer = nil
    window = nil
    pid = 0
  }
}
