import ApplicationServices
import Foundation

enum PaneSelection: Equatable {
  case single, main, side(String), unresolvedTab, unavailable
}

/// Electron exposes the selected side tab as a tab panel and both transcripts as
/// Conversation scroll containers. Never infer focus from pointer coordinates.
final class PaneFocus {
  private var previousRoute: String?
  private var splitRoot: AXUIElement?
  private var sidePanel: AXUIElement?
  private var focusedSide = false
  private var previousTitle: String?
  private var lastLookup = Date.distantPast
  private var previousFocus: AXUIElement?
  private var fullViewPrimary: AXUIElement?
  private var nextTabLookup = Date.distantPast

  private func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var v: CFTypeRef?
    AXUIElementCopyAttributeValue(element, key as CFString, &v)
    return v
  }
  private func classes(_ e: AXUIElement) -> [String] {
    value(e,"AXDOMClassList") as? [String] ?? []
  }
  private func id(_ e: AXUIElement) -> String {
    value(e,"AXDOMIdentifier") as? String ?? ""
  }
  private func parent(_ e: AXUIElement) -> AXUIElement? {
    value(e,"AXParent").map { $0 as! AXUIElement }
  }
  private func search(_ start: AXUIElement, includeMainContent: Bool = false,
                      match: (AXUIElement, [String], String) -> Bool) -> AXUIElement? {
    var nodes = [start], index = 0
    while index < nodes.count && index < 220 {
      let e = nodes[index]; index += 1
      let ident = id(e), cs = classes(e)
      if match(e,cs,ident) {return e}
      if ident=="app-shell-sidebar" || cs.contains("thread-scroll-container") ||
          (!includeMainContent && cs.contains(where: {$0.contains("@container/app-shell-main-content")})) {continue}
      guard let children = value(e,"AXChildren") as? [AXUIElement] else {continue}
      nodes.append(contentsOf:children.prefix(40))
    }
    return nil
  }

  private func fullViewSelection(in window: AXUIElement) -> PaneSelection? {
    // The Full View tablist owns its buttons via aria-owns. Split view has no primary tab.
    if fullViewPrimary.flatMap(parent) == nil {
      guard Date() >= nextTabLookup else { return nil }
      nextTabLookup = Date().addingTimeInterval(3)
      fullViewPrimary = search(window, includeMainContent: true) { _, _, ident in
        ident.hasPrefix("app-shell-tab-fullscreen-primary:")
      }
    }
    guard let primary = fullViewPrimary, let group = parent(primary) else { return nil }
    func isSelected(_ tab: AXUIElement) -> Bool {
      (value(tab, "AXSelected") as? NSNumber)?.boolValue == true ||
        (value(tab, "AXValue") as? NSNumber)?.boolValue == true
    }
    if isSelected(primary) { return .main }
    let tabs = value(group, "AXTabs") as? [AXUIElement] ?? value(group, "AXChildren") as? [AXUIElement] ?? []
    let prefix = "app-shell-tab-"
    guard let tab = tabs.first(where: { id($0).hasPrefix(prefix) && isSelected($0) }) else {
      return .unresolvedTab
    }
    let panelID = "app-shell-tab-panel-" + id(tab).dropFirst(prefix.count)
    let linked = value(tab, "AXLinkedUIElements") as? [AXUIElement] ?? []
    let panel = linked.first { id($0) == panelID } ??
      search(window, includeMainContent: true) { _, _, ident in ident == panelID }
    guard let panel, search(panel, includeMainContent: true, match: { _, classes, _ in
      classes.contains("thread-scroll-container")
    }) != nil else { return .unresolvedTab }
    return .side(value(panel, "AXDescription") as? String ?? "")
  }

  func selection(pid:pid_t, route:String) -> PaneSelection {
    guard AXIsProcessTrusted() else {return .unavailable}
    if previousRoute != route {
      previousRoute=route; splitRoot=nil;sidePanel=nil;previousFocus=nil;focusedSide=false;previousTitle=nil;lastLookup = .distantPast
      fullViewPrimary=nil; nextTabLookup = .distantPast
    }
    let app=AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app,0.15)
    if let window = value(app, "AXFocusedWindow"),
       let selected = fullViewSelection(in: window as! AXUIElement) {
      // Reinspect split view on exit, even if the editor retains keyboard focus.
      splitRoot=nil; sidePanel=nil; previousFocus=nil; previousTitle=nil
      focusedSide=false; lastLookup = .distantPast
      return selected
    }
    let focus=value(app,"AXFocusedUIElement").map {$0 as! AXUIElement}
    let changed = focus != previousFocus
    if changed || Date().timeIntervalSince(lastLookup)>3 {
      lastLookup=Date()
      var node=focus, inTranscript=false, focusTab:AXUIElement?
      for _ in 0..<42 {
        guard let e=node else {break}
        let cs=classes(e)
        if cs.contains("thread-scroll-container") {inTranscript=true}
        if id(e).hasPrefix("app-shell-tab-panel-") {focusTab=e}
        if cs.contains("rtl:flex-row-reverse") && cs.contains("isolate") {
          splitRoot=e; break
        }
        node=parent(e)
      }
      if splitRoot.flatMap(parent) == nil, let w=value(app,"AXFocusedWindow") {
        splitRoot=search(w as! AXUIElement) { _,cs,_ in cs.contains("rtl:flex-row-reverse") && cs.contains("isolate") }
      }
      if let focusTab, inTranscript {sidePanel=focusTab}
      else if let sidePanel, parent(sidePanel) != nil,
              value(sidePanel,"AXDescription") as? String == previousTitle { /* same live tab */ }
      else {
        sidePanel=splitRoot.flatMap { root in search(root) { e,_,ident in
          ident.hasPrefix("app-shell-tab-panel-") && self.search(e) { _,cs,_ in cs.contains("thread-scroll-container") } != nil
        } }
      }
      let title=sidePanel.flatMap {value($0,"AXDescription") as? String}
      if previousTitle != title {focusedSide=false}
      if inTranscript {focusedSide = focusTab != nil}
      previousTitle=title; previousFocus=focus
    }
    guard splitRoot != nil else {return .unavailable}
    guard sidePanel != nil else {return .single}
    return focusedSide ? .side(previousTitle ?? "") : .main
  }
}
