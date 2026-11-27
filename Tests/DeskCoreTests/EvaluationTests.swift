import XCTest

@testable import DeskCore

final class EvaluationTests: XCTestCase {
  func testEvaluatorMatchesFullIntervalsAndCountsUnmatchedPredictions() throws {
    // Test-only fixture. Production FieldEvaluation rejects synthetic provenance.
    let test = try CalibrationEngine.demoProfile()
    let profile = try CalibrationEngine.train(up: test.up, down: test.down, origin: .hardware)
    let clip = (0..<1800).map { i -> Sample in
      var s = Synthetic.sample(index: i, start: 100)
      s.origin = .hardware
      return s
    }
    var stats = EvaluationResult()
    try stats.add(clip, events: [TruthEvent(direction: .down, start: 2, stop: 7)], profile: profile)
    XCTAssertEqual(stats.detected, 1)
    XCTAssertEqual(stats.falseTransitions, 1)
    XCTAssertEqual(stats.recall, 1)
    XCTAssertEqual(stats.directionAccuracy, 0)
    XCTAssertTrue((0..<3).contains(try XCTUnwrap(stats.latencies.first)))
    XCTAssertThrowsError(try stats.add(clip, events: [], profile: test))
  }
  func testUnobservedTimeAndMidnight() throws {
    let day = Date(timeIntervalSince1970: 1_700_006_400)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let midnight = calendar.startOfDay(for: day)
    var s = DeskStateManager()
    s.set(.standing)
    s.account(
      from: midnight.addingTimeInterval(-2), to: midnight.addingTimeInterval(2), activity: .active,
      pauseIdle: true)
    s.account(
      from: midnight.addingTimeInterval(2), to: midnight.addingTimeInterval(70), activity: .active,
      pauseIdle: true)
    XCTAssertEqual(s.summary(on: midnight, calendar: calendar).standing, 2)
    s.set(.unknown)
    XCTAssertEqual(s.elapsed, 0)
    s.account(from: midnight, to: midnight.addingTimeInterval(1), activity: .idle, pauseIdle: true)
    XCTAssertEqual(s.elapsed, 0)
    s.account(from: midnight, to: midnight.addingTimeInterval(1), activity: .idle, pauseIdle: false)
    XCTAssertEqual(s.elapsed, 1)
  }
}
