import AppKit
import Darwin
import DeskCore
import SwiftUI
import UniformTypeIdentifiers

final class BugMotion: ObservableObject {
  @Published private(set) var recording = false
  private(set) var samples: [Sample] = []
  private(set) var source = ""
  private(set) var firstUptime: Double?
  private var deadline = 0.0

  func start(source: String, at uptime: Double) {
    samples = []
    firstUptime = nil
    self.source = source
    deadline = uptime + 30
    recording = true
  }

  func append(_ sample: Sample, uptime: Double) {
    guard recording else { return }
    if uptime < deadline - 30 { return }
    if uptime >= deadline || samples.count >= 12000 ||
        samples.last.map({ sample.time <= $0.time || sample.time - $0.time > 0.20 }) == true {
      stop()
      return
    }
    if samples.isEmpty { firstUptime = uptime }
    samples.append(sample)
  }

  func expire(at uptime: Double) {
    if recording && uptime >= deadline { stop() }
  }

  func stop() {
    if recording { recording = false }
  }

  func clear() {
    stop()
    samples = []
    firstUptime = nil
  }
}

struct BugReport {
  let summary: String
  let motion: [Sample]

  func write(to destination: URL) throws {
    let fm = FileManager.default
    let temporary = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = temporary.appendingPathComponent("report")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: temporary) }
    try summary.write(to: folder.appendingPathComponent("diagnostics.txt"), atomically: true, encoding: .utf8)
    if let first = motion.first {
      let relative = motion.map { sample -> Sample in
        var row = sample
        row.time -= first.time
        return row
      }
      try CSV.save(relative, to: folder.appendingPathComponent("motion.csv"))
    }
    let archive = temporary.appendingPathComponent("report.zip")
    let zip = Process()
    zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    zip.currentDirectoryURL = folder
    zip.arguments = ["-q", "-X", archive.path, "diagnostics.txt"] + (motion.isEmpty ? [] : ["motion.csv"])
    try zip.run()
    zip.waitUntilExit()
    guard zip.terminationStatus == 0 else { throw Failure("Could not create the ZIP file.") }
    try Data(contentsOf: archive).write(to: destination, options: .atomic)
  }
}

extension Tracker {
  func bugReport(at uptime: Double = ProcessInfo.processInfo.systemUptime) -> BugReport {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
    var model = [CChar](repeating: 0, count: 256)
    var size = model.count
    let modelName = sysctlbyname("hw.model", &model, &size, nil, 0) == 0 ? String(cString: model) : "Unknown"
    var lines = [
      "updownup \(version) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
      "Mac model: \(modelName)",
      "Source: \(sourceTitle) · sensor online: \(online) · rate: \(Int(rate.rounded())) Hz",
      "Position: \(positionTitle) · activity: \(activity.rawValue) · tracking paused: \(trackingPaused)",
      "Away from desk: \(awayFromDesk) · calibration: \(profileTitle) · sensitivity: \(settings.sensitivity)",
      "Motion samples: \(bugMotion.samples.count)"
    ]
    if let first = bugMotion.firstUptime {
      lines.append(String(format: "Motion source: %@ · CSV starts at %.2f s relative to export", bugMotion.source, first - uptime))
    }
    lines.append("\nRecent events (seconds relative to export)")
    lines += reportLog.map { String(format: "%.2f s  %@", $0.time - uptime, $0.message) }
    return BugReport(summary: lines.joined(separator: "\n") + "\n", motion: bugMotion.samples)
  }
}

struct BugReportView: View {
  @ObservedObject var tracker: Tracker
  @ObservedObject var motion: BugMotion
  @Environment(\.dismiss) private var dismiss
  @State private var saving = false
  @State private var feedback = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Report a bug").font(.title2.bold())
      Text("Save a ZIP with the app version, sensor status and recent tracking events. For a desk detection issue, record the movement before saving. You can review the ZIP before attaching it to a public issue.")
      Button {
        feedback = ""
        if motion.recording { motion.stop() }
        else { motion.start(source: tracker.sourceTitle, at: ProcessInfo.processInfo.systemUptime) }
      } label: {
        Label(motion.recording ? "Stop recording" : motion.samples.isEmpty ? "Record motion (30 seconds)" : "Record again",
              systemImage: motion.recording ? "stop.circle" : "waveform")
      }.buttonStyle(DeskPill()).disabled(saving || (!tracker.online && !motion.recording))
      Text(motion.recording ? "Recording now. Move your desk once." :
            motion.samples.isEmpty ? "You can save a report without a motion recording." : "\(motion.samples.count) motion samples ready.")
        .font(.callout)
      if !feedback.isEmpty { Text(feedback).font(.callout) }
      Link("Open a GitHub issue ↗", destination: URL(string: "https://github.com/natsl1/updownup/issues/new")!)
      HStack {
        Button("Close") { dismiss() }.buttonStyle(DeskPill(kind: .quiet))
        Spacer()
        Button(saving ? "Saving…" : "Save report…") { save() }.buttonStyle(DeskPill())
      }.disabled(saving)
    }.padding(24).frame(width: 424).foregroundStyle(Studio.ink)
      .background(Studio.butter).environment(\.colorScheme, .light)
      .onDisappear { motion.clear() }
  }

  private func save() {
    motion.stop()
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.zip]
    panel.nameFieldStringValue = "updownup-report.zip"
    guard panel.runModal() == .OK, let destination = panel.url else { return }
    let report = tracker.bugReport()
    saving = true
    Task { @MainActor in
      do {
        try await Task.detached(priority: .userInitiated) { try report.write(to: destination) }.value
        feedback = "Saved. Review the ZIP, then attach it to your GitHub issue."
      } catch { feedback = "Could not save the report. \(error.localizedDescription)" }
      saving = false
    }
  }
}
