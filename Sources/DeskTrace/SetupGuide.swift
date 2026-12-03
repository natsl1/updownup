import AppKit
import DeskCore
import SwiftUI

// MARK: - Welcome

/// First screen of setup: what updownup does, told by the meerkat riding the desk up and down.
struct WelcomePage: View {
  @State private var standing = false
  @State private var flight: DeskFlight?
  @Environment(\.accessibilityReduceMotion) private var reduced
  private let loop = Timer.publish(every: 3.2, on: .main, in: .common).autoconnect()

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      // Fixed size: a scene that sizes itself from the available width can start a
      // layout loop that AppKit ends by terminating the app.
      MeerkatScene(standing: standing, flight: flight)
        .frame(width: 328, height: 200)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .allowsHitTesting(false)
        .overlay(alignment: .topLeading) {
          Label(standing ? "Standing" : "Sitting", systemImage: standing ? "figure.stand" : "chair.fill")
            .font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5)
            .background(.white.opacity(0.85), in: Capsule()).padding(12)
            .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity)
      VStack(alignment: .leading, spacing: 6) {
        Text("A meerkat for your standing desk")
          .font(.system(size: 30, weight: .bold, design: .rounded))
        Text("updownup notices when your desk goes up or down and keeps time for you.")
          .font(.title3).foregroundStyle(Studio.muted)
      }
      VStack(alignment: .leading, spacing: 12) {
        feature("arrow.up.arrow.down", Studio.teal, "Detects your desk moving",
                "The Mac’s motion sensor feels each rise and descent. No buttons to press.")
        feature("timer", Studio.violet, "Times sitting and standing",
                "Your current session lives in the menu bar, with daily totals in Today.")
        feature("bell.badge", Studio.apricot, "Nudges you to switch",
                "A gentle break reminder when you have sat or stood long enough.")
      }.padding(16).deskPaper()
      Text("Setup takes about two minutes, including one rise and one descent of your desk.")
        .font(.callout).foregroundStyle(Studio.muted)
    }
    .onReceive(loop) { _ in
      guard !reduced else { return }
      standing.toggle()
      flight = DeskFlight(rising: standing, began: ProcessInfo.processInfo.systemUptime)
    }
  }

  private func feature(_ icon: String, _ tint: Color, _ title: String, _ detail: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(tint)
        .frame(width: 38, height: 38).background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.headline)
        Text(detail).font(.callout).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

// MARK: - Guided calibration

/// Step by step: current height → hold still → move → save, twice. Ends with a happy meerkat.
struct CalibrationGuide: View {
  @ObservedObject var m: Tracker
  /// Both trips were saved earlier in this setup.
  var finished = false
  /// Called when a new profile has been saved.
  var onFinished: () -> Void = {}
  enum Stage { case position, still, move, failed, done }
  @State private var stage = Stage.position
  @State private var recordingSince: Double?
  @State private var sawMovement = false
  @State private var stoppedAt: Double?
  @State private var lastSaved: String?
  @State private var reporting = false
  @Environment(\.accessibilityReduceMotion) private var reduced

  /// Seconds the desk must stay still after recording starts, before it may move.
  static let holdBefore = 2.0
  /// Seconds to wait after the desk stops, before saving.
  static let holdAfter = 2.0

  private var standingNow: Bool { m.state.stable == .standing }
  /// Direction of the trip about to be recorded.
  private var rising: Bool { m.calibrating ? m.calDirection == .up : !m.calibrationStartsStanding }
  private var tripNumber: Int { min(2, (m.calibratedRise ? 1 : 0) + (m.calibratedDescent ? 1 : 0) + 1) }
  private var travel: TravelDetector? { m.detector.travel }
  private var moving: Bool { travel?.travelHint != nil || travel?.liveSpeed != nil }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if stage != .position && stage != .done { progress }
      switch stage {
      case .position: positionStep
      case .still: stillStep
      case .move: moveStep
      case .failed: failedStep
      case .done: doneStep
      }
    }
    .animation(reduced ? nil : .easeInOut(duration: 0.25), value: stage)
    .onAppear {
      // A saved profile from before doesn't count: setup always records the desk again.
      if m.calibrating { stage = .still }
      else if finished && m.detector.profile != nil { stage = .done }
      else { stage = .position }
    }
    .sheet(isPresented: $reporting) { CalibrationReportSheet(m: m, worked: stage == .done) }
  }

  // MARK: Steps

  private var progress: some View {
    HStack(spacing: 10) {
      // Each direction is checked off when recorded. The current one follows the desk's height.
      ForEach(m.calibrationStartsUpForDisplay ? [true, false] : [false, true], id: \.self) { up in
        let done = up ? m.calibratedRise : m.calibratedDescent
        let current = !done && up == rising
        HStack(spacing: 6) {
          Image(systemName: done ? "checkmark.circle.fill" : current ? "circle.inset.filled" : "circle")
            .foregroundStyle(done ? Studio.teal : current ? Studio.violet : Studio.muted.opacity(0.5))
          Text(up ? "Rise" : "Descent")
            .font(.subheadline.weight(current ? .semibold : .regular))
        }
      }
      Spacer()
      Text("Trip \(min(tripNumber, 2)) of 2").font(.subheadline.monospacedDigit()).foregroundStyle(Studio.muted)
    }
  }

  private var positionStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Is your desk sitting or standing right now?").font(.system(size: 24, weight: .bold, design: .rounded))
      Text("Calibration starts from where the desk is. You won’t need to move it first.")
        .font(.callout).foregroundStyle(Studio.muted)
      HStack(spacing: 12) {
        heightCard(standing: false)
        heightCard(standing: true)
      }
      if !m.online {
        Label("Waiting for the motion sensor…", systemImage: "sensor").font(.callout).foregroundStyle(Studio.apricot)
      }
    }
  }

  private func heightCard(standing: Bool) -> some View {
    // The animated scene stays outside the button: a TimelineView inside a button's label
    // makes AppKit recompute the window's drag regions every frame until it throws.
    VStack(spacing: 10) {
      // A fixed height keeps the card's size independent of its width.
      MeerkatScene(standing: standing, active: false)
        .frame(width: 230, height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .allowsHitTesting(false)
      Label(standing ? "Standing" : "Sitting", systemImage: standing ? "figure.stand" : "chair.fill")
        .font(.title3.weight(.semibold))
    }.padding(10).frame(maxWidth: .infinity).deskPaper()
      .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
        .strokeBorder(standingNow == standing && m.state.stable.confirmed ? (standing ? Studio.teal : Studio.violet) : .clear, lineWidth: 2)
        .allowsHitTesting(false))
      .overlay {
        Button {
          m.correct(standing ? .standing : .sitting)
          stage = .still
        } label: { Color.clear.contentShape(Rectangle()) }
          .buttonStyle(.plain).disabled(!m.online)
          .accessibilityLabel("My desk is at \(standing ? "standing" : "sitting") height")
      }
  }

  private var stillStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      scene(dancing: nil)
      if let lastSaved {
        Label(lastSaved, systemImage: "checkmark.circle.fill").foregroundStyle(Studio.teal).font(.headline)
      }
      Text("Keep the desk still").font(.system(size: 24, weight: .bold, design: .rounded))
      Text("Leave your Mac where it usually sits and take your hands off the desk. When you press the button, wait for the countdown, then \(rising ? "raise" : "lower") the desk.")
        .foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button {
          if !m.calibrating { m.beginCalibration(mode: .direction) }
          guard m.calibrating else { return }
          m.beginTrip()
          recordingSince = ProcessInfo.processInfo.systemUptime
          sawMovement = false
          stoppedAt = nil
          stage = .move
        } label: { Label("The desk is still", systemImage: "hand.raised.fill") }
          .buttonStyle(DeskPill(kind: .primary)).disabled(!m.online)
        Spacer()
        cancelButton
      }
    }
  }

  private var moveStep: some View {
    TimelineView(.periodic(from: .now, by: 0.1)) { _ in
      let now = ProcessInfo.processInfo.systemUptime
      let elapsed = now - (recordingSince ?? now)
      let holding = elapsed < Self.holdBefore
      let afterStop = stoppedAt.map { now - $0 } ?? 0
      let settled = stoppedAt != nil && afterStop >= Self.holdAfter && !moving
      // Saving is offered once the live reading has confirmed a complete trip in this direction.
      let measured = m.calLiveTrip
      let canSave = settled && measured != nil
      // The movement stopped but the live reading never confirmed it as a trip.
      let unconfirmed = settled && measured == nil
      let stuck = !sawMovement && elapsed > Self.holdBefore + 8
      VStack(alignment: .leading, spacing: 14) {
        scene(dancing: holding ? nil : travel?.travelHint.map { $0 == .up })
          .overlay {
            if holding {
              CountdownRing(remaining: Self.holdBefore - elapsed, total: Self.holdBefore)
            } else if !sawMovement {
              DirectionArrow(up: rising)
            }
          }
        Text(holding ? "Hold still…"
             : canSave ? "Done. Save this trip"
             : unconfirmed ? "That movement wasn’t confirmed"
             : stoppedAt != nil ? "Desk stopped. Wait a moment…"
             : sawMovement ? (rising ? "Rising… keep going to standing height" : "Lowering… keep going to sitting height")
             : rising ? "Now raise the desk to standing height" : "Now lower the desk to sitting height")
          .font(.system(size: 24, weight: .bold, design: .rounded))
          .contentTransition(.opacity)
        Text(holding ? "Recording has started. Don’t move the desk until the countdown ends."
             : canSave ? measured.map { String(format: "%@ measured · %.0f cm at %.0f mm/s.", $0.speed > 0 ? "Rise" : "Descent", abs($0.distance) * 100, abs($0.speed) * 1000) } ?? ""
             : unconfirmed ? (m.calLiveRejection.map { "\($0). " } ?? "The movement faded out without a clear stop. ")
               + "Check the whole recording. If it doesn’t register, you can report it from the next screen."
             : stoppedAt != nil ? String(format: "Saving unlocks in %.0f s.", max(0, Self.holdAfter - afterStop).rounded(.up))
             : sawMovement ? "When the desk stops, leave it still for \(Int(Self.holdAfter)) seconds."
             : stuck ? "No movement yet. If the desk already moved and stopped, you can save anyway."
             : "Use your desk’s button or preset. The meerkat follows as soon as it feels the movement.")
          .foregroundStyle(stuck || unconfirmed ? Studio.apricot : Studio.muted)
        // The tick makes the card re-read the live detector on every timeline update.
        SensorReadingCard(m: m, tick: now)
        HStack {
          Button { save() } label: { Label(unconfirmed ? "Check this trip" : "Save this trip", systemImage: "checkmark") }
            .buttonStyle(DeskPill(kind: canSave || unconfirmed ? .primary : .secondary))
            .disabled(holding || !(canSave || unconfirmed || stuck))
          Spacer()
          cancelButton
        }
      }
      .onChange(of: moving) { _, isMoving in
        if isMoving { sawMovement = true; stoppedAt = nil }
        else if sawMovement { stoppedAt = ProcessInfo.processInfo.systemUptime }
      }
    }
  }

  private var failedStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      scene(dancing: nil)
        .overlay(alignment: .topTrailing) {
          Text("?").font(.system(size: 34, weight: .heavy, design: .rounded)).foregroundStyle(Studio.apricot)
            .frame(width: 58, height: 58).background(.white, in: Circle())
            .overlay(Circle().strokeBorder(Studio.apricot.opacity(0.4), lineWidth: 2))
            .padding(14)
        }
      Text("That trip didn’t register").font(.system(size: 24, weight: .bold, design: .rounded))
      // The raw reason, without the tracker's generic "Retry from … height" suffix.
      Text(m.calibrationAttempts.last?.error ?? "The movement couldn’t be measured.")
        .fixedSize(horizontal: false, vertical: true)
      Text("Keep the Mac directly on the desktop and the lid still. Where is the desk now? The next trip starts from there, so there’s no need to move it back.")
        .font(.callout).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 6) {
        DeskChoice(title: "Sitting", icon: "chair.fill", tint: Studio.violet, selected: false) {
          m.correct(.sitting)
          stage = .still
        }
        DeskChoice(title: "Standing", icon: "figure.stand", tint: Studio.teal, selected: false) {
          m.correct(.standing)
          stage = .still
        }
      }.disabled(!m.online)
      HStack {
        Button { reporting = true } label: { Label("Report this problem…", systemImage: "ladybug") }
          .buttonStyle(DeskPill())
        Spacer()
        cancelButton
      }
    }
  }

  private var doneStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      scene(dancing: true)
        .overlay { Confetti().allowsHitTesting(false) }
      Text("All set! 🎉").font(.system(size: 30, weight: .bold, design: .rounded))
      Text("updownup knows your desk now and tracks it automatically. Raise or lower it whenever you like. The meerkat will follow along.")
        .font(.title3).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
      if let up = m.detector.profile?.travelRange(rising: true), let down = m.detector.profile?.travelRange(rising: false) {
        HStack(spacing: 10) {
          measure("arrow.up", "Rise", up)
          measure("arrow.down", "Descent", down)
        }
      }
      HStack(alignment: .firstTextBaseline) {
        Text("Continue to choose how often to switch.").font(.callout).foregroundStyle(Studio.muted)
        Spacer()
        // Data from desks that work helps tune detection, so it can be shared after a success too.
        Button { reporting = true } label: { Label("Share calibration data…", systemImage: "square.and.arrow.up") }
          .buttonStyle(DeskPill(kind: .quiet))
      }
    }
  }

  // MARK: Pieces

  private func measure(_ icon: String, _ title: String, _ range: TravelDetector.Range) -> some View {
    HStack(spacing: 10) {
      Image(systemName: icon).foregroundStyle(Studio.teal).font(.title3.weight(.semibold))
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(Studio.muted)
        Text(String(format: "%.0f cm · %.0f mm/s", range.distance.upperBound * 100, range.speed.upperBound * 1000))
          .font(.headline.monospacedDigit())
      }
    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).deskPaper()
  }

  private func scene(dancing: Bool?) -> some View {
    // Keep the scene short enough that the instructions and buttons stay in view.
    MeerkatScene(standing: standingNow, active: dancing != nil || stage == .done, upwardPreview: dancing)
      .frame(width: 312, height: 190)
      .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
      .allowsHitTesting(false)
      .frame(maxWidth: .infinity)
  }

  private var cancelButton: some View {
    Button("Start over") {
      m.cancelCalibration()
      lastSaved = nil
      stage = .position
    }.buttonStyle(DeskPill(kind: .quiet))
  }

  private func save() {
    let before = m.calibrationClips.count
    m.finishTrip()
    recordingSince = nil
    if m.detector.profile != nil && !m.calibrating {
      stage = .done
      onFinished()
    } else if m.calibrationClips.count > before {
      if let measure = m.calibrationAttempts.last?.measure {
        lastSaved = String(format: "%@ recorded · %.0f cm at %.0f mm/s", measure.speed > 0 ? "Rise" : "Descent",
                           abs(measure.distance) * 100, abs(measure.speed) * 1000)
      }
      stage = .still
    } else {
      stage = .failed
    }
  }
}

extension Tracker {
  /// Before calibration starts, the first trip direction follows the current height.
  var calibrationStartsUpForDisplay: Bool { calibrating ? calibrationStartsUp : !calibrationStartsStanding }
}

/// Large countdown over the scene while the desk must stay still.
private struct CountdownRing: View {
  let remaining: Double, total: Double
  var body: some View {
    ZStack {
      Circle().fill(.white.opacity(0.9))
      Circle().trim(from: 0, to: max(0, remaining / total))
        .stroke(Studio.violet, style: StrokeStyle(lineWidth: 7, lineCap: .round))
        .rotationEffect(.degrees(-90)).padding(6)
      Text("\(Int(max(0, remaining).rounded(.up)))")
        .font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Studio.ink)
    }.frame(width: 96, height: 96).accessibilityLabel("Hold still")
  }
}

/// Bouncing arrow that shows which way to move the desk.
private struct DirectionArrow: View {
  let up: Bool
  @State private var lifted = false
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    Image(systemName: up ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
      .font(.system(size: 64, weight: .bold)).foregroundStyle(.white, up ? Studio.teal : Studio.violet)
      .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
      .offset(y: reduced ? 0 : (lifted ? (up ? -12 : 12) : 0))
      .onAppear {
        guard !reduced else { return }
        withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { lifted = true }
      }
      .accessibilityLabel(up ? "Raise the desk" : "Lower the desk")
  }
}

/// Pixel confetti in the app’s palette, falling over the scene.
private struct Confetti: View {
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var start = ProcessInfo.processInfo.systemUptime
  private static let colors: [Color] = [Studio.teal, Studio.violet, Color(red: 0.99, green: 0.46, blue: 0.47),
                                        Color(red: 1, green: 0.81, blue: 0.47), Color(red: 0.22, green: 0.73, blue: 0.67)]
  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: reduced)) { _ in
      Canvas { context, size in
        let t = reduced ? 1.2 : ProcessInfo.processInfo.systemUptime - start
        for i in 0..<48 {
          // Deterministic pseudo-random lanes so every piece keeps its own path.
          let seed = Double((i * 7919) % 997) / 997
          let x = size.width * (Double(i) + seed) / 48 + sin(t * 2 + Double(i)) * 8
          let fall = (t * (60 + seed * 70) + seed * size.height).truncatingRemainder(dividingBy: size.height + 20) - 10
          let side = 5 + 4 * seed
          context.fill(Path(CGRect(x: x, y: fall, width: side, height: side)), with: .color(Self.colors[i % Self.colors.count]))
        }
      }
    }.opacity(0.9)
  }
}

// MARK: - Problem report

/// Collects a short description, writes a ZIP with the calibration recordings and opens a
/// prefilled GitHub issue. GitHub doesn’t accept attachments through a link, so the ZIP is
/// shown in Finder to drag into the issue. Used both to report a problem and to share the data
/// of a calibration that worked, which helps tune detection for more desks.
struct CalibrationReportSheet: View {
  @ObservedObject var m: Tracker
  @State private var worked: Bool
  @Environment(\.dismiss) private var dismiss
  @State private var desk = ""
  @State private var motor = "Not sure"
  @State private var placement = "Directly on the desktop"
  @State private var notes = ""
  @State private var feedback = ""
  @State private var working = false
  private static let motors = ["Single motor", "Dual motor", "Not sure"]
  private static let placements = ["Directly on the desktop", "On a laptop stand", "On a mat or pad", "Lid closed, external display"]

  init(m: Tracker, worked: Bool = false) {
    self.m = m
    _worked = State(initialValue: worked)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(worked ? "Share your calibration data" : "Report a calibration problem").font(.title2.bold())
      Text((worked
            ? "Recordings from desks that work help updownup recognize more desks. "
            : "A few details help a lot. ")
           + "The report includes your Mac model, macOS and app version, the result of each trip and the raw motion recordings of this calibration. Nothing is sent until you submit the GitHub issue yourself.")
        .font(.callout).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
      field("How did calibration go?") {
        Picker("How did calibration go?", selection: $worked) {
          Text("It worked").tag(true)
          Text("Something went wrong").tag(false)
        }.labelsHidden().pickerStyle(.segmented)
      }
      field("Desk brand and model") { TextField("e.g. Flexispot E7", text: $desk).textFieldStyle(.roundedBorder) }
      field("Motors") {
        Picker("Motors", selection: $motor) { ForEach(Self.motors, id: \.self) { Text($0) } }
          .labelsHidden().pickerStyle(.segmented)
      }
      field("Where the Mac sits") {
        Picker("Where the Mac sits", selection: $placement) { ForEach(Self.placements, id: \.self) { Text($0) } }
          .labelsHidden()
      }
      field(worked ? "Anything else to note (optional)" : "What happened (optional)") {
        TextEditor(text: $notes).font(.body).frame(height: 70).scrollContentBackground(.hidden)
          .padding(6).background(.white, in: RoundedRectangle(cornerRadius: 8))
      }
      if !feedback.isEmpty { Text(feedback).font(.callout).foregroundStyle(Studio.teal).fixedSize(horizontal: false, vertical: true) }
      HStack {
        Button("Close") { dismiss() }.buttonStyle(DeskPill(kind: .quiet))
        Spacer()
        Button(working ? "Preparing…" : worked ? "Create file and open GitHub" : "Create report and open GitHub") { create() }
          .buttonStyle(DeskPill(kind: .primary)).disabled(working)
      }
    }.padding(24).frame(width: 480).foregroundStyle(Studio.ink)
      .background(Studio.butter).environment(\.colorScheme, .light)
  }

  private func field<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(Studio.muted)
      content()
    }
  }

  private func create() {
    working = true
    let details = CalibrationReportDetails(desk: desk, motor: motor, placement: placement, notes: notes, worked: worked)
    let report = m.calibrationReport(details)
    Task { @MainActor in
      do {
        let zip = try await Task.detached(priority: .userInitiated) { try report.write() }.value
        NSWorkspace.shared.activateFileViewerSelecting([zip])
        NSWorkspace.shared.open(report.issueURL(zipName: zip.lastPathComponent))
        feedback = "Saved \(zip.lastPathComponent) to Downloads. Drag it into the GitHub issue, review the text, then submit."
      } catch { feedback = "Could not create the report. \(error.localizedDescription)" }
      working = false
    }
  }
}

struct CalibrationReportDetails {
  let desk, motor, placement, notes: String
  /// Shared from a calibration that worked, rather than reported as a problem.
  var worked = false
}

struct CalibrationReport {
  var worked = false
  let summary: String
  let issueBody: String
  let recordings: [URL]

  /// Writes the ZIP to Downloads and returns its location.
  func write() throws -> URL {
    let fm = FileManager.default
    let temporary = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = temporary.appendingPathComponent("report")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: temporary) }
    try summary.write(to: folder.appendingPathComponent("diagnostics.txt"), atomically: true, encoding: .utf8)
    var names = ["diagnostics.txt"]
    for url in recordings {
      // Times relative to the first sample. The clock time of day is not needed.
      let samples = try CSV.load(url)
      guard let first = samples.first else { continue }
      let relative = samples.map { s -> Sample in var r = s; r.time -= first.time; return r }
      try CSV.save(relative, to: folder.appendingPathComponent(url.lastPathComponent))
      names.append(url.lastPathComponent)
    }
    let stamp = DateFormatter()
    stamp.dateFormat = "yyyyMMdd-HHmm"
    let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    let destination = downloads.appendingPathComponent("updownup-calibration-\(stamp.string(from: Date())).zip")
    let archive = temporary.appendingPathComponent("report.zip")
    let zip = Process()
    zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    zip.currentDirectoryURL = folder
    zip.arguments = ["-q", "-X", archive.path] + names
    try zip.run()
    zip.waitUntilExit()
    guard zip.terminationStatus == 0 else { throw Failure("Could not create the ZIP file.") }
    try Data(contentsOf: archive).write(to: destination, options: .atomic)
    return destination
  }

  func issueURL(zipName: String) -> URL {
    var components = URLComponents(string: "https://github.com/natsl1/updownup/issues/new")!
    let body = issueBody + "\n\n**Attachment:** please drag `\(zipName)` from Finder into this issue before submitting."
    components.queryItems = [
      URLQueryItem(name: "title", value: worked ? "Calibration data" : "Calibration problem"),
      URLQueryItem(name: "labels", value: "calibration"),
      URLQueryItem(name: "body", value: String(body.prefix(6000))),
    ]
    return components.url!
  }
}

extension Tracker {
  /// Recordings of the calibration in progress, or of the most recent one saved on disk.
  var latestCalibrationRecordings: [URL] {
    let fm = FileManager.default
    func csvs(_ folder: URL) -> [URL] {
      ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "csv" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    let current = csvs(calibrationFolder)
    if !current.isEmpty { return current }
    let runs = (try? fm.contentsOfDirectory(at: recordings.appendingPathComponent("calibration"),
                                            includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    let latest = runs.max {
      let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
      let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
      return a < b
    }
    return latest.map(csvs) ?? []
  }

  func calibrationReport(_ details: CalibrationReportDetails) -> CalibrationReport {
    let base = bugReport().summary
    let files = latestCalibrationRecordings
    var attempts = calibrationAttempts.enumerated().map { i, a -> String in
      let direction = a.direction == .up ? "Rise" : "Descent"
      if let m = a.measure {
        return String(format: "%d. %@ — recorded %.0f cm at %.0f mm/s", i + 1, direction, abs(m.distance) * 100, abs(m.speed) * 1000)
      }
      return "\(i + 1). \(direction) — failed: \(a.error ?? "unknown")"
    }
    if attempts.isEmpty {
      // Opened from Settings after a restart: measure the saved recordings again.
      attempts = files.enumerated().map { i, url -> String in
        let rising = url.lastPathComponent.contains("-UP-")
        let direction = rising ? "Rise" : "Descent"
        do {
          let sig = try CalibrationEngine.travelSignature(try CSV.load(url), rising: rising)
          guard let m = sig.travel else { return "\(i + 1). \(direction) — no measurement" }
          return String(format: "%d. %@ — measures %.0f cm at %.0f mm/s (%@)", i + 1, direction,
                        abs(m.distance) * 100, abs(m.speed) * 1000, url.lastPathComponent)
        } catch {
          return "\(i + 1). \(direction) — fails: \(error.localizedDescription) (\(url.lastPathComponent))"
        }
      }
    }
    let desk = details.desk.trimmingCharacters(in: .whitespacesAndNewlines)
    let notes = details.notes.trimmingCharacters(in: .whitespacesAndNewlines)
    let about = [
      "Desk: \(desk.isEmpty ? "not given" : desk)",
      "Motors: \(details.motor)",
      "Mac placement: \(details.placement)",
    ]
    let headline = base.split(separator: "\n").prefix(2).joined(separator: "\n")
    var body = ["### Setup", headline, about.joined(separator: "\n"), "### Trips", attempts.isEmpty ? "No trips saved." : attempts.joined(separator: "\n")]
    if !notes.isEmpty { body += [details.worked ? "### Notes" : "### What happened", notes] }
    let summary = base + "\n" + about.joined(separator: "\n") + "\nResult: " + (details.worked ? "calibration worked" : "calibration problem")
      + "\n\nCalibration trips\n" + attempts.joined(separator: "\n")
      + (notes.isEmpty ? "" : "\n\nNotes\n" + notes) + "\n"
    body.insert(details.worked ? "Calibration worked. Sharing the data." : "Calibration didn’t work.", at: 0)
    return CalibrationReport(worked: details.worked, summary: summary, issueBody: body.joined(separator: "\n\n"), recordings: files)
  }
}
