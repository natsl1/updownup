import AppKit
import DeskCore
import XCTest
@testable import DeskTrace

final class StandBreakVisualTests: XCTestCase {
  @MainActor func testStridePhaseThroughStretchAndClockReturn() throws {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    defer { NSStatusBar.system.removeStatusItem(item) }
    let button = try XCTUnwrap(item.button)
    let view = MenuSpriteView(button: button)
    let sprite = try XCTUnwrap(view.layer?.sublayers?.first)
    let low = FlightPose(height: 0)
    let reminder = Tracker.MenuBreak(position: .sitting, message: "Stand up", at: 10)
    func update(at time: Double) {
      let reach = MenuBreakCue(reminder, at: time)?.stretch ?? 0
      view.update(pose: low, still: false, time: time, stretch: reach)
    }
    update(at: 9.83)
    update(at: 10.43)
    let reach = try XCTUnwrap(MenuBreakCue(reminder, at: 10.43)).stretch
    XCTAssertEqual(Meerkat.MenuFrame(pose: low, tick: 52, stretch: reach).movement, .walk(4))
    update(at: 11.83)
    let resumed = try XCTUnwrap(sprite.animation(forKey: "gait"))
    XCTAssertEqual(resumed.timeOffset, 11.83.truncatingRemainder(dividingBy: resumed.duration), accuracy: 0.001)
    update(at: 22.03)
    XCTAssertEqual(sprite.animation(forKey: "gait")?.timeOffset, resumed.timeOffset)
  }
}

extension StandBreakVisualTests {
  func testReminderContrastInBothAppearances() throws {
    func luminance(_ color: NSColor) throws -> Double {
      let rgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
      func linear(_ component: CGFloat) -> Double {
        component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }
    for name in [NSAppearance.Name.aqua, .darkAqua] {
      let appearance = try XCTUnwrap(NSAppearance(named: name))
      appearance.performAsCurrentDrawingAppearance {
        for (ink, fill) in [(MenuBreakColors.badgeText, MenuBreakColors.badge), (MenuBreakColors.text, MenuBreakColors.surface)] {
          do {
            let a = try luminance(ink), b = try luminance(fill)
            XCTAssertGreaterThan((max(a, b) + 0.05) / (min(a, b) + 0.05), 7)
          } catch { XCTFail("Could not resolve the reminder colors for \(name)") }
        }
      }
    }
  }

  @MainActor func testSpriteStaysAnchoredWhenClockIsReplacedByReminder() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let app = AppDelegate()
    app.model = Tracker(directory: dir, testing: true)
    app.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    defer { NSStatusBar.system.removeStatusItem(app.item) }
    let button = try XCTUnwrap(app.item.button)
    button.imagePosition = .imageLeading
    let view = MenuSpriteView(button: button)
    let sprite = try XCTUnwrap(view.layer?.sublayers?.first)
    app.model.correct(.sitting)
    func spriteX(_ time: Double) -> CGFloat {
      app.refresh(at: time)
      button.window?.layoutIfNeeded()
      view.layout()
      return sprite.position.x
    }
    let normalX = spriteX(100)
    app.model.previewBreak(after: .sitting, at: 101)
    XCTAssertEqual(spriteX(102), normalX, accuracy: 0.5)
    XCTAssertEqual(spriteX(113), normalX, accuracy: 0.5)
  }
}

extension StandBreakVisualTests {
  @MainActor func testSitPreviewShowsBubbleAndTurningRemindersOffDismissesIt() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let tracker = Tracker(directory: dir, testing: true)
    tracker.correct(.standing)
    let app = AppDelegate()
    app.model = tracker
    app.item = NSStatusBar.system.statusItem(withLength: 170)
    defer { NSStatusBar.system.removeStatusItem(app.item) }
    let button = try XCTUnwrap(app.item.button)
    let presentation = MenuBreakPresentation(button: button)
    defer { presentation.dismissBubble(); tracker.onTick = nil }
    let prior = Set(NSApp.windows.map(ObjectIdentifier.init))
    tracker.onTick = {
      app.refresh(at: 101)
      presentation.update(MenuBreakCue(tracker.visibleMenuBreak(at: 101), at: 101), button: button, reduced: true, controlsOpen: false)
    }
    let elapsed = tracker.state.elapsed, remaining = tracker.remaining
    tracker.previewBreak(after: .standing, at: 100)
    XCTAssertTrue(button.title.contains("Sit break"))
    let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? NSPanel }.first { $0.isVisible && !prior.contains(ObjectIdentifier($0)) })
    XCTAssertEqual(panel.contentView?.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.first, "Take a seat when you’re ready")
    tracker.settings.notifications = false
    XCTAssertFalse(panel.isVisible)
    XCTAssertNil(tracker.visibleMenuBreak(at: 101))
    XCTAssertEqual(tracker.state.elapsed, elapsed)
    XCTAssertEqual(tracker.remaining, remaining)
    XCTAssertFalse(Tracker(directory: dir, testing: true).settings.notifications)
  }

  func testNewIdleDefaultStartsAwayAtTwoMinutesAndKeepsSavedTimeouts() {
    let timeout = Preferences().idleMinutes
    XCTAssertEqual(timeout, 2)
    XCTAssertEqual(ActivityMonitor.state(idleSeconds: 119.9, threshold: timeout, locked: false, sleeping: false), .active)
    XCTAssertEqual(ActivityMonitor.state(idleSeconds: 120, threshold: timeout, locked: false, sleeping: false), .idle)
    var saved = Preferences()
    saved.idleMinutes = 5
    XCTAssertEqual(saved.withinControlRanges().idleMinutes, 5)
  }
}
