import AppKit
import CryptoKit
import DeskCore

struct AppRelease: Equatable {
  let version: String
  let page: URL
  let dmg: URL?
  let checksum: URL?
}

/// Checks GitHub for a newer release and replaces the running app with it.
///
/// The disk image is checked against the release's SHA-256 file, and the app inside must have this
/// app's bundle identifier, the release's version and a valid code signature. The swap happens after
/// updownup quits, then the new copy opens. Calibration and history live in Application Support and
/// stay as they are.
final class AppUpdater: ObservableObject {
  enum Phase: Equatable {
    case idle, checking, upToDate, available, downloading, installing
    case failed(String)
  }
  static let repository = "natsl1/updownup"
  @Published private(set) var phase = Phase.idle
  @Published private(set) var release: AppRelease?
  /// Version of the running bundle, or nil when run outside an app bundle (swift run, tests).
  let currentVersion: String?
  private let bundle: URL
  private let identifier: String?
  /// Called with the version about to be installed right before quitting, and with nil if the
  /// relaunch couldn't start after all.
  var willRelaunch: (String?) -> Void = { _ in }

  init(bundle: Bundle = .main) {
    currentVersion = bundle.infoDictionary?["CFBundleShortVersionString"] as? String
    identifier = bundle.bundleIdentifier
    self.bundle = bundle.bundleURL
  }

  var busy: Bool { phase == .checking || phase == .downloading || phase == .installing }

  /// `checked` runs with the latest release's version after GitHub answered, so a failed check is retried later.
  /// Automatic checks stay quiet about failures and about a version the user skipped.
  func check(userInitiated: Bool, skipping skipped: String?, checked: @escaping (String) -> Void) {
    guard let current = currentVersion, !busy else { return }
    let previous = phase
    phase = .checking
    Task {
      do {
        let latest = try await Self.latestRelease()
        await MainActor.run {
          checked(latest.version)
          if UpdateVersion.isNewer(latest.version, than: current) && latest.version != skipped {
            release = latest
            phase = .available
          } else {
            release = nil
            phase = userInitiated ? .upToDate : .idle
          }
        }
      } catch {
        await MainActor.run {
          phase = userInitiated ? .failed("Couldn't check for updates. " + error.localizedDescription)
            : previous == .available ? .available : .idle
        }
      }
    }
  }

  func dismiss() {
    guard !busy else { return }
    release = nil
    phase = .idle
  }

  func install() {
    guard let release, !busy else { return }
    guard release.dmg != nil else { NSWorkspace.shared.open(release.page); return }
    phase = .downloading
    let target = bundle, identifier = identifier
    Task.detached(priority: .userInitiated) {
      do {
        let staged = try await Self.stage(release, replacing: target, identifier: identifier)
        await MainActor.run {
          self.phase = .installing
          self.willRelaunch(release.version)
          do {
            try Self.relaunch(replacing: target, with: staged)
          } catch {
            self.willRelaunch(nil)
            try? FileManager.default.removeItem(at: staged)
            self.phase = .failed("The update couldn't start. " + error.localizedDescription)
          }
        }
      } catch {
        await MainActor.run { self.phase = .failed(error.localizedDescription) }
      }
    }
  }

  // MARK: GitHub

  private struct Payload: Decodable {
    struct Asset: Decodable {
      let name: String
      let browser_download_url: URL
    }
    let tag_name: String
    let html_url: URL
    let assets: [Asset]
  }

  private static func latestRelease() async throws -> AppRelease {
    var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("updownup", forHTTPHeaderField: "User-Agent")
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.timeoutInterval = 20
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw UpdateError("GitHub answered with status \(status).") }
    let payload = try JSONDecoder().decode(Payload.self, from: data)
    let version = UpdateVersion.parts(payload.tag_name).map(String.init).joined(separator: ".")
    guard !version.isEmpty else { throw UpdateError("The latest release has no version number.") }
    let dmgName = "updownup-\(version).dmg"
    func asset(_ name: String) -> URL? { payload.assets.first { $0.name == name }?.browser_download_url }
    return AppRelease(version: version, page: payload.html_url, dmg: asset(dmgName), checksum: asset(dmgName + ".sha256"))
  }

  // MARK: Install

  struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }

  /// Downloads and checks the release, then copies its app next to the running one.
  private static func stage(_ release: AppRelease, replacing target: URL, identifier: String?) async throws -> URL {
    guard let dmg = release.dmg, let checksum = release.checksum else {
      throw UpdateError("This release has no disk image with a checksum. Download it from the release page.")
    }
    let folder = target.deletingLastPathComponent()
    guard target.pathExtension == "app", !target.path.contains("/AppTranslocation/"),
      FileManager.default.isWritableFile(atPath: folder.path)
    else {
      throw UpdateError("updownup can't replace itself in \(folder.path). Download the update from the release page and drag it into Applications.")
    }
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("updownup-update-" + UUID().uuidString)
    try fm.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }

    let expected = try await download(checksum, to: work.appendingPathComponent("checksum"))
    let wanted = try String(contentsOf: expected, encoding: .utf8)
      .split(whereSeparator: \.isWhitespace).first.map { $0.lowercased() } ?? ""
    let image = try await download(dmg, to: work.appendingPathComponent("update.dmg"))
    let digest = SHA256.hash(data: try Data(contentsOf: image, options: .mappedIfSafe))
      .map { String(format: "%02x", $0) }.joined()
    guard wanted.count == 64, digest == wanted else {
      throw UpdateError("The downloaded update didn't match its checksum, so it wasn't installed.")
    }

    let mount = work.appendingPathComponent("mount")
    try fm.createDirectory(at: mount, withIntermediateDirectories: true)
    try run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-noverify",
                                 "-mountpoint", mount.path, image.path])
    defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
    let source = mount.appendingPathComponent("updownup.app")
    let info = NSDictionary(contentsOf: source.appendingPathComponent("Contents/Info.plist"))
    guard let info, info["CFBundleIdentifier"] as? String == identifier,
      info["CFBundleShortVersionString"] as? String == release.version
    else { throw UpdateError("The disk image doesn't contain updownup \(release.version).") }
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", source.path])

    let staged = folder.appendingPathComponent(".updownup-update.app")
    try? fm.removeItem(at: staged)
    do {
      try run("/usr/bin/ditto", [source.path, staged.path])
      _ = try? run("/usr/bin/xattr", ["-cr", staged.path])
      try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path])
    } catch {
      try? fm.removeItem(at: staged)
      throw error
    }
    return staged
  }

  private static func download(_ url: URL, to destination: URL) async throws -> URL {
    let (file, response) = try await URLSession.shared.download(from: url)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw UpdateError("The download failed with status \(status).") }
    try FileManager.default.moveItem(at: file, to: destination)
    return destination
  }

  /// Quits, then a small shell script swaps the bundles once this process is gone and opens the
  /// new copy. If the swap fails, the old app is put back and opened again.
  private static func relaunch(replacing target: URL, with staged: URL) throws {
    let script = """
      while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
      old="$2"; new="$3"; backup="$(/usr/bin/dirname "$old")/.updownup-previous.app"
      /bin/rm -rf "$backup"
      if /bin/mv "$old" "$backup"; then
        if /bin/mv "$new" "$old"; then /bin/rm -rf "$backup"; else /bin/mv "$backup" "$old"; fi
      fi
      /bin/rm -rf "$new"
      /usr/bin/open "$old"
      """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script, "sh", String(getpid()), target.path, staged.path]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    NSApp.terminate(nil)
  }

  @discardableResult
  private static func run(_ tool: String, _ arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    guard process.terminationStatus == 0 else {
      let name = URL(fileURLWithPath: tool).lastPathComponent
      throw UpdateError("\(name) failed: " + text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return text
  }
}
