import XCTest

@testable import DeskCore

final class EngineTests: XCTestCase {
  func samples(_ seconds: Double = 18, duration: Double = 5) -> [Sample] {
    (0..<Int(seconds * 100)).map { Synthetic.sample(index: $0, start: 0, duration: duration) }
  }
  func testDirectionsAndLatency() throws {
    let events = Analysis.events(samples(), profile: try CalibrationEngine.demoProfile())
    XCTAssertEqual(events.map(\.type), [.up, .down])
    XCTAssertTrue(
      events.allSatisfy { $0.decided - $0.stop < 3 && abs($0.features.frequency - 18) <= 1 })
    XCTAssertEqual(Analysis.events(samples()).map(\.type), [.uncertain, .uncertain])
  }
  func testPartialInterruptedBumpRotation() throws {
    let profile = try CalibrationEngine.demoProfile()
    XCTAssertEqual(Analysis.events(samples(7, duration: 2), profile: profile).first?.type, .partial)
    var clip = samples(9)
    for i in 345..<490 { clip[i].accel = Vector(0, 0, 1) }
    XCTAssertFalse(
      Analysis.events(clip, profile: profile).contains { [.up, .down].contains($0.type) })
    for i in clip.indices { clip[i].accel = Vector(0, 0, i == 300 ? 1.5 : 1) }
    XCTAssertEqual(Analysis.events(clip, profile: profile).first?.type, .unrelated)
    clip = samples(9)
    for i in 300..<450 { clip[i].gyro = Vector(30, 0, 0) }
    XCTAssertEqual(Analysis.events(clip, profile: profile).first?.type, .unrelated)
  }
  func testGapAndCalibrationRejection() throws {
    var s = samples(9)
    s.removeSubrange(370..<440)
    XCTAssertThrowsError(try CalibrationEngine.signature(s))
    XCTAssertFalse(
      Analysis.events(s, profile: try CalibrationEngine.demoProfile()).contains { $0.type == .up })
    let f = try CalibrationEngine.signature(samples(9))
    XCTAssertThrowsError(
      try CalibrationEngine.train(up: [f, f, f], down: [f, f, f], origin: .hardware))
    XCTAssertThrowsError(
      try CalibrationEngine.validate(CalibrationEngine.demoProfile(), up: f, down: f))
  }
  func testRealRecordingReplay() throws {
    let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let s = try CSV.load(dir.appendingPathComponent("recordings/m5-pro-unlabeled.csv"))
    XCTAssertEqual(s.count, 1070)
    XCTAssertEqual(s.first?.origin, .hardware)
    let exp = expectation(description: "replayed first batch")
    let p = TimedProvider(recording: Array(s.prefix(10)))
    var received: [Sample] = []
    p.start(batch: { received += $0 }, ended: { _ in exp.fulfill() })
    wait(for: [exp], timeout: 2)
    XCTAssertEqual(received.map(\.time), s.prefix(10).map(\.time))
  }
  func testStateRecoveryAndStore() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SessionStore(directory: dir)
    let now = Date()
    var state = DeskStateManager()
    state.set(.sitting)
    state.account(from: now, to: now.addingTimeInterval(1), activity: .locked, pauseIdle: false)
    XCTAssertEqual(state.elapsed, 0)
    state.account(from: now, to: now.addingTimeInterval(1), activity: .active, pauseIdle: true)
    try store.write(state.archive, "history.json")
    let restored = DeskStateManager(
      archive: try XCTUnwrap(store.read(Archive.self, "history.json")))
    XCTAssertEqual(restored.stable, .unknown)
    XCTAssertEqual(restored.archive.lastConfirmed, .sitting)
    XCTAssertEqual(restored.summary(on: now).sitting, 1, accuracy: 0.01)
  }
  func testAccountingExcludesIntervalsWithoutInputWhenIdlePauseIsEnabled() {
    let start = Date()
    var state = DeskStateManager()
    state.set(.sitting)
    for (i, idleSeconds) in [299.0, 300, 310, 0].enumerated() {
      let activity = ActivityMonitor.state(idleSeconds: idleSeconds, threshold: 5, locked: false, sleeping: false)
      let from = start.addingTimeInterval(Double(i))
      state.account(from: from, to: from.addingTimeInterval(1), activity: activity, pauseIdle: true)
    }
    XCTAssertEqual(state.elapsed, 2)
    XCTAssertEqual(state.archive.intervals.count, 2)
    XCTAssertEqual(state.archive.intervals.reduce(0) { $0 + $1.duration }, 2)
  }

  func testActivityAndReminders() {
    XCTAssertEqual(
      ActivityMonitor.state(idleSeconds: 300, threshold: 5, locked: false, sleeping: false), .idle)
    XCTAssertEqual(
      ActivityMonitor.state(idleSeconds: 0, threshold: 5, locked: true, sleeping: true), .sleeping)
    var engine = ReminderEngine()
    var config = Preferences()
    config.sitMinutes = 50
    config.standMinutes = 10
    XCTAssertNil(
      engine.poll(position: .sitting, elapsed: 2999, activity: .active, settings: config))
    XCTAssertNotNil(
      engine.poll(position: .unknown, elapsed: 3000, activity: .active, settings: config))
    XCTAssertNil(
      engine.poll(position: .unknown, elapsed: 3001, activity: .active, settings: config))
    engine.snooze(elapsed: 3000, minutes: 5)
    XCTAssertNil(
      engine.poll(position: .unknown, elapsed: 3300, activity: .sleeping, settings: config))
    XCTAssertNotNil(
      engine.poll(position: .unknown, elapsed: 3300, activity: .active, settings: config))
    engine.reset()
    XCTAssertNotNil(
      engine.poll(position: .standing, elapsed: 600, activity: .active, settings: config))
  }
}
