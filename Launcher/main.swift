import AppKit
import os

let workspace = NSWorkspace.shared
let hostBundleID = "com.openai.codex"
let pulseBundleID = "local.danielpan.codex-pulse"
let pulseURL = URL(fileURLWithPath: CommandLine.arguments[0])
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .resolvingSymlinksInPath()
let logger = Logger(subsystem: pulseBundleID, category: "Launcher")

if CommandLine.arguments.dropFirst().first == "--quit" {
  for app in NSRunningApplication.runningApplications(withBundleIdentifier: pulseBundleID)
  where app.bundleURL?.resolvingSymlinksInPath().path == pulseURL.path {
    _ = app.terminate()
  }
  exit(0)
}

func launchPulse() {
  let configuration = NSWorkspace.OpenConfiguration()
  configuration.activates = false
  workspace.openApplication(at: pulseURL, configuration: configuration) { _, error in
    if let error {
      logger.error("Could not open Codex Pulse: \(error.localizedDescription, privacy: .public)")
    }
  }
}

let observer = workspace.notificationCenter.addObserver(
  forName: NSWorkspace.didLaunchApplicationNotification, object: workspace, queue: .main
) { notification in
  guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
        app.bundleIdentifier == hostBundleID else { return }
  launchPulse()
}
if NSRunningApplication.runningApplications(withBundleIdentifier: hostBundleID).contains(where: { !$0.isTerminated }) {
  launchPulse()
}
// Keep the run loop available for workspace notifications while Codex is closed.
RunLoop.main.add(Port(), forMode: .common)
RunLoop.main.run()
workspace.notificationCenter.removeObserver(observer)
