import AppKit

struct PulseUpdate {
  let version: String
  let build: Int?
  let downloadURL: URL
  let sha256: String?

  var displayVersion: String {
    build.map { "\(version) (\($0))" } ?? version
  }
}

enum ReleaseUpdates {
  private static let latestRelease = URL(string: "https://api.github.com/repos/ai-freer/codex-pulse/releases/latest")!
  private static let downloads = URL(string: "https://github.com/ai-freer/codex-pulse/releases/download/")!
  private static let packageName = UpdatePackage.filename
  private static let manifestName = "Codex-Pulse-update.json"

  private struct Version: Comparable {
    let numbers: [Int]

    init?(_ value: String) {
      let numbers = value.split(separator: ".").compactMap { Int($0) }
      guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
            numbers.map(String.init).joined(separator: ".") == value else { return nil }
      self.numbers = numbers
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
      lhs.numbers.lexicographicallyPrecedes(rhs.numbers)
    }
  }

  private struct Release: Decodable {
    struct Asset: Decodable {
      let name: String
      let state: String
      let digest: String?
    }

    let tagName: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]
  }

  private struct Manifest: Decodable {
    let version: String
    let build: Int
    let sha256: String
  }

  private enum CheckError: Error {
    case invalidRelease
  }

  static func availableUpdate(
    installedVersion: String, installedBuild: Int, session: URLSession = .shared
  ) async throws -> PulseUpdate? {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let release = try decoder.decode(Release.self, from: await data(at: latestRelease, session: session))
    let version = String(release.tagName.dropFirst())
    guard !release.draft, !release.prerelease, release.tagName.first == "v",
          let latest = Version(version), let installed = Version(installedVersion)
    else { throw CheckError.invalidRelease }
    guard latest >= installed else { return nil }
    let assets = release.assets.filter { $0.state == "uploaded" }
    guard let package = assets.first(where: { $0.name == packageName }) else {
      throw CheckError.invalidRelease
    }
    let releaseDownloads = downloads.appendingPathComponent(release.tagName, isDirectory: true)
    let packageURL = releaseDownloads.appendingPathComponent(packageName)
    let checksum = package.digest.flatMap { digest -> String? in
      guard digest.hasPrefix("sha256:") else { return nil }
      let value = String(digest.dropFirst("sha256:".count))
      guard value.utf8.count == 64,
            value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
      else { return nil }
      return value
    }
    guard assets.contains(where: { $0.name == manifestName }) else {
      // Older releases provide a version tag and a signed installer.
      return latest > installed
        ? PulseUpdate(version: version, build: nil, downloadURL: packageURL, sha256: checksum) : nil
    }
    let manifest = try decoder.decode(
      Manifest.self, from: await data(at: releaseDownloads.appendingPathComponent(manifestName), session: session))
    guard manifest.version == version, manifest.build > 0, manifest.sha256 == checksum
    else { throw CheckError.invalidRelease }
    guard latest > installed || manifest.build > installedBuild else { return nil }
    return PulseUpdate(version: version, build: manifest.build, downloadURL: packageURL, sha256: manifest.sha256)
  }

  private static func data(at url: URL, session: URLSession) async throws -> Data {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let (data, response) = try await session.data(for: request)
    guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
      throw CheckError.invalidRelease
    }
    return data
  }
}

final class UpdateChecker: NSObject {
  private static let interval: TimeInterval = 24 * 60 * 60
  private let prefs = UserDefaults.standard
  private let lastCheckKey = "lastUpdateCheck"
  private let lastPromptKey = "lastUpdatePrompt"
  private var timer: Timer?
  private var checking = false
  private var reportResult = false
  private var pendingUpdate: PulseUpdate?
  private var updatePanel: NSPanel?
  private var progressMessage: NSTextField?
  private var installer: Process?
  private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  private let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0

  private static let checkTitle = "Check for Updates…"
  lazy var menuItem: NSMenuItem = {
    let item = NSMenuItem(title: Self.checkTitle, action: #selector(checkManually), keyEquivalent: "")
    item.target = self
    return item
  }()

  @objc private func checkManually() {
    check(manual: true)
  }

  func checkAutomatically() {
    showPendingUpdate()
    let elapsed = (prefs.object(forKey: lastCheckKey) as? Date).map { Date().timeIntervalSince($0) }
    if let elapsed, (0..<Self.interval).contains(elapsed) {
      if timer == nil { schedule(after: Self.interval - elapsed) }
    } else {
      check(manual: false)
    }
  }

  private func schedule(after delay: TimeInterval) {
    timer?.invalidate()
    let next = Timer(timeInterval: max(1, delay), repeats: false) { [weak self] _ in
      self?.timer = nil
      self?.checkAutomatically()
    }
    next.tolerance = 60
    RunLoop.main.add(next, forMode: .common)
    timer = next
  }

  private func check(manual: Bool) {
    guard updatePanel == nil else { return }
    reportResult = reportResult || manual
    guard !checking else { return }
    checking = true
    menuItem.title = "Checking for Updates…"
    prefs.set(Date(), forKey: lastCheckKey)
    schedule(after: Self.interval)
    Task { @MainActor [weak self] in
      guard let self else { return }
      let result: Result<PulseUpdate?, Error>
      do {
        result = .success(try await ReleaseUpdates.availableUpdate(installedVersion: self.version, installedBuild: self.build))
      } catch {
        result = .failure(error)
      }
      self.finish(result)
    }
  }

  private func finish(_ result: Result<PulseUpdate?, Error>) {
    let manual = reportResult
    reportResult = false
    checking = false
    menuItem.title = Self.checkTitle
    switch result {
    case let .success(update?):
      pendingUpdate = update.displayVersion == prefs.string(forKey: lastPromptKey) ? nil : update
      if manual { showUpdate(update) } else { showPendingUpdate() }
    case .success(nil):
      pendingUpdate = nil
      if manual { showMessage("Codex Pulse is up to date", detail: "Installed version: \(version) (\(build)).") }
    case .failure:
      if manual { showMessage("Couldn’t check for updates", detail: "Check your connection to GitHub and try again.") }
    }
  }

  private func showPendingUpdate() {
    guard let update = pendingUpdate, updatePanel == nil, NSApp.modalWindow == nil,
          NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.openai.codex" else { return }
    showUpdate(update)
  }

  private func showUpdate(_ update: PulseUpdate) {
    pendingUpdate = nil
    prefs.set(update.displayVersion, forKey: lastPromptKey)
    let alert = NSAlert()
    alert.messageText = "Codex Pulse \(update.displayVersion) is available"
    alert.informativeText = "Pulse will download the update, install it, and restart."
    alert.addButton(withTitle: "Update & Restart")
    alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
    if run(alert) == .alertFirstButtonReturn {
      installUpdate(update)
    }
  }

  private func installUpdate(_ update: PulseUpdate) {
    guard updatePanel == nil else { return }
    guard Bundle.main.bundleURL.resolvingSymlinksInPath().path
            == UpdatePackage.installedApp.resolvingSymlinksInPath().path else {
      showMessage("Couldn’t update Codex Pulse", detail: "Install Pulse in ~/Applications to use in-app updates.")
      return
    }
    guard let checksum = update.sha256 else {
      showMessage("Couldn’t verify the update", detail: "GitHub did not provide an installer checksum for this release.")
      return
    }
    showUpdateProgress()
    menuItem.title = "Downloading Update…"
    Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let directory = try await self.downloadUpdate(from: update.downloadURL)
        do {
          let worker = directory.appendingPathComponent("CodexPulseUpdateInstaller")
          let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CodexPulseLauncher")
          try FileManager.default.copyItem(at: helper, to: worker)
          let process = Process()
          let readiness = Pipe()
          process.executableURL = worker
          process.standardOutput = readiness
          readiness.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            handle.readabilityHandler = nil
            guard data == UpdatePackage.readyToInstall else { return }
            DispatchQueue.main.async { NSApp.terminate(nil) }
          }
          process.arguments = [
            "--install-update", update.version, update.build.map(String.init) ?? "", checksum,
            self.version, String(self.build),
          ]
          process.terminationHandler = { [weak self] result in
            let interrupted = result.terminationReason == .uncaughtSignal
            DispatchQueue.main.async {
              self?.finishInstallation()
              if interrupted {
                self?.showMessage("Update interrupted", detail: "Check for updates to try again.")
              }
            }
          }
          self.progressMessage?.stringValue = "Verifying and installing the update…"
          self.menuItem.title = "Installing Update…"
          try process.run()
          self.installer = process
        } catch {
          try? FileManager.default.removeItem(at: directory)
          throw error
        }
      } catch {
        self.finishInstallation()
        self.showMessage("Couldn’t update Codex Pulse", detail: error.localizedDescription)
      }
    }
  }

  private func downloadUpdate(from url: URL) async throws -> URL {
    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
    let (downloaded, response) = try await URLSession.shared.download(for: request)
    let files = FileManager.default
    defer { try? files.removeItem(at: downloaded) }
    guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
      throw UpdateInstallationError(reason: "GitHub couldn’t provide the installer. Try checking for updates again.")
    }
    let directory = files.temporaryDirectory.appendingPathComponent(UpdatePackage.stagingPrefix + UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    do {
      try files.moveItem(at: downloaded, to: directory.appendingPathComponent(UpdatePackage.filename))
      return directory
    } catch {
      try? files.removeItem(at: directory)
      throw error
    }
  }

  private func showUpdateProgress() {
    let frame = NSRect(x: 0, y: 0, width: 330, height: 86)
    let panel = NSPanel(contentRect: frame, styleMask: [.titled, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    panel.title = "Updating Codex Pulse"
    panel.hidesOnDeactivate = false
    let indicator = NSProgressIndicator(frame: NSRect(x: 20, y: 34, width: 18, height: 18))
    indicator.style = .spinning
    indicator.startAnimation(nil)
    let message = NSTextField(labelWithString: "Downloading the update…")
    message.frame = NSRect(x: 48, y: 32, width: 262, height: 22)
    panel.contentView?.addSubview(indicator)
    panel.contentView?.addSubview(message)
    progressMessage = message
    updatePanel = panel
    panel.center()
    panel.orderFrontRegardless()
  }

  private func finishInstallation() {
    updatePanel?.orderOut(nil)
    updatePanel = nil
    progressMessage = nil
    installer = nil
    menuItem.title = Self.checkTitle
  }

  private func showMessage(_ title: String, detail: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    _ = run(alert)
  }

  private func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
    let priorApp = NSWorkspace.shared.frontmostApplication
    NSApp.activate()
    let response = alert.runModal()
    if NSApp.isActive { priorApp?.activate() }
    return response
  }
}
