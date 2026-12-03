import DeskCore
import SwiftUI

struct SourceLabel: View {
  @ObservedObject var m: Tracker
  var body: some View {
    Label(
      m.sourceTitle,
      systemImage: m.source == .hardware
        ? "sensor" : m.source == .replay ? "play.circle" : "waveform"
    )
    .font(.caption.weight(.semibold)).foregroundStyle(m.source == .hardware ? Studio.teal : Studio.apricot)
  }
}
struct SessionCard: View {
  @Environment(\.accessibilityReduceMotion) private var reduced
  @ObservedObject var m: Tracker

  var body: some View {
    let art = MeerkatScene(standing: m.state.stable == .standing, flight: m.flight, standingLeg: m.standingLeg, standingStop: m.standingStop,
                           active: !m.trackingPaused && !m.isAway && m.activity == .active, sleeping: m.isAway,
                           settling: m.settling, restTick: m.restTick, wakeFrame: m.wakeFrame,
                           interruptedSettle: m.interruptedSettle, wakeBegan: m.wakeBegan, upwardPreview: m.upwardPreview)
    HStack(spacing: 0) {
      readout.padding(20).frame(maxWidth: .infinity, alignment: .leading)
      art.frame(maxWidth: 310)
    }.foregroundStyle(Studio.ink)
      .background(Studio.paper.opacity(0.85))
      .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.7)))
  }

  private var readout: some View {
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        if let rising = m.upwardPreview {
          Image(systemName: rising ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
            .foregroundStyle(rising ? Studio.teal : Studio.violet)
        }
        Text(m.displayedPosition == .unknown ? "Position unknown" : m.positionTitle)
      }.contentTransition(reduced ? .identity : .opacity)
        .animation(reduced ? nil : .easeOut(duration: 0.2), value: m.displayedPosition)
        .font(.system(size: 22, weight: .semibold, design: .rounded))
      if let elapsed = m.displayedElapsed {
        Text(clockText(elapsed))
          .font(.system(size: 45, weight: .bold, design: .rounded)).monospacedDigit()
        if m.settings.notifications && m.state.stable.confirmed {
          let total = max(1, elapsed + m.remaining)
          let fraction = min(1, max(0, elapsed / total))
          GeometryReader { bounds in
            ZStack(alignment: .leading) {
              Capsule().fill(Studio.ink.opacity(0.09))
              Capsule().fill(m.state.stable == .standing ? Studio.teal : Studio.violet)
                .frame(width: bounds.size.width * fraction)
            }
          }.frame(maxWidth: 180).frame(height: 5).padding(.vertical, 5).accessibilityHidden(true)
        }
      }
      if m.trackingPaused {
        Button("Resume tracking") { m.toggleTracking() }.buttonStyle(DeskPill())
      } else if m.awayFromDesk {
        Label("Paused · Away from desk", systemImage: "pause.fill")
      } else if m.pausedForInput {
        Label("Away · No recent input", systemImage: "pause.fill")
      } else if m.activity == .locked || m.activity == .sleeping {
        Label("Paused · " + m.activity.rawValue, systemImage: "pause.fill")
      } else if m.settings.notifications && m.displayedElapsed != nil {
        Text("Next reminder in " + clockText(m.remaining)).monospacedDigit()
      }
    }.font(.subheadline)
  }
}

struct PositionPicker: View {
  @ObservedObject var m: Tracker
  @Environment(\.accessibilityReduceMotion) private var reduced

  private var trackingLabel: String {
    if m.trackingPaused { return "Tracking paused" }
    if m.source != .hardware { return m.sourceTitle }
    if m.awayFromDesk { return "Away from desk" }
    if !m.online { return "Manual tracking" }
    if m.calibrating { return "Calibrating desk" }
    return m.detector.profile == nil ? "Manual tracking" : "Tracking automatically"
  }

  private var instruction: String {
    if m.trackingPaused { return "Resume tracking to set your desk position." }
    if m.awayFromDesk { return "Reconnect your desk accessory to start a fresh timer." }
    if m.calibrating { return "Return to calibration to finish recording your desk." }
    if m.source == .hardware && !m.online { return "Waiting for sensor data. Choose your position below to track manually." }
    return "To set your desk position manually, choose below."
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      Label(trackingLabel, systemImage: "sensor").font(.subheadline.weight(.semibold))
      Text(instruction)
        .font(.subheadline).foregroundStyle(Studio.muted)
      PositionChoices(m: m, height: 54)
      if m.calibrating { Button("Return to calibration") { m.panel = .setup }.buttonStyle(DeskPill()) }
    }.padding(14).deskPaper()
  }
}

struct PositionChoices: View {
  @ObservedObject var m: Tracker
  let height: CGFloat

  var body: some View {
    HStack(spacing: 6) {
      ForEach([Position.sitting, .standing], id: \.self) { position in
        DeskChoice(title: position.rawValue, icon: position == .standing ? "figure.stand" : "chair.fill",
                   tint: position == .standing ? Studio.teal : Studio.violet,
                   selected: m.state.stable == position, height: height) {
          if m.state.stable != position { m.correct(position) }
        }.disabled(!m.canSetPosition).accessibilityLabel("Set desk position to " + position.rawValue)
      }
    }
  }
}

struct Console: View {
  @ObservedObject var m: Tracker
  @State private var day = Date()
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    Group {
      if m.panel == .setup {
        DeskSetup(m: m)
      } else {
        VStack(spacing: 0) {
          WindowHeader {
            DeskNavigation(panel: $m.panel).fixedSize(horizontal: true, vertical: false)
          }
          ScrollView {
            VStack(alignment: .leading, spacing: 18) {
              if m.panel == .diagnostics {
                Button { m.panel = .settings } label: { Label("Settings", systemImage: "chevron.left") }
                  .buttonStyle(DeskPill(kind: .quiet)).accessibilityLabel("Back to Settings")
              }
              HStack(alignment: .firstTextBaseline) {
                Text(m.panel.rawValue).font(.system(size: 34, weight: .semibold, design: .serif))
                Spacer()
                if m.panel == .today {
                  Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .font(.subheadline.weight(.medium)).foregroundStyle(Studio.violet)
                }
              }
              switch m.panel {
              case .today:
                SessionCard(m: m)
                if m.updater.release != nil {
                  UpdateStatus(m: m, updater: m.updater, compact: true).padding(14).deskPaper()
                }
                if !m.notice.isEmpty { Text(m.notice).font(.callout) }
                PositionPicker(m: m)
                Text("Daily totals").font(.headline)
                DayMetrics(day: m.state.summary(on: Date()))
                if m.detector.profile == nil && m.source == .hardware {
                  Button("Set up automatic detection") { m.panel = .setup }.buttonStyle(DeskPill())
                }
              case .diagnostics: diagnostics
              case .history: DeskHistory(summary: m.state.summary(on: day), day: $day)
              case .settings: DeskPreferences(m: m)
              case .setup: EmptyView()
              }
              if !m.note.isEmpty { Text(m.note).font(.callout).textSelection(.enabled) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
          }.clipped().id(m.panel).transition(reduced ? .identity : .opacity.combined(with: .offset(y: 4)))
        }
      }
    }.foregroundStyle(Studio.ink).frame(minWidth: 560, minHeight: 500)
      .background(SkyWash(standing: m.state.stable == .standing))
      .ignoresSafeArea(.container, edges: .top)
      .environment(\.colorScheme, .light)
      .toggleStyle(DeskSwitch())
  }
  @ViewBuilder var diagnostics: some View {
    SensorReadingCard(m: m)
    HStack {
      DeskMenu(title: "Data source", items: [
        DeskMenuItem(title: "Connect live hardware", icon: "sensor", selected: m.source == .hardware) { m.live() },
        DeskMenuItem(title: "Open recorded CSV…", icon: "folder", selected: m.source == .replay) { m.replay() },
        DeskMenuItem(title: "Run synthetic demo", icon: "waveform", selected: m.source == .synthetic) { m.demo() }
      ]) { Label("Data source", systemImage: "chevron.up.chevron.down") }
      if m.detector.profile?.directionOnly == true { Text(m.profileTitle).font(.caption) }
      Spacer()
      Circle().fill(m.online ? Studio.teal : Studio.muted).frame(width: 7, height: 7)
      Text(m.online ? String(format: "%.1f Hz", m.rate) : "Offline").monospacedDigit()
    }
    if !m.online {
      Text(m.status).font(.caption).foregroundStyle(Studio.muted).textSelection(.enabled)
    }
    if m.online, let f = m.chart.last {
      VStack(alignment: .leading, spacing: 5) {
        Text(String(format: "Acceleration  X %+.3f   Y %+.3f   Z %+.3f g", f.sample.accel.x, f.sample.accel.y, f.sample.accel.z))
        if let g = f.sample.gyro {
          Text(String(format: "Rotation  X %+.2f   Y %+.2f   Z %+.2f °/s", g.x, g.y, g.z))
        } else { Text("Gyroscope unavailable") }
      }.font(.caption.monospacedDigit()).foregroundStyle(Studio.muted)
    }
    if let rise = m.averageTravel(rising: true), let descent = m.averageTravel(rising: false) {
      Text(String(format: "Average travel · rise %.1f s · descent %.1f s", rise, descent))
        .font(.caption.monospacedDigit()).foregroundStyle(Studio.muted)
    }
    if let p = m.detector.profile, p.up.count > 1, p.down.count > 1 {
      Text(String(format: "Training similarity · rise %.0f%% · descent %.0f%%",
                  100 * p.score(p.up[0], against: Array(p.up.dropFirst())),
                  100 * p.score(p.down[0], against: Array(p.down.dropFirst()))))
        .font(.caption).foregroundStyle(Studio.muted)
    }
    Divider()
    HStack {
      Text("Recording").font(.headline)
      Spacer()
      Button("Show files") {
        try? FileManager.default.createDirectory(
          at: m.recordings, withIntermediateDirectories: true)
        NSWorkspace.shared.open(m.recordings)
      }.buttonStyle(DeskPill())
    }
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        let scenarios = ["Full rise", "Full descent", "Normal input", "Bump or lean", "Reposition laptop",
                         "Small adjustment", "Interrupted trip"]
        DeskMenu(title: "Scenario · " + m.scenario, items: scenarios.map { name in
          DeskMenuItem(title: name, selected: name == m.scenario) {
            if name != m.scenario {
              m.scenario = name
              m.label = name == "Full rise" ? .up : name == "Full descent" ? .down : .other
            }
          }
        }) { Label("Scenario · " + m.scenario, systemImage: "chevron.up.chevron.down") }
          .disabled(m.raw != nil)
        DeskMenu(title: "Label · " + m.label.rawValue, items: DeskCore.Label.allCases.map { label in
          DeskMenuItem(title: label.rawValue, selected: label == m.label) { m.label = label }
        }) { Label("Label · " + m.label.rawValue, systemImage: "tag") }
          .disabled(m.raw != nil)
      }
      Button {
        if m.raw == nil { m.record() } else { m.finishRecording() }
      } label: {
        Label(m.raw == nil ? "Record CSV" : "Save CSV", systemImage: m.raw == nil ? "record.circle" : "stop.fill")
      }.buttonStyle(DeskPill(kind: .primary)).disabled(!m.online && m.raw == nil)
    }
    if m.source == .hardware && m.detector.profile?.wellFormed == true && !m.calibrating {
      Toggle("Collect held-out evaluation trial", isOn: $m.evaluationMode).disabled(m.raw != nil)
    }
    if let raw = m.raw {
      HStack {
        Text("\(raw.count) samples captured").monospacedDigit().font(.caption)
        if m.trialDirectory != nil && (m.recordingLabel == .up || m.recordingLabel == .down) {
          Button(m.markedStart == nil ? "Mark motor start" : "Mark motor stop") { m.markMotor() }
            .buttonStyle(DeskPill()).disabled(raw.isEmpty || m.markedStop != nil)
        }
      }
    }
    Text("Detected events").font(.headline)
    if m.events.isEmpty { Text("Waiting for a complete motion event.").foregroundStyle(Studio.muted) }
    ForEach(m.events.prefix(8)) { e in
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(e.type.rawValue).font(.caption.weight(.semibold))
          Spacer()
          if let start = m.replayStart, m.source == .replay {
            Text("+" + clockText(e.start - start))
          } else {
            Text(Date(timeIntervalSince1970: e.start), style: .time)
          }
          Text(String(format: "%.1f s · %.0f%%", e.features.duration, 100 * e.confidence))
        }.font(.caption).monospacedDigit()
        VStack(alignment: .leading, spacing: 4) {
          Text(e.reason)
          Text(
            String(
              format: "Start %+.4f g  ·  brake %+.4f g  ·  RMS %.4f g", e.features.onset,
              e.features.braking, e.features.rms))
          Text(
            String(
              format: "Peak tilt %.1f°  ·  gyro %.1f°/s  ·  dominant %.0f Hz", e.features.peakAngle,
              e.features.peakGyro, e.features.frequency))
        }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
      }.padding(12).deskPaper()
    }
  }
}
