import DeskCore
import SwiftUI

struct DeskSetup: View {
  @ObservedObject var m: Tracker
  @State private var step = 1
  @State private var devices: [DeskAccessory]
  @State private var calibrate = true
  @State private var previewFlight: DeskFlight?
  @State private var choice: Position?
  @State private var sit: Int
  @State private var stand: Int
  @State private var pause: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced

  init(m: Tracker) {
    self.m = m
    _devices = State(initialValue: m.settings.selectedDeskDevices)
    _sit = State(initialValue: m.settings.sitMinutes)
    _stand = State(initialValue: m.settings.standMinutes)
    _pause = State(initialValue: m.settings.pauseIdle)
  }

  private var startCalibration: Bool { calibrate && m.online && m.detector.profile == nil }

  var body: some View {
    VStack(spacing: 0) {
      WindowHeader {
        Text("Step \(step) of 3").font(.subheadline.monospacedDigit()).foregroundStyle(Studio.muted)
        if !m.needsSetup {
          Button("Cancel") { m.panel = .today }.buttonStyle(DeskPill())
        }
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack(spacing: 18) {
            Text(step == 1 ? "Recognize your desk" : step == 2 ? "Set up desk motion" : "Choose your break rhythm")
              .font(.system(size: 28, weight: .bold, design: .rounded))
              .contentTransition(reduced ? .identity : .opacity)
            Spacer()
            MeerkatScene(standing: previewStanding, flight: previewFlight)
              .frame(width: 174).clipShape(RoundedRectangle(cornerRadius: 12))
          }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 22))
            .foregroundStyle(Studio.ink)
          Group {
            if step == 1 {
              DeskDevicePicker(connected: m.accessories, selected: $devices).padding(14).deskPaper()
            } else if step == 2 {
              VStack(alignment: .leading, spacing: 10) {
                Text("Desk position").font(.headline)
                HStack(spacing: 6) {
                  DeskChoice(title: "Sitting", icon: "chair.fill", tint: Studio.violet, selected: choice == .sitting) { choice = .sitting }
                  DeskChoice(title: "Standing", icon: "figure.stand", tint: Studio.teal, selected: choice == .standing) { choice = .standing }
                  DeskChoice(title: "Leave as is", icon: "minus", tint: Studio.ink, selected: choice == nil) { choice = nil }
                }
              }.padding(14).deskPaper()
              if m.detector.profile == nil && !m.online {
                Label("Sensor unavailable · Manual tracking is ready", systemImage: "hand.tap")
                Text("Choose Sitting or Standing above. You can check the sensor later in Settings → Diagnostics.").font(.callout)
              } else if m.detector.profile == nil {
                Toggle("Set up automatic direction tracking", isOn: $calibrate)
                Text("Leave your Mac on the desk for two round trips. The guide records a rise and a descent twice. You can also track manually and calibrate later in Settings.")
                  .font(.callout).foregroundStyle(Studio.muted)
              } else {
                Label("Your saved desk profile is ready.", systemImage: "checkmark.circle")
              }
            } else {
              BreakRhythm(sitting: $sit, standing: $stand) { sitting, standing in
                sit = sitting
                stand = standing
              }
              Toggle("Pause when the keyboard and mouse are idle", isOn: $pause)
            }
          }.id(step).transition(reduced ? .identity : .opacity.combined(with: .offset(y: 5)))
        }.padding(24)
      }
      HStack(spacing: 10) {
        if step > 1 {
          Button { advance(to: step - 1) } label: { Label("Back", systemImage: "chevron.left") }
            .buttonStyle(DeskPill(kind: .quiet))
        }
        Spacer()
        Button {
          if step < 3 { advance(to: step + 1) }
          else { m.completeSetup(position: choice, sit: sit, stand: stand, pauseIdle: pause, devices: devices, openCalibration: startCalibration) }
        } label: {
          HStack(spacing: 14) {
            Text(step < 3 ? "Continue" : startCalibration ? "Finish & open calibration" : "Finish setup")
            Image(systemName: step < 3 ? "arrow.right" : "checkmark").accessibilityHidden(true)
          }
        }.buttonStyle(DeskPill(kind: .primary)).keyboardShortcut(.defaultAction)
      }.padding(.horizontal, 24).padding(.vertical, 12)
        .background(.white.opacity(0.48))
    }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(SkyWash(standing: previewStanding))
      .onChange(of: previewStanding) { _, high in
        previewFlight = DeskFlight(rising: high, began: ProcessInfo.processInfo.systemUptime)
      }
  }
  private var previewStanding: Bool { step == 3 || choice == .standing }
  private func advance(to step: Int) {
    withAnimation(reduced ? nil : .easeInOut(duration: 0.2)) { self.step = step }
  }
}
