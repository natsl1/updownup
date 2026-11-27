import DeskCore
import SwiftUI
import simd

enum DeskReading: String {
  case offline = "Sensor offline", waiting = "Waiting for samples", quiet = "Desk feels still"
  case vibration = "Vibration detected", tilt = "Mac tilted or turned", impact = "Sudden bump"
  case rising = "Desk is rising", lowering = "Desk is lowering"

  init(model: Tracker) {
    guard model.online else { self = .offline; return }
    guard let last = model.chart.last else { self = .waiting; return }
    let recent = model.chart.reversed().prefix { last.sample.time - $0.sample.time <= 0.5 }
    if recent.contains(where: { $0.angle > 7 || ($0.sample.gyro.map(simd_length) ?? 0) > 18 }) { self = .tilt }
    else if recent.contains(where: { abs($0.vertical) > 0.20 }) { self = .impact }
    else if let up = model.upwardPreview { self = up ? .rising : .lowering }
    else {
      let energy = recent.reduce(0.0) { $0 + $1.vibration * $1.vibration } / Double(recent.count)
      self = energy > 0.003 * 0.003 ? .vibration : .quiet
    }
  }

  var symbol: String {
    switch self {
    case .quiet: return "leaf.fill"
    case .tilt: return "rotate.right"
    case .impact: return "bolt.fill"
    case .rising: return "arrow.up"
    case .lowering: return "arrow.down"
    case .offline, .waiting: return "sensor"
    case .vibration: return "waveform"
    }
  }
  var tint: Color {
    switch self {
    case .quiet, .rising, .lowering: return Studio.teal
    case .tilt, .impact: return Studio.apricot
    default: return Studio.violet
    }
  }
}

struct SensorReadingCard: View {
  @ObservedObject var m: Tracker
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    let reading = DeskReading(model: m)
    HStack(spacing: 14) {
      Image(systemName: reading.symbol).font(.title2.weight(.medium))
        .frame(width: 44, height: 44).foregroundStyle(reading.tint)
        .background(reading.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text("Sensor reading").font(.caption.weight(.semibold)).foregroundStyle(Studio.muted)
        Text(reading.rawValue).font(.system(.title3, design: .rounded, weight: .semibold))
        if m.awayFromDesk { Text("Reconnect a selected desk device.").font(.callout) }
      }
      Spacer()
      SourceLabel(m: m)
    }.padding(16).deskPaper().animation(reduced ? nil : .easeOut(duration: 0.18), value: reading)
  }
}

struct CalibrationView: View {
  @ObservedObject var m: Tracker
  @State private var preparing = false
  @State private var mode = CalibrationMode.direction
  @Environment(\.accessibilityReduceMotion) private var reduced

  private var hasProfile: Bool { m.source == .hardware && m.detector.profile != nil }
  private var ready: Bool { m.source == .hardware && m.online && !m.awayFromDesk }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 13) {
        if m.calibrating {
          trip
        } else if hasProfile && !preparing {
          Label("Saved desk profile", systemImage: "checkmark.seal.fill").foregroundStyle(Studio.teal)
          Text(m.detector.profile?.directionOnly == true ? "Direction tracking is set up" : "Desk presets are calibrated")
            .font(.system(.title2, design: .rounded, weight: .semibold))
          Text("updownup uses your saved recordings to recognize rises and descents.").font(.callout)
          Button("Recalibrate…") {
            mode = m.detector.profile?.directionOnly == true ? .direction : .presets
            preparing = true
          }.buttonStyle(DeskPill())
        } else {
          Label("Before you start", systemImage: "deskclock").foregroundStyle(Studio.violet)
          Text("Start at sitting height").font(.system(.title2, design: .rounded, weight: .semibold))
          HStack {
            DeskChoice(title: "Direction", icon: "arrow.up.arrow.down", tint: Studio.teal, selected: mode == .direction) { mode = .direction }
            DeskChoice(title: "Exact presets", icon: "slider.horizontal.3", tint: Studio.violet, selected: mode == .presets) { mode = .presets }
          }
          Text("Keep your Mac in its usual spot and lower the desk to sitting height.")
          Text(mode == .direction ? "Two round trips teach the app to recognize rises and descents." : "Three round trips teach your desk presets. A fourth checks the result.").font(.callout).foregroundStyle(Studio.muted)
          if hasProfile {
            Text("Tracking pauses during calibration. Your saved profile stays available until the new one passes.")
              .font(.callout).foregroundStyle(Studio.apricot)
          }
          if !ready {
            Text(m.awayFromDesk ? "Reconnect your desk device to start." : "Connect a live motion sensor in Diagnostics to start.")
              .font(.callout)
          }
          HStack {
            action("Desk is at sitting height", icon: "checkmark") {
              m.beginCalibration(mode: mode)
              if m.calibrating { preparing = false }
            }.disabled(!ready)
            if hasProfile { Button("Back") { preparing = false }.buttonStyle(DeskPill()) }
          }
        }
      }.padding(18).frame(maxWidth: .infinity, alignment: .leading).deskPaper()
      if !m.calNote.isEmpty {
        Label(m.calNote, systemImage: "info.circle").font(.callout)
          .padding(12).frame(maxWidth: .infinity, alignment: .leading).deskPaper().textSelection(.enabled)
      }
      SensorReadingCard(m: m)
    }.animation(reduced ? nil : .easeOut(duration: 0.18), value: preparing)
      .animation(reduced ? nil : .easeOut(duration: 0.18), value: m.calibrating)
      .animation(reduced ? nil : .easeOut(duration: 0.18), value: m.calCapture != nil)
      .animation(reduced ? nil : .easeOut(duration: 0.18), value: m.calibrationClips.count)
  }

  @ViewBuilder private var trip: some View {
    let done = m.calibrationClips.count
    let rise = m.calDirection == .up
    let elapsed = (m.calCapture?.last?.time ?? 0) - (m.calCapture?.first?.time ?? 0)
    let recording = m.calCapture != nil
    let title = if !recording {
      rise ? "Record the next rise" : "Record the next descent"
    } else if elapsed < 1 {
      "Hold the desk still"
    } else {
      rise ? "Raise to standing height" : "Lower to sitting height"
    }
    HStack {
      Text(m.calibrationMode == .presets && done >= 6 ? "Checking the profile" : "Learning your desk").font(.headline)
      Spacer()
      Text("Trip \(done + 1) of \(m.calibrationMode.trips)").font(.subheadline.monospacedDigit())
    }
    HStack(spacing: 5) {
      ForEach(0..<m.calibrationMode.trips, id: \.self) { i in
        Capsule().fill(i < done ? Studio.teal : i == done ? Studio.violet : Studio.ink.opacity(0.1)).frame(height: 5)
      }
    }.accessibilityHidden(true)
    Label(title, systemImage: rise ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
      .font(.system(.title2, design: .rounded, weight: .semibold)).foregroundStyle(rise ? Studio.teal : Studio.violet)
    if recording {
      Text(elapsed < 1 ? "Keep the desk still for one second." :
             "Move to \(rise ? "standing" : "sitting") height. When the motor stops, wait one second and save.")
      HStack {
        action("Save this trip", icon: "stop.fill") { m.finishTrip() }.disabled(elapsed < 1)
        Spacer()
        Label("Recording  " + clockText(elapsed), systemImage: "record.circle").font(.subheadline.monospacedDigit()).foregroundStyle(Studio.apricot)
      }
    } else {
      Text("Start recording with the desk still. The next prompt will tell you when to move.")
      action("Start recording", icon: "record.circle") { m.beginTrip() }
    }
    Button("Cancel calibration") { m.cancelCalibration() }.buttonStyle(DeskPill(kind: .quiet))
  }

  private func action(_ title: String, icon: String, run: @escaping () -> Void) -> some View {
    Button(action: run) {
      Label(title, systemImage: icon)
    }.buttonStyle(DeskPill(kind: .primary))
  }
}
