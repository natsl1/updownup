import simd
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

  func testBorderlineDescentNeedsMatchingPreviewMotorAndTravelTime() throws {
    let profile = try liveDirectionProfile()
    // Reconstruct the rounded diagnostic measurements. The raw 15:43 trip was not recorded.
    func signature(seconds: Double = 12.4, brake: Double = 0.0105, duty: Double = 1) -> Signature {
      let frames = (0...100).map { i in
        let s = Sample(seconds * Double(i) / 100, Vector(0, 0, 1), nil, .other, .hardware)
        let active = Double(i) / 101 < duty
        return FeatureFrame(sample: s, vertical: 0, vibration: active ? 0.0122 / sqrt(duty) : 0,
                            angle: 1.9, interval: seconds / 100)
      }
      return Signature(frames, onsetPulse: -0.0040, brakePulse: brake)
    }
    let descent = signature()
    let score = profile.score(descent, against: profile.down)
    XCTAssertEqual(score, 0.78, accuracy: 0.01)
    XCTAssertEqual(TransitionDetector.classify(descent, profile: profile, travelHint: .down).0, .descending)
    for (candidate, hint): (Signature, EventType?) in [
      (descent, nil), (descent, .up), (signature(seconds: 7), .down),
      (signature(seconds: 18), .down), (signature(brake: -0.0105), .down),
      (signature(duty: 0.65), .down)
    ] {
      XCTAssertEqual(TransitionDetector.classify(candidate, profile: profile, travelHint: hint).0, .uncertain)
    }
  }

  func testNoisierRecordedDescentsConfirmOnceAfterLowering() throws {
    let profile = try liveDirectionProfile()
    for id in ["A", "D"] {
      var samples = try clip(id)
      let onset = try XCTUnwrap(Analysis.events(samples, profile: profile).first?.start)
      let rest = samples.prefix(100).reduce(Vector.zero) { $0 + $1.accel } / 100
      let gravity = simd_normalize(rest)
      for i in samples.indices {
        let t = samples[i].time - onset
        if (10..<12.3).contains(t) {
          let vertical = simd_dot(samples[i].accel - rest, gravity)
          samples[i].accel += 0.4 * vertical * gravity
        }
        if (1.2..<12.3).contains(t) {
          samples[i].accel.x += 0.014 * sin(2 * .pi * 27 * t)
        }
      }
      var hints: [EventType?] = []
      let events = Analysis.events(samples, profile: profile) { _, hint in hints.append(hint) }
      XCTAssertEqual(hints, [.down, nil], id)
      XCTAssertEqual(events.map(\.type), [.descending], id)
      let now = Date()
      var state = DeskStateManager()
      state.set(.standing)
      state.account(from: now, to: now.addingTimeInterval(4), activity: .active, pauseIdle: true)
      events.forEach { state.apply($0, directionOnly: true) }
      XCTAssertEqual(state.stable, .sitting)
      XCTAssertEqual(state.elapsed, 0)
      XCTAssertEqual(state.archive.completions.count, 1)
    }
  }

  private func quietRecording(_ id: String) throws -> [Sample] {
    // Suppress high-frequency motor vibration while retaining each recorded desk's pulse pair.
    let raw = try clip(id)
    return raw.indices.map { i in
      let window = raw[max(0, i - 10)..<min(raw.count, i + 11)]
      var sample = raw[i]
      sample.accel = window.reduce(Vector.zero) { $0 + $1.accel } / Double(window.count)
      return sample
    }
  }

  func testQuietTripsUseSavedProfileInBothDirections() throws {
    let profile = try liveDirectionProfile()
    var up: [Signature] = [], down: [Signature] = []
    for id in ["B", "A", "C", "D"] {
      let rise = id == "B" || id == "C"
      let quiet = try quietRecording(id)
      let sig = try CalibrationEngine.signature(quiet, learningDirection: true)
      XCTAssertLessThan(sig.duty, 0.45)
      if rise { up.append(sig) } else { down.append(sig) }
      for scale in [0.9, 1, 1.1] {
        let samples = quiet.map { source in
          var row = source
          row.time *= scale
          return row
        }
        var hints: [EventType?] = []
        let events = Analysis.events(samples, profile: profile) { _, hint in hints.append(hint) }
        XCTAssertEqual(hints, [rise ? .up : .down, nil])
        XCTAssertEqual(events.map(\.type), [rise ? .ascending : .descending])
        XCTAssertEqual(events.first?.features.cleanPulsePair, true)
        var state = DeskStateManager()
        state.set(rise ? .sitting : .standing)
        let now = Date()
        state.account(from: now, to: now.addingTimeInterval(4), activity: .active, pauseIdle: true)
        events.forEach { state.apply($0, directionOnly: true) }
        XCTAssertEqual(state.stable, rise ? .standing : .sitting)
        XCTAssertEqual(state.elapsed, 0)
        XCTAssertEqual(state.archive.completions.count, 1)
      }
    }
    let quietProfile = try XCTUnwrap(CalibrationEngine.guidedDirectionProfile(up: up, down: down))
    XCTAssertTrue(quietProfile.validForLiveDirection)
    XCTAssertEqual(Analysis.events(try quietRecording("D"), profile: quietProfile).map(\.type), [.descending])
  }

  func testAmbiguousQuietPulsePairsKeepTheirSession() throws {
    let profile = try liveDirectionProfile()
    let quiet = try quietRecording("A")
    let baseline = quiet[0].accel
    let vertical = simd_normalize(baseline)
    for disturbance in ["no brake", "early brake", "late brake", "same sign", "single tap", "second launch", "rotation", "gap"] {
      var samples = quiet
      for i in samples.indices {
        let t = samples[i].time
        switch disturbance {
        case "early brake": samples[i].time *= 0.6
        case "late brake": samples[i].time *= 1.5
        case "same sign" where (19...23).contains(t): samples[i].accel = 2 * baseline - samples[i].accel
        case "no brake" where t > 19: samples[i].accel = baseline
        case "single tap" where t > 19:
          samples[i].accel = baseline + (abs(t - 21) < 0.006 ? 0.08 : 0) * vertical
        case "second launch" where (15...15.6).contains(t): samples[i].accel -= 0.012 * vertical
        case "rotation" where (14...15).contains(t): samples[i].gyro = Vector(25, 0, 0)
        default: break
        }
      }
      if disturbance == "gap" { samples.removeAll { (15...17).contains($0.time) } }
      let now = Date()
      var state = DeskStateManager()
      state.set(.standing)
      state.account(from: now, to: now.addingTimeInterval(4), activity: .active, pauseIdle: true)
      let session = state.archive.intervals.first?.session
      for event in Analysis.events(samples, profile: profile) { state.apply(event, directionOnly: true) }
      state.account(from: now.addingTimeInterval(4), to: now.addingTimeInterval(7), activity: .active, pauseIdle: true)
      XCTAssertEqual(state.stable, .standing, disturbance)
      XCTAssertEqual(state.elapsed, 7, disturbance)
      XCTAssertEqual(state.archive.intervals.map(\.session), [try XCTUnwrap(session)], disturbance)
      XCTAssertTrue(state.archive.completions.isEmpty, disturbance)
    }
  }

  func testWeakRepeatAfterConfirmationDoesNotHideAnImmediateReversal() throws {
    let profile = try liveDirectionProfile()
    let now = Date()
    for (firstID, nextID) in [("B", "D"), ("D", "B")] {
      let first = try clip(firstID), next = try clip(nextID)
      let firstEvent = try XCTUnwrap(Analysis.events(first, profile: profile).first)
      let nextEvent = try XCTUnwrap(Analysis.events(next, profile: profile).first)
      let firstHint: EventType = firstID == "B" ? .up : .down
      let reverseHint: EventType = firstID == "B" ? .down : .up
      let end = firstEvent.decided
      let rest = first.prefix(100).reduce(Vector.zero) { $0 + $1.accel } / 100
      let nextRest = next.prefix(100).reduce(Vector.zero) { $0 + $1.accel } / 100
      let weak = simd_normalize(rest) * (firstID == "B" ? 0.0034 : -0.0034)
      var disturbed = first
      for i in disturbed.indices where (5.8...6.45).contains(disturbed[i].time - end) {
        disturbed[i].accel += weak
      }
      var hints: [EventType?] = []
      let events = Analysis.events(disturbed, profile: profile) { _, hint in hints.append(hint) }
      XCTAssertEqual(hints, [firstHint, nil])
      XCTAssertEqual(events.map(\.type), [firstEvent.type])
      var state = DeskStateManager()
      events.forEach { state.apply($0, directionOnly: true) }
      state.account(from: now, to: now.addingTimeInterval(4), activity: .active, pauseIdle: true)
      XCTAssertEqual(state.elapsed, 4)
      XCTAssertEqual(state.archive.completions.count, 1)

      // Preserve the endpoint of the first trip and splice the reverse launch
      // onto the same clock and resting acceleration, including after a weak echo.
      for gap in [0.0, 0.1, 0.6, 1.5, 8.5] {
        let lead = min(gap, 0.55)
        let cut = nextEvent.start - lead
        var stream = Array(disturbed.prefix { $0.time <= end + gap - lead })
        for var sample in next where sample.time >= cut {
          sample.time = end + gap + sample.time - nextEvent.start
          if sample.time <= stream.last!.time { continue }
          sample.accel += rest - nextRest
          stream.append(sample)
        }
        hints = []
        let both = Analysis.events(stream, profile: profile) { _, hint in hints.append(hint) }
        XCTAssertEqual(hints, [firstHint, nil, reverseHint, nil], "\(firstID), gap \(gap)")
        XCTAssertEqual(both.map(\.type), [firstEvent.type, nextEvent.type], "\(firstID), gap \(gap)")
        var reversed = DeskStateManager()
        both.forEach { reversed.apply($0, directionOnly: true) }
        XCTAssertEqual(reversed.archive.completions.count, 2)
        XCTAssertEqual(reversed.stable, firstID == "B" ? .sitting : .standing)
      }
    }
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

  func testBriefLateralJoltDoesNotHideARealDescent() throws {
    let profile = try liveDirectionProfile()
    let original = try clip("A")
    let onset = try XCTUnwrap(Analysis.events(original, profile: profile).first?.start)
    for offset in [-0.05, 4.0] {
      var samples = original
      let i = try XCTUnwrap(samples.firstIndex { $0.time >= onset + offset })
      samples[i].accel.x += 0.13
      samples[i].gyro = Vector(4.6, 0, 0)
      var state = DeskStateManager()
      state.set(.standing)
      for event in Analysis.events(samples, profile: profile) {
        state.apply(event, directionOnly: true)
      }
      XCTAssertEqual(state.stable, .sitting)
      XCTAssertEqual(state.archive.completions.count, 1)
    }
  }

  func testRealTiltOrRapidRotationDuringDescentKeepsStanding() throws {
    let profile = try liveDirectionProfile()
    let original = try clip("A")
    let onset = try XCTUnwrap(Analysis.events(original, profile: profile).first?.start)
    for sustainedTilt in [true, false] {
      var samples = original
      for i in samples.indices where (onset + 4...onset + 4.4).contains(samples[i].time) {
        if sustainedTilt {
          samples[i].accel.x += 0.16
          samples[i].gyro = nil
        } else {
          samples[i].gyro = Vector(22, 0, 0)
        }
      }
      let events = Analysis.events(samples, profile: profile)
      XCTAssertTrue(events.contains { $0.type == .unrelated })
      var state = DeskStateManager()
      state.set(.standing)
      events.forEach { state.apply($0, directionOnly: true) }
      XCTAssertEqual(state.stable, .standing)
      XCTAssertTrue(state.archive.completions.isEmpty)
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
      let now = Date()
      var state = DeskStateManager()
      state.set(.standing)
      state.account(from: now, to: now.addingTimeInterval(4), activity: .active, pauseIdle: true)
      events.forEach { state.apply($0, directionOnly: true) }
      state.account(from: now.addingTimeInterval(4), to: now.addingTimeInterval(7), activity: .active, pauseIdle: true)
      XCTAssertEqual(state.stable, .standing, disturbance)
      XCTAssertEqual(state.elapsed, 7, disturbance)
      XCTAssertTrue(state.archive.completions.isEmpty, disturbance)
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
