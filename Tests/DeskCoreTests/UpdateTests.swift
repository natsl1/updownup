import XCTest

@testable import DeskCore

final class UpdateTests: XCTestCase {
  func testVersionOrder() {
    XCTAssertTrue(UpdateVersion.isNewer("v1.2.10", than: "1.2.9"))
    XCTAssertTrue(UpdateVersion.isNewer("1.3", than: "1.2.4"))
    XCTAssertFalse(UpdateVersion.isNewer("v1.2.4", than: "1.2.4"))
    XCTAssertFalse(UpdateVersion.isNewer("1.2.4", than: "1.2.4.0"))
    XCTAssertFalse(UpdateVersion.isNewer("1.2.3", than: "1.2.4"))
    XCTAssertFalse(UpdateVersion.isNewer("latest", than: "1.2.4"))
  }

  func testFrequency() {
    let now = Date(timeIntervalSince1970: 1_000_000_000)
    let day = 86_400.0
    XCTAssertTrue(UpdateFrequency.launch.isDue(now: now, lastCheck: now, atLaunch: true))
    XCTAssertFalse(UpdateFrequency.launch.isDue(now: now, lastCheck: nil, atLaunch: false))
    XCTAssertFalse(UpdateFrequency.never.isDue(now: now, lastCheck: nil, atLaunch: true))
    XCTAssertTrue(UpdateFrequency.weekly.isDue(now: now, lastCheck: nil, atLaunch: false))
    XCTAssertFalse(UpdateFrequency.weekly.isDue(now: now, lastCheck: now - 6 * day, atLaunch: true))
    XCTAssertTrue(UpdateFrequency.weekly.isDue(now: now, lastCheck: now - 7 * day, atLaunch: false))
    XCTAssertFalse(UpdateFrequency.quarterly.isDue(now: now, lastCheck: now - 60 * day, atLaunch: true))
    XCTAssertTrue(UpdateFrequency.yearly.isDue(now: now, lastCheck: now - 365 * day, atLaunch: false))
  }

  func testOlderSettingsDefaultToWeekly() throws {
    let prefs = try JSONDecoder().decode(Preferences.self, from: Data(#"{"sitMinutes":30,"standMinutes":5,"idleMinutes":2,"pauseIdle":true,"notifications":true,"sensitivity":1}"#.utf8))
    XCTAssertEqual(prefs.updateFrequency, .weekly)
    let unknown = try JSONDecoder().decode(Preferences.self, from: Data(#"{"sitMinutes":30,"standMinutes":5,"idleMinutes":2,"pauseIdle":true,"notifications":true,"sensitivity":1,"updateCheck":"hourly"}"#.utf8))
    XCTAssertEqual(unknown.updateFrequency, .weekly)
  }
}
