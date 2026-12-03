import DeskCore
import SwiftUI
import simd

enum DeskReading: String {
  case offline = "Sensor offline", waiting = "Waiting for samples", quiet = "Desk feels still"
  case vibration = "Vibration detected", tilt = "Mac tilted or turned", impact = "Sudden bump"
  case rising = "Desk is rising", lowering = "Desk is lowering"
  case checking = "Checking a movement", lidMoved = "Display lid moved"

  init(model: Tracker) {
    guard model.online else { self = .offline; return }
    guard let last = model.chart.last else { self = .waiting; return }
    let travel = model.detector.travel
    // A candidate rejected in the last two seconds explains what just happened.
    if let rejection = travel?.lastRejection, last.sample.time - rejection.time < 2 {
      self = rejection.outcome == .lidMoved ? .lidMoved : .tilt
      return
    }
    let recent = model.chart.reversed().prefix { last.sample.time - $0.sample.time <= 0.5 }
    if recent.contains(where: { $0.angle > 7 || ($0.sample.gyro.map(simd_length) ?? 0) > 18 }) { self = .tilt; return }
    if recent.contains(where: { abs($0.vertical) > 0.20 }) { self = .impact; return }
    // The travel detector reports direction during calibration too, when the menu bar preview is off.
    let hint = model.upwardPreview ?? travel?.travelHint.map { $0 == .up }
    if let up = hint { self = up ? .rising : .lowering; return }
    if travel?.checking == true { self = .checking; return }
    let energy = recent.reduce(0.0) { $0 + $1.vibration * $1.vibration } / Double(recent.count)
    self = energy > 0.003 * 0.003 ? .vibration : .quiet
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
    case .checking: return "magnifyingglass"
    case .lidMoved: return "laptopcomputer"
    }
  }
  var tint: Color {
    switch self {
    case .quiet, .rising, .lowering: return Studio.teal
    case .tilt, .impact, .lidMoved: return Studio.apricot
    default: return Studio.violet
    }
  }
}

/// Measured speed and the display angle, when the travel detector provides them.
private func readingDetail(_ m: Tracker) -> String? {
  guard m.online, let travel = m.detector.travel else { return nil }
  var parts: [String] = []
  if let speed = travel.liveSpeed { parts.append(String(format: "%.0f mm/s", abs(speed) * 1000)) }
  if let lid = travel.latestLid { parts.append(String(format: "Lid %.0f°", lid)) }
  return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

struct SensorReadingCard: View {
  @ObservedObject var m: Tracker
  /// Changes force a fresh reading where the tracker is not repainting the panel.
  var tick: Double = 0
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
        if let detail = readingDetail(m) {
          Text(detail).font(.callout.monospacedDigit()).foregroundStyle(Studio.muted)
        }
        if m.awayFromDesk { Text("Reconnect a selected desk device.").font(.callout) }
      }
      Spacer()
      SourceLabel(m: m)
    }.padding(16).deskPaper().animation(reduced ? nil : .easeOut(duration: 0.18), value: reading)
  }
}
