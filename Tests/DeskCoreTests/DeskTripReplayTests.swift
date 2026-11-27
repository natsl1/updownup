import XCTest

@testable import DeskCore

final class DeskTripReplayTests: XCTestCase {
  private func clip(_ id: String) throws -> [Sample] {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    return try CSV.load(repo.appendingPathComponent("recordings/desk-trips/\(id).csv"))
  }

  private func reference(up: String, down: String) throws -> Profile {
    try CalibrationEngine.replayReference(
      up: [CalibrationEngine.signature(clip(up))],
      down: [CalibrationEngine.signature(clip(down))], origin: .hardware)
  }

  func testOtherPairExactlyOnceInCorrectDirection() throws {
    for (trainingUp, trainingDown, testUp, testDown) in [
      ("B", "A", "C", "D"), ("C", "D", "B", "A"),
    ] {
      let profile = try reference(up: trainingUp, down: trainingDown)
      XCTAssertTrue(profile.validForReplay)
      XCTAssertFalse(profile.wellFormed)
      for (id, expected) in [(testUp, EventType.up), (testDown, EventType.down)] {
        let samples = try clip(id)
        XCTAssertTrue(samples.allSatisfy { $0.label == .other })
        let events = Analysis.events(samples, profile: profile)
        XCTAssertEqual(events.map(\.type), [expected], id)
        var state = DeskStateManager()
        for event in events { state.apply(event) }
        XCTAssertEqual(state.archive.completions.count, 1)
        XCTAssertEqual(state.stable, expected == .up ? .standing : .sitting)
        XCTAssertEqual(Analysis.events(samples).map(\.type), [.uncertain])
      }
    }
  }

  private func liveDirectionProfile() throws -> Profile {
    let up = try ["B", "C"].map { try CalibrationEngine.signature(clip($0)) }
    let down = try ["A", "D"].map { try CalibrationEngine.signature(clip($0)) }
    XCTAssertThrowsError(try CalibrationEngine.directionReference(up: [up[0]], down: down, origin: .hardware))
    XCTAssertThrowsError(try CalibrationEngine.directionReference(up: up, down: down, origin: .synthetic))
    return try CalibrationEngine.directionReference(up: up, down: down, origin: .hardware)
  }

  func testLiveDirectionPreviewsThenConfirmsEachRecordedTripOnce() throws {
    let p = try liveDirectionProfile()
    XCTAssertTrue(p.validForLiveDirection)
    XCTAssertFalse(p.wellFormed)
    XCTAssertFalse(p.validForReplay)
    for (id, expected) in [("A", EventType.descending), ("B", .ascending), ("C", .ascending), ("D", .descending)] {
      var processor = SignalProcessor()
      var detector = TransitionDetector(profile: p)
      var events: [EventType] = []
      var hints: [EventType] = []
      for sample in try clip(id) {
        guard let f = processor.process(sample) else { detector.reset(); continue }
        if let event = detector.consume(f) { events.append(event.type) }
        if let hint = detector.movementHint, hints.last != hint { hints.append(hint) }
      }
      XCTAssertEqual(events, [expected], id)
      XCTAssertEqual(hints, [expected == .ascending ? .up : .down], id)
      XCTAssertNil(detector.movementHint)
    }
    let rise = try clip("C")
    let resumed = try XCTUnwrap(rise.first { $0.time >= 37 })
    let removed = resumed.time - (try XCTUnwrap(rise.first { $0.time >= 33 })).time
    let shorter = rise.compactMap { sample -> Sample? in
      if sample.time < 33 { return sample }
      guard sample.time >= resumed.time else { return nil }
      var retimed = sample
      retimed.time -= removed
      return retimed
    }
    XCTAssertEqual(Analysis.events(shorter, profile: p).map(\.type), [.ascending])
    let gap = rise.filter { !(33...37).contains($0.time) }
    XCTAssertFalse(Analysis.events(gap, profile: p).contains { [.ascending, .descending].contains($0.type) })
  }

  func testTravelPreviewSurvivesNoisyMotorStartup() throws {
    let profile = try liveDirectionProfile()
    for (id, start, direction) in [("A", 8.93, EventType.down), ("B", 15.34, .up),
                                    ("C", 28.71, .up), ("D", 15.66, .down)] {
      for amplitude in [0.0, 0.035] {
        var samples = try clip(id)
        for i in samples.indices where (start...start + 2.2).contains(samples[i].time) {
          samples[i].accel.x += amplitude * sin(2 * .pi * 27 * samples[i].time)
        }
        var hints: [EventType?] = []
        var times: [Double] = []
        let events = Analysis.events(samples, profile: profile) { time, hint in
          times.append(time)
          hints.append(hint)
        }
        XCTAssertEqual(events.map(\.type), [direction == .up ? .ascending : .descending], id)
        XCTAssertEqual(hints, [direction, nil], id)
        XCTAssertLessThan(try XCTUnwrap(times.first), start + 5, id)
        XCTAssertEqual(times.last, events.first?.decided, id)
      }
    }
  }

  func testDeskDisturbancesProduceNoPreviewOrPositionChange() throws {
    let profile = try liveDirectionProfile()
    let baseline = try clip("C").prefix { $0.time < 7 }
    for disturbance in ["repeated taps", "rotation", "brief impact", "continuous vibration"] {
      var samples = Array(baseline)
      for i in samples.indices where samples[i].time > 2 && samples[i].time < 5 {
        switch disturbance {
        case "repeated taps": if i.isMultiple(of: 31) { samples[i].accel.z += 0.045 }
        case "rotation": samples[i].gyro = Vector(28, 0, 0)
        case "brief impact": if abs(samples[i].time - 3) < 0.01 { samples[i].accel.z += 0.4 }
        default: samples[i].accel.x += 0.012 * sin(2 * .pi * 27 * samples[i].time)
        }
      }
      let events = Analysis.events(samples, profile: profile) { _, hint in
        XCTAssertNil(hint, disturbance)
      }
      XCTAssertFalse(events.contains { [.ascending, .descending].contains($0.type) }, disturbance)
    }
  }

  func testLowBackgroundVibrationStillArmsForRealTrips() throws {
    let p = try liveDirectionProfile()
    for (id, expected) in [("A", EventType.descending), ("B", .ascending), ("C", .ascending), ("D", .descending)] {
      var samples = try clip(id)
      for i in samples.indices {
        samples[i].accel.x += 0.0032 * sin(2 * .pi * 27 * samples[i].time)
      }
      XCTAssertEqual(Analysis.events(samples, profile: p).map(\.type), [expected], id)
    }
  }

  func testDirectionModePreservesSessionWhenMotionIsAmbiguousOrEventIsRedelivered() throws {
    let p = try liveDirectionProfile()
    let strong = try XCTUnwrap(Analysis.events(clip("C"), profile: p).first)
    let now = Date()
    var state = DeskStateManager()
    XCTAssertEqual(state.stable, .unknown)
    state.apply(strong, directionOnly: true, at: now)
    state.account(from: now, to: now.addingTimeInterval(3), activity: .active, pauseIdle: true)
    let sessionID = try XCTUnwrap(state.archive.intervals.first).session
    for type in [EventType.uncertain, .partial, .unrelated, .descending] {
      let e = Detection(type: type, confidence: type == .descending ? 0.75 : 0.99,
                        start: 0, stop: 4, decided: 4, features: strong.features, reason: "test")
      state.apply(e, directionOnly: true)
    }
    state.apply(strong, directionOnly: true)
    state.account(from: now.addingTimeInterval(3), to: now.addingTimeInterval(5), activity: .active, pauseIdle: true)
    XCTAssertEqual(state.position, .standing)
    XCTAssertEqual(state.elapsed, 5)
    XCTAssertEqual(state.archive.completions, [now])
    XCTAssertEqual(state.archive.intervals.map(\.session), [sessionID])
    let descent = try XCTUnwrap(Analysis.events(clip("A"), profile: p).first)
    state.apply(descent, directionOnly: true)
    XCTAssertEqual(state.position, .sitting)
    XCTAssertEqual(state.archive.completions.count, 2)
  }

  func testOneContinuousStreamRepeatedDirectionsAndMisleadingLabels() throws {
    var joined: [Sample] = []
    for (id, wrongLabel) in [("D", Label.up), ("D", .up), ("C", .down), ("C", .down)] {
      let start = (joined.last?.time ?? 0) + 1 / 133.0
      for var s in try clip(id) {
        s.time += start
        s.label = wrongLabel
        joined.append(s)
      }
    }
    let events = Analysis.events(joined, profile: try reference(up: "B", down: "A"))
    XCTAssertEqual(events.map(\.type), [.down, .down, .up, .up])
  }

  func testBrokenTravelCannotJoinAcrossAnInterruption() throws {
    let profile = try reference(up: "B", down: "A")
    let original = try clip("C")
    var stopped = original
    let baseline = original[0].accel
    for i in stopped.indices where (33...36).contains(stopped[i].time) {
      stopped[i].accel = baseline
      stopped[i].gyro = .zero
    }
    let gap = original.filter { !(33...36).contains($0.time) }
    for interrupted in [stopped, gap] {
      XCTAssertFalse(
        Analysis.events(interrupted, profile: profile).contains { [.up, .down].contains($0.type) })
    }
  }
}
