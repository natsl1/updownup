import ServiceManagement
import DeskCore
import SwiftUI

/// Version and build from the app bundle, or "Development build" when run outside one.
var appVersion: String {
  let info = Bundle.main.infoDictionary
  guard let version = info?["CFBundleShortVersionString"] as? String else { return "Development build" }
  let build = info?["CFBundleVersion"] as? String
  return "Version \(version)" + (build.map { " (\($0))" } ?? "")
}

struct DeskPreferences: View {
  @ObservedObject var m: Tracker
  @State private var reportingBug = false
  @State private var reportingCalibration = false
  @GestureState private var preview: Int?
  private var sensitivity: Binding<Int> {
    Binding(get: { Int((m.settings.sensitivity * 20).rounded()) },
            set: { m.settings.sensitivity = Double($0) / 20 })
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 12) {
        Toggle(isOn: $m.settings.notifications) {
          Text("Break reminders").font(.headline)
        }.accessibilityLabel("Automatic break reminders")
        if !m.notice.isEmpty { Text(m.notice).font(.callout).foregroundStyle(Studio.muted) }
        BreakRhythm(sitting: $m.settings.sitMinutes, standing: $m.settings.standMinutes) { sitting, standing in
          var settings = m.settings
          settings.sitMinutes = sitting
          settings.standMinutes = standing
          m.settings = settings
        }
        Divider()
        HStack {
          Text("Preview").foregroundStyle(Studio.muted)
          Button { m.previewBreak(after: .sitting) } label: {
            Label("Stand break", systemImage: "arrow.up")
          }.accessibilityLabel("Preview Stand break")
          Button { m.previewBreak(after: .standing) } label: {
            Label("Sit break", systemImage: "arrow.down")
          }.accessibilityLabel("Preview Sit break")
          Spacer(minLength: 4)
          if m.settings.notifications {
            Button { m.snooze() } label: { Label("Snooze 10 min", systemImage: "moon.zzz") }
          }
        }.buttonStyle(DeskPill(kind: .quiet))
      }.padding(16).deskPaper()

      VStack(alignment: .leading, spacing: 12) {
        Text("Activity").font(.headline)
        Toggle(isOn: $m.settings.pauseIdle) { Label("Pause when keyboard and mouse are idle", systemImage: "keyboard") }
        MinuteControl(title: "Idle timeout", icon: "moon.zzz", tint: Studio.apricot, value: $m.settings.idleMinutes, range: 1...60)
          .disabled(!m.settings.pauseIdle).opacity(m.settings.pauseIdle ? 1 : 0.5)
        Divider()
        Toggle(isOn: Binding(get: { SMAppService.mainApp.status == .enabled }, set: m.setLogin)) {
          Label("Start updownup at login", systemImage: "power")
        }
        if !m.loginStatus.isEmpty { Text(m.loginStatus).font(.caption).foregroundStyle(Studio.muted) }
      }.padding(16).deskPaper()

      VStack(alignment: .leading, spacing: 14) {
        Text("Desk detection").font(.headline)
        DeskDevicePicker(connected: m.accessories, selected: Binding(
          get: { m.settings.selectedDeskDevices }, set: m.selectDeskDevices))
      }.padding(16).deskPaper()

      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Label("Sensor sensitivity", systemImage: "slider.horizontal.3").font(.headline)
          Spacer()
          Text(String(format: "%.2f×", Double(preview ?? sensitivity.wrappedValue) / 20))
            .font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
            .foregroundStyle(Studio.violet)
        }
        Text("Increase to pick up gentler motion. Lower it if small bumps trigger detection.").font(.callout)
        DeskScale(value: sensitivity, range: 13...30, preview: $preview, tint: Studio.violet,
                  label: "Sensor sensitivity", format: { String(format: "%.2f×", Double($0) / 20) }, unitsPerValue: 20)
        HStack {
          Text("Less sensitive")
          Spacer()
          Button("Reset to 1.00×") { m.settings.sensitivity = 1.0 }
            .buttonStyle(DeskPill()).disabled(abs(m.settings.sensitivity - 1) < 0.001)
          Spacer()
          Text("More sensitive")
        }.font(.caption).foregroundStyle(Studio.muted)
      }.padding(16).deskPaper()

      UpdateSettings(m: m, updater: m.updater)

      VStack(alignment: .leading, spacing: 12) {
        Text("Setup & diagnostics").font(.headline)
        HStack(spacing: 10) {
          Button("Setup assistant") { m.panel = .setup }.disabled(m.source != .hardware)
          Button("Diagnostics") { m.panel = .diagnostics }
          Button("Report a bug…") { reportingBug = true }
          Button("Send calibration data…") { reportingCalibration = true }
        }.buttonStyle(DeskPill())
      }.frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).deskPaper()

      Link(destination: URL(string: "https://buymeacoffee.com/updownup")!) {
        HStack(spacing: 14) {
          Text("🍪").font(.title).frame(width: 46, height: 46)
            .background(.white.opacity(0.75), in: Circle()).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 4) {
            Text("Buy the meerkat a snack").font(.headline).foregroundStyle(Studio.ink)
            Text("Thanks for keeping the meerkat company! Your support helps me keep building updownup.")
              .font(.callout).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 4)
          Image(systemName: "arrow.up.right").foregroundStyle(Studio.apricot).accessibilityHidden(true)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
          .background(LinearGradient(colors: [Studio.butter, Studio.peach], startPoint: .leading, endPoint: .trailing),
                      in: RoundedRectangle(cornerRadius: 17, style: .continuous))
          .contentShape(RoundedRectangle(cornerRadius: 17))
      }.buttonStyle(.plain).help("Buy Me a Coffee")

      HStack {
        Button { NSApp.terminate(nil) } label: { Label("Quit updownup", systemImage: "power") }
          .buttonStyle(DeskPill(kind: .quiet))
        Spacer()
        Text(appVersion).font(.caption.monospacedDigit()).foregroundStyle(Studio.muted)
          .textSelection(.enabled).accessibilityLabel("App version " + appVersion)
      }
    }.sheet(isPresented: $reportingBug) { BugReportView(tracker: m, motion: m.bugMotion) }
      .sheet(isPresented: $reportingCalibration) { CalibrationReportSheet(m: m, worked: m.detector.profile != nil) }
  }
}

/// Settings card: how often to check GitHub, a manual check, and the install button.
struct UpdateSettings: View {
  @ObservedObject var m: Tracker
  @ObservedObject var updater: AppUpdater

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("Updates", systemImage: "arrow.down.circle").font(.headline)
        Spacer()
        Button("Check now") { m.checkForUpdates() }
          .buttonStyle(DeskPill()).disabled(updater.busy || updater.currentVersion == nil)
      }
      Picker("Check for updates", selection: $m.settings.updateFrequency) {
        ForEach(UpdateFrequency.allCases) { Text($0.title).tag($0) }
      }.pickerStyle(.menu).fixedSize()
      UpdateStatus(m: m, updater: updater)
    }.frame(maxWidth: .infinity, alignment: .leading).padding(16).deskPaper()
  }
}

/// Current update state with its actions. Also shown on Today when an update is waiting.
struct UpdateStatus: View {
  @ObservedObject var m: Tracker
  @ObservedObject var updater: AppUpdater
  var compact = false

  var body: some View {
    switch updater.phase {
    case .available, .downloading, .installing:
      if let release = updater.release {
        VStack(alignment: .leading, spacing: 8) {
          Label("updownup \(release.version) is available", systemImage: "sparkles").font(.callout.weight(.semibold))
          HStack(spacing: 8) {
            if updater.phase == .available {
              Button(release.dmg == nil ? "Download" : "Install and restart") { updater.install() }
                .buttonStyle(DeskPill(kind: .primary))
              Button("What's new") { NSWorkspace.shared.open(release.page) }.buttonStyle(DeskPill())
              if !compact { Button("Skip this version") { m.skipUpdate() }.buttonStyle(DeskPill(kind: .quiet)) }
            } else {
              ProgressView().controlSize(.small)
              Text(updater.phase == .downloading ? "Downloading and checking the update…" : "Restarting…")
                .font(.callout).foregroundStyle(Studio.muted)
            }
          }
          if !compact && updater.phase == .available {
            Text("Calibration, settings and history stay as they are.").font(.caption).foregroundStyle(Studio.muted)
          }
        }
      }
    case .checking:
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("Checking GitHub…").font(.callout).foregroundStyle(Studio.muted)
      }
    case .failed(let message):
      if !compact || updater.release != nil {
        VStack(alignment: .leading, spacing: 8) {
          Label(message, systemImage: "exclamationmark.triangle").font(.callout).fixedSize(horizontal: false, vertical: true)
          if let release = updater.release {
            HStack(spacing: 8) {
              Button("Try again") { updater.install() }.buttonStyle(DeskPill())
              Button("Open release page") { NSWorkspace.shared.open(release.page) }.buttonStyle(DeskPill())
            }
          }
        }
      }
    case .upToDate, .idle:
      if !compact { Text(idleText).font(.callout).foregroundStyle(Studio.muted) }
    }
  }

  private var idleText: String {
    guard updater.currentVersion != nil else { return "Updates are checked only in the installed app." }
    let checked = m.settings.lastUpdateCheck.map {
      "Last checked " + $0.formatted(.relative(presentation: .named)) + "."
    } ?? "Not checked yet."
    return updater.phase == .upToDate ? "You're up to date. " + checked : checked
  }
}
