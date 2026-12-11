import AppKit
import ServiceManagement
import os

let workspace = NSWorkspace.shared
let hostBundleID = "com.openai.codex"
let pulseBundleID = "local.danielpan.codex-pulse"
let pulseURL = URL(fileURLWithPath: CommandLine.arguments[0])
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .resolvingSymlinksInPath()
let logger = Logger(subsystem: pulseBundleID, category: "Launcher")

if CommandLine.arguments.dropFirst().first == "--background-status" {
  guard CommandLine.arguments.count == 3 else { exit(1) }
  let plist = URL(fileURLWithPath: CommandLine.arguments[2])
  if SMAppService.statusForLegacyPlist(at: plist) == .requiresApproval {
    print("requires-approval")
  }
  exit(0)
}

if CommandLine.arguments.dropFirst().first == "--install-update" {
  func installUpdate() -> Int32 {
    guard CommandLine.arguments.count == 7,
          let directory = UpdatePackage.stagingDirectory(for: URL(fileURLWithPath: CommandLine.arguments[0]))
    else { return 1 }
    let pulsePID = getppid()
    defer { try? FileManager.default.removeItem(at: directory) }
    do {
      try UpdatePackage.install(in: directory, version: CommandLine.arguments[2],
                                build: CommandLine.arguments[3], checksum: CommandLine.arguments[4],
                                replacing: CommandLine.arguments[5], build: CommandLine.arguments[6]) {
        // PackageKit attributes its scripts to the initiating app. Quit Pulse before
        // starting Installer so those scripts never have to terminate that app.
        guard pulsePID > 1, kill(pulsePID, 0) == 0 else { return }
        do {
          try FileHandle.standardOutput.write(contentsOf: UpdatePackage.readyToInstall)
        } catch {
          if kill(pulsePID, 0) != 0 { return }
          throw error
        }
        let deadline = Date().addingTimeInterval(10)
        while kill(pulsePID, 0) == 0 {
          guard Date() < deadline else {
            throw UpdateInstallationError(reason: "Codex Pulse could not quit for the update. Try again.")
          }
          Thread.sleep(forTimeInterval: 0.05)
        }
      }
      try UpdatePackage.relaunch()
      return 0
    } catch {
      let isRunning = NSRunningApplication.runningApplications(withBundleIdentifier: pulseBundleID)
        .contains { !$0.isTerminated && $0.bundleURL?.path == UpdatePackage.installedApp.path }
      if !isRunning { try? UpdatePackage.relaunch() }
      let application = NSApplication.shared
      application.setActivationPolicy(.accessory)
      let alert = NSAlert()
      alert.alertStyle = .warning
      alert.messageText = "Codex Pulse couldn’t finish updating"
      alert.informativeText = error.localizedDescription
      application.activate()
      alert.runModal()
      return 1
    }
  }
  exit(installUpdate())
}

if CommandLine.arguments.dropFirst().first == "--quit" {
  let installedInstances = NSRunningApplication.runningApplications(withBundleIdentifier: pulseBundleID)
    .filter { $0.bundleURL?.resolvingSymlinksInPath().path == pulseURL.path }
  for instance in installedInstances { _ = instance.terminate() }
  RunLoop.current.add(Port(), forMode: .default)
  let deadline = Date().addingTimeInterval(10)
  while installedInstances.contains(where: { !$0.isTerminated }) {
    if Date() >= deadline { exit(1) }
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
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
