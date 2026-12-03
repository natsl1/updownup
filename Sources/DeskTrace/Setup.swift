import DeskCore
import SwiftUI

struct DeskSetup: View {
  @ObservedObject var m: Tracker
  @State private var step = 0
  @State private var devices: [DeskAccessory]
  @State private var previewFlight: DeskFlight?
  @State private var choice: Position?
  @State private var sit: Int
  @State private var stand: Int
  @State private var pause: Bool
  /// Setup always records the desk again, even when a profile is saved. This turns true once
  /// both trips of this setup have been saved, so going back and forth doesn't ask again.
  @State private var recalibrated = false
  @Environment(\.accessibilityReduceMotion) private var reduced

  init(m: Tracker) {
    self.m = m
    _devices = State(initialValue: m.settings.selectedDeskDevices)
    _sit = State(initialValue: m.settings.sitMinutes)
    _stand = State(initialValue: m.settings.standMinutes)
    _pause = State(initialValue: m.settings.pauseIdle)
  }

  /// Automatic detection is part of setup whenever the motion sensor works.
  private var learnsDesk: Bool { m.online || m.calibrating || m.detector.profile != nil }
  /// Step 0 is the welcome screen. Steps 1–3 are counted for the user.
  private let lastStep = 3
  private enum Page { case welcome, devices, position, calibration, rhythm }
  private var page: Page {
    switch step {
    case 0: return .welcome
    case 1: return .devices
    // The guided calibration asks for the current height itself. Without a sensor, ask here.
    case 2: return learnsDesk ? .calibration : .position
    default: return .rhythm
    }
  }
  /// Setup cannot continue past calibration without new trips while the sensor is available.
  private var waitingForProfile: Bool { page == .calibration && m.online && !recalibrated }
  private var waitingForPosition: Bool { page == .position && choice == nil }
  /// Apply the position right away. Calibration later ends at sitting height and updates it again.
  private func choose(_ position: Position) {
    choice = position
    m.correct(position)
  }

  var body: some View {
    VStack(spacing: 0) {
      WindowHeader {
        if page != .welcome {
          Text("Step \(step) of \(lastStep)").font(.subheadline.monospacedDigit()).foregroundStyle(Studio.muted)
        }
        if !m.needsSetup {
          Button("Cancel") {
            // Leaving setup keeps the saved profile. A calibration in progress is discarded.
            if m.calibrating { m.cancelCalibration() }
            m.panel = .today
          }.buttonStyle(DeskPill())
        }
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if page != .welcome && page != .calibration {
            HStack(spacing: 18) {
              Text(page == .devices ? "Recognize your desk" : page == .position ? "Set up desk motion" : "Choose your break rhythm")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .contentTransition(reduced ? .identity : .opacity)
              Spacer()
              MeerkatScene(standing: previewStanding, flight: previewFlight)
                .frame(width: 174).clipShape(RoundedRectangle(cornerRadius: 12))
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
              .background(.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 22))
              .foregroundStyle(Studio.ink)
          }
          Group {
            if page == .welcome {
              WelcomePage()
            } else if page == .devices {
              DeskDevicePicker(connected: m.accessories, selected: $devices).padding(14).deskPaper()
            } else if page == .position {
              VStack(alignment: .leading, spacing: 10) {
                Text("Where is your desk right now?").font(.headline)
                Text("Choose the current height so updownup starts timing the right position.")
                  .font(.callout).foregroundStyle(Studio.muted)
                HStack(spacing: 6) {
                  DeskChoice(title: "Sitting", icon: "chair.fill", tint: Studio.violet, selected: choice == .sitting) { choose(.sitting) }
                  DeskChoice(title: "Standing", icon: "figure.stand", tint: Studio.teal, selected: choice == .standing) { choose(.standing) }
                }
              }.padding(14).deskPaper()
              Label("Sensor unavailable · Manual tracking is ready", systemImage: "hand.tap")
              Text("Choose Sitting or Standing above. You can check the sensor later in Settings → Diagnostics.").font(.callout)
            } else if page == .calibration {
              CalibrationGuide(m: m, finished: recalibrated) { recalibrated = true }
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
        if step > 0 {
          Button {
            if page == .calibration && m.calibrating { m.cancelCalibration() }
            advance(to: step - 1)
          } label: { Label("Back", systemImage: "chevron.left") }
            .buttonStyle(DeskPill(kind: .quiet))
        }
        Spacer()
        Button {
          if step < lastStep { advance(to: step + 1) }
          else { m.completeSetup(position: nil, sit: sit, stand: stand, pauseIdle: pause, devices: devices) }
        } label: {
          HStack(spacing: 14) {
            Text(page == .welcome ? "Get started" : waitingForPosition ? "Choose a position to continue"
                 : waitingForProfile ? "Finish both trips to continue" : step < lastStep ? "Continue" : "Finish setup")
            Image(systemName: step < lastStep ? "arrow.right" : "checkmark").accessibilityHidden(true)
          }
        }.buttonStyle(DeskPill(kind: .primary)).keyboardShortcut(.defaultAction)
          .disabled(waitingForPosition || waitingForProfile || m.calibrating)
      }.padding(.horizontal, 24).padding(.vertical, 12)
        .background(.white.opacity(0.48))
    }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(SkyWash(standing: previewStanding))
      .onChange(of: previewStanding) { _, high in
        previewFlight = DeskFlight(rising: high, began: ProcessInfo.processInfo.systemUptime)
      }
  }
  private var previewStanding: Bool {
    page == .rhythm || choice == .standing || (page == .calibration && m.state.stable == .standing)
  }
  private func advance(to step: Int) {
    withAnimation(reduced ? nil : .easeInOut(duration: 0.2)) { self.step = step }
  }
}
