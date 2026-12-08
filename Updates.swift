import AppKit

struct PulseUpdate {
  let version: String
  let build: Int?
  let downloadURL: URL

  var displayVersion: String {
    build.map { "\(version) (\($0))" } ?? version
  }
}

enum ReleaseUpdates {
  private static let latestRelease = URL(string: "https://api.github.com/repos/ai-freer/codex-pulse/releases/latest")!
  private static let downloads = URL(string: "https://github.com/ai-freer/codex-pulse/releases/download/")!
  private static let packageName = "Codex-Pulse-macOS-universal.pkg"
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
    guard assets.contains(where: { $0.name == manifestName }) else {
      // Older releases provide a version tag and a signed installer.
      return latest > installed ? PulseUpdate(version: version, build: nil, downloadURL: packageURL) : nil
    }
    let manifest = try decoder.decode(
      Manifest.self, from: await data(at: releaseDownloads.appendingPathComponent(manifestName), session: session))
    guard manifest.version == version, manifest.build > 0, manifest.sha256.count == 64,
          package.digest == "sha256:\(manifest.sha256)"
    else { throw CheckError.invalidRelease }
    guard latest > installed || manifest.build > installedBuild else { return nil }
    return PulseUpdate(version: version, build: manifest.build, downloadURL: packageURL)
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
    guard let update = pendingUpdate, NSApp.modalWindow == nil,
          NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.openai.codex" else { return }
    showUpdate(update)
  }

  private func showUpdate(_ update: PulseUpdate) {
    pendingUpdate = nil
    prefs.set(update.displayVersion, forKey: lastPromptKey)
    let alert = NSAlert()
    alert.messageText = "Codex Pulse \(update.displayVersion) is available"
    alert.informativeText = "Download the macOS installer, then open it to upgrade."
    alert.addButton(withTitle: "Download Update")
    alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
    if run(alert) == .alertFirstButtonReturn {
      NSWorkspace.shared.open(update.downloadURL)
    }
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
