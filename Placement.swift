import AppKit
import ApplicationServices

struct Target {
  let window: CGRect
  let number: Int
  let pid: Int32
  let singleWindow: Bool
}

final class Placement {
  private struct Window {
    let rect: CGRect
    let number: Int
  }

  func target() -> Target? {
    guard let host = NSWorkspace.shared.frontmostApplication,
      host.bundleIdentifier == "com.openai.codex",
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
      !windows.isEmpty
    else { return nil }
    let candidates = windows.compactMap { win -> Window? in
      guard (win[kCGWindowOwnerPID as String] as? Int) == Int(host.processIdentifier),
        (win[kCGWindowLayer as String] as? Int) == 0,
        let raw = win[kCGWindowBounds as String] as? NSDictionary,
        let rect = CGRect(dictionaryRepresentation: raw),
        let number = win[kCGWindowNumber as String] as? Int
      else { return nil }
      return Window(rect: rect, number: number)
    }
    guard !candidates.isEmpty else { return nil }
    // The current main and detached Codex windows have a minimum size of at least 400×400.
    // Keep automatic placement available without Accessibility access.
    let eligible = normalWindows(candidates, pid: host.processIdentifier)
      ?? candidates.filter { $0.rect.width >= 400 && $0.rect.height >= 400 }
    guard let chosen = eligible.first else { return nil }
    return Target(
      window: flip(chosen.rect), number: chosen.number, pid: host.processIdentifier,
      singleWindow: eligible.count == 1)
  }

  private func normalWindows(_ candidates: [Window], pid: pid_t) -> [Window]? {
    guard AXIsProcessTrusted() else { return nil }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.15)
    guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }

    // A browser preview can be a layer-zero window owned by the same process.
    let focused = attribute(app, kAXFocusedWindowAttribute)
    let main = attribute(app, kAXMainWindowAttribute)
    var matches: [Int: AXUIElement] = [:]
    for window in windows {
      guard attribute(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
        attribute(window, kAXCloseButtonAttribute) != nil,
        attribute(window, kAXMinimizedAttribute) as? Bool != true,
        let frame = frame(of: window),
        let match = candidates.first(where: {
          matches[$0.number] == nil && $0.rect.insetBy(dx: -1, dy: -1).contains(frame)
            && frame.insetBy(dx: -1, dy: -1).contains($0.rect)
        })
      else { continue }
      matches[match.number] = window
    }

    var eligible = candidates.filter { matches[$0.number] != nil }
    for preferred in [focused, main].compactMap({ $0 }) {
      if let index = eligible.firstIndex(where: {
        matches[$0.number].map { CFEqual($0, preferred) } == true
      }) {
        eligible.insert(eligible.remove(at: index), at: 0)
        break
      }
    }
    return eligible
  }

  private func frame(of window: AXUIElement) -> CGRect? {
    guard let position = attribute(window, kAXPositionAttribute),
      CFGetTypeID(position) == AXValueGetTypeID(),
      let size = attribute(window, kAXSizeAttribute),
      CFGetTypeID(size) == AXValueGetTypeID()
    else { return nil }
    var origin = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
      AXValueGetValue(size as! AXValue, .cgSize, &dimensions)
    else { return nil }
    return CGRect(origin: origin, size: dimensions)
  }

  private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
  }

  func windowState(number: Int) -> (frame: CGRect, isOnScreen: Bool)? {
    guard
      let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number))
        as? [[String: Any]],
      let row = rows.first,
      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
      let frame = CGRect(dictionaryRepresentation: bounds)
    else { return nil }
    return (flip(frame), row[kCGWindowIsOnscreen as String] as? Bool == true)
  }

  static func screenIndex(for rect: CGRect, in screens: [CGRect]) -> Int? {
    var bestIndex: Int?
    var bestArea: CGFloat = 0
    for (index, screen) in screens.enumerated() {
      let overlap = rect.intersection(screen)
      if overlap.isEmpty { continue }
      let area = overlap.width * overlap.height
      if area > bestArea {
        bestIndex = index
        bestArea = area
      }
    }
    return bestIndex
  }

  static func constrain(_ frame: CGRect, to bounds: CGRect) -> CGRect {
    // Preserve the bottom-right controls even if the expanded panel exceeds the work area.
    let x = min(max(frame.minX, bounds.minX), bounds.maxX - frame.width)
    let y = max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
    return CGRect(origin: CGPoint(x: x, y: y), size: frame.size)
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
      let names = [kAXFocusedWindowChangedNotification, kAXWindowCreatedNotification,
                   kAXWindowMovedNotification, kAXWindowResizedNotification]
      for name in names {
        AXObserverAddNotification(observer, app, name as CFString, context)
      }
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
