import AppKit
import CryptoKit

struct UpdateInstallationError: LocalizedError {
  let reason: String
  var errorDescription: String? { reason }
}

enum UpdatePackage {
  static let filename = "Codex-Pulse-macOS-universal.pkg"
  static let stagingPrefix = "CodexPulseUpdate."
  static let readyToInstall = Data([1])
  private static let teamID = "Q4R495SQD3"
  private static let bundleID = "local.danielpan.codex-pulse"

  static var installedApp: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Applications/Codex Pulse.app", isDirectory: true)
  }

  static func stagingDirectory(for executable: URL) -> URL? {
    let directory = executable.deletingLastPathComponent().resolvingSymlinksInPath()
    let name = directory.lastPathComponent
    guard directory.deletingLastPathComponent().path == FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path,
          name.hasPrefix(stagingPrefix), UUID(uuidString: String(name.dropFirst(stagingPrefix.count))) != nil
    else { return nil }
    return directory
  }

  static func install(
    in directory: URL, version: String, build: String, checksum: String,
    replacing installedVersion: String, build installedBuild: String,
    beforeInstalling: () throws -> Void
  ) throws {
    let package = directory.appendingPathComponent(filename)
    guard try sha256(of: package) == checksum else {
      throw UpdateInstallationError(reason: "The downloaded installer doesn’t match the release checksum.")
    }

    let assessment = try run("/usr/sbin/spctl", ["--assess", "--type", "install", "--raw", package.path],
                             failure: "macOS could not verify the installer’s notarization.")
    let report = try PropertyListSerialization.propertyList(from: assessment, options: [], format: nil) as? [String: Any]
    let authority = report?["assessment:authority"] as? [String: Any]
    guard report?["assessment:verdict"] as? Bool == true,
          authority?["assessment:authority:source"] as? String == "Notarized Developer ID" else {
      throw UpdateInstallationError(reason: "macOS could not verify the installer’s notarization.")
    }

    let signature = try run("/usr/sbin/pkgutil", ["--check-signature", package.path],
                            failure: "The installer signature could not be verified.")
    let signer = String(decoding: signature, as: UTF8.self).split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .first { $0.hasPrefix("1. Developer ID Installer: ") }
    guard signer?.hasSuffix(" (\(teamID))") == true else {
      throw UpdateInstallationError(reason: "The installer wasn’t signed by the Codex Pulse developer.")
    }

    let domains = try run("/usr/sbin/installer", ["-dominfo", "-pkg", package.path],
                          failure: "The installer’s destination could not be verified.")
    guard String(decoding: domains, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            == "CurrentUserHomeDirectory" else {
      throw UpdateInstallationError(reason: "This package doesn’t support updating Pulse in your home folder.")
    }

    let expanded = directory.appendingPathComponent("expanded", isDirectory: true)
    let payload = directory.appendingPathComponent("payload", isDirectory: true)
    _ = try run("/usr/sbin/pkgutil", ["--expand-full", package.path, expanded.path],
                failure: "The installer contents couldn’t be read.")
    let archive = expanded.appendingPathComponent("Pulse.pkg/Scripts/Pulse.zip")
    _ = try run("/usr/bin/ditto", ["-x", "-k", archive.path, payload.path],
                failure: "The installer doesn’t contain a readable Codex Pulse app.")
    guard bundleMatches(payload.appendingPathComponent("Codex Pulse.app"), version: version, build: build) else {
      throw UpdateInstallationError(reason: "The app inside the installer doesn’t match the advertised version.")
    }

    guard bundleMatches(installedApp, version: installedVersion, build: installedBuild) else {
      throw UpdateInstallationError(reason: "Codex Pulse changed during the download. Check for updates again.")
    }
    try beforeInstalling()
    _ = try run("/usr/sbin/installer", ["-pkg", package.path, "-target", "CurrentUserHomeDirectory"],
                failure: "macOS Installer couldn’t complete the update.")
    guard bundleMatches(installedApp, version: version, build: build) else {
      throw UpdateInstallationError(reason: "The expected Codex Pulse version was not found after installation.")
    }
  }

  static func relaunch() throws {
    _ = try run("/usr/bin/open", ["-g", installedApp.path],
                failure: "Codex Pulse couldn’t reopen. Open it from your Applications folder.")
  }

  private static func bundleMatches(_ url: URL, version: String, build: String) -> Bool {
    guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
          let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            as? [String: Any],
          plist["CFBundleIdentifier"] as? String == bundleID,
          plist["CFBundleShortVersionString"] as? String == version else { return false }
    return build.isEmpty || plist["CFBundleVersion"] as? String == build
  }

  private static func sha256(of file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var digest = SHA256()
    while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
      digest.update(data: chunk)
    }
    return digest.finalize().map { String(format: "%02x", $0) }.joined()
  }

  private static func run(_ executable: String, _ arguments: [String], failure: String) throws -> Data {
    let command = Process()
    let output = Pipe()
    command.executableURL = URL(fileURLWithPath: executable)
    command.arguments = arguments
    command.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C", "LANG": "C"]) { _, value in value }
    command.standardInput = FileHandle.nullDevice
    command.standardOutput = output
    command.standardError = FileHandle.nullDevice
    try command.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    command.waitUntilExit()
    guard command.terminationStatus == 0 else { throw UpdateInstallationError(reason: failure) }
    return data
  }
}
