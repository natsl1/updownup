import SwiftUI

struct MenuQuickControls: View {
  @ObservedObject var m: Tracker
  let openApp: () -> Void
  let quit: () -> Void
  private var pauseLabel: String { m.trackingPaused ? "Resume tracking" : "Pause tracking" }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        Text(m.menuState).allowsHitTesting(false)
        Spacer(minLength: 4).allowsHitTesting(false)
        if let elapsed = m.displayedElapsed {
          Text(clockText(elapsed, padMinutes: true)).monospacedDigit()
            .accessibilityLabel("Current session " + clockText(elapsed))
            .allowsHitTesting(false)
        }
        Button { m.toggleTracking() } label: {
          Image(systemName: m.trackingPaused ? "play.fill" : "pause.fill")
            .font(.system(size: 12, weight: .semibold))
            .frame(width: 28, height: 28)
            .foregroundStyle(Studio.violet)
            .background(Studio.violet.opacity(0.10), in: Circle())
            .contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel(pauseLabel).help(pauseLabel)
      }.font(.system(size: 22, weight: .semibold, design: .rounded))
      if let reminder = m.menuBreak {
        HStack(spacing: 8) {
          Image(systemName: reminder.position == .standing ? "chair" : "figure.walk")
            .foregroundStyle(Studio.teal).accessibilityHidden(true)
          Text(m.notice).font(.callout).fixedSize(horizontal: false, vertical: true)
          Button("Later") { m.snooze() }.buttonStyle(DeskPill(kind: .quiet))
            .help("Snooze for 10 minutes").accessibilityLabel("Snooze for 10 minutes")
        }.padding(9).background(Studio.paper.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
      }
      PositionChoices(m: m, height: 38)
      Divider().allowsHitTesting(false)
      HStack {
        Button("Open app", action: openApp)
        Spacer().allowsHitTesting(false)
        Button("Quit", action: quit).accessibilityLabel("Quit updownup")
      }.buttonStyle(DeskPill(kind: .quiet))
    }.padding(15).frame(width: 290)
      .foregroundStyle(Studio.ink)
      .background {
        LinearGradient(colors: [Studio.lilac, Studio.peach], startPoint: .topLeading, endPoint: .bottomTrailing)
          .contentShape(Rectangle())
          .onTapGesture(perform: openApp)
          .accessibilityHidden(true)
      }
      .environment(\.colorScheme, .light)
  }
}
