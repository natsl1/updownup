import AppKit
import DeskCore
import XCTest
@testable import DeskTrace

private final class Sensor: SensorProvider {
  let source = Source.hardware
  var starts = 0
  var deliver: (([Sample]) -> Void)?
  func start(batch: @escaping ([Sample]) -> Void, ended: @escaping (String) -> Void) {
    starts += 1
    deliver = batch
  }
  func stop() {}
}

final class LifecycleTests: XCTestCase {
  func testMeerkatMenuShowsGaitLookoutAndProvisionalMotion() {
    let low = FlightPose(height: 0), high = FlightPose(height: 1)
    let walking = Meerkat.MenuFrame(pose: low, tick: 0)
    XCTAssertEqual(walking.posture, .walking)
    XCTAssertNotEqual(walking, Meerkat.MenuFrame(pose: low, tick: 1))
    let lookout = Meerkat.MenuFrame(pose: high, tick: 8)
    XCTAssertEqual(lookout.posture, .scanning)
    XCTAssertEqual(lookout, Meerkat.MenuFrame(pose: high, tick: 12))
    XCTAssertNotEqual(lookout.look, Meerkat.MenuFrame(pose: high, tick: 28).look)
    for up in [true, false] {
      let preview = FlightPose.current(standing: !up, flight: nil, time: 0, reduced: true, upwardPreview: up)
      XCTAssertEqual(preview.posture, .braced)
      XCTAssertEqual(preview.tilt, 0)
      XCTAssertEqual(Meerkat.Movement(pose: preview, tick: 3), .still)
      let trip = DeskFlight(rising: up, began: 0, expected: 12)
      let midway = trip.pose(at: 6)
      for beat in 0..<8 {
        XCTAssertEqual(Meerkat.MenuFrame(pose: midway, tick: beat).movement, .dance(beat: beat, rising: up))
      }
    }
    XCTAssertFalse(lookout.image().isTemplate)
    XCTAssertEqual(walking.image().size, lookout.image().size)
  }

  func testStandingWalkVariesItsStopsAndKeepsAContinuousBoundedPath() {
    struct Seeded: RandomNumberGenerator {
      var state: UInt64 = 42
      mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
      }
    }
    var random = Seeded(), time = 0.0, from = 0.0
    var pauses = Set<Int>(), destinations = Set<Double>()
    for _ in 0..<100 {
      let leg = StandingLeg(from: from, at: time, using: &random)
      pauses.insert(leg.pauseTicks)
      destinations.insert(leg.to)
      XCTAssertTrue((20...46).contains(leg.pauseTicks))
      var looks = Set<Meerkat.Look>(), previous = from
      for tick in 0...(leg.pauseTicks + leg.walkTicks) {
        let frame = leg.frame(at: time + (Double(tick) + 0.01) / 5)
        XCTAssertTrue((-1...1).contains(frame.offset))
        XCTAssertLessThan(abs(frame.offset - previous), 0.16)
        if tick < leg.pauseTicks {
          XCTAssertEqual(frame.offset, from)
          XCTAssertEqual(frame.movement, .still)
          looks.insert(frame.look)
        } else if tick < leg.pauseTicks + leg.walkTicks {
          XCTAssertEqual(frame.movement, .uprightStep((tick - leg.pauseTicks) % 6, left: leg.to < from))
        }
        previous = frame.offset
      }
      XCTAssertGreaterThan(looks.count, 1)
      XCTAssertEqual(previous, leg.to)
      time = leg.end
      from = leg.to
    }
    XCTAssertGreaterThan(pauses.count, 5)
    XCTAssertGreaterThan(destinations.count, 6)
    XCTAssertLessThan(destinations.min()!, -0.6)
    XCTAssertGreaterThan(destinations.max()!, 0.6)
  }

  @MainActor func testMenuSpriteKeepsWalkingAndLookoutCadenceAndRespectsReducedMotion() throws {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    defer { NSStatusBar.system.removeStatusItem(item) }
    let button = try XCTUnwrap(item.button)
    let view = MenuSpriteView(button: button)
    let sprite = try XCTUnwrap(view.layer?.sublayers?.first)
    XCTAssertNil(view.hitTest(.zero))
    view.update(pose: FlightPose(height: 0), still: false, time: 12)
    let walk = try XCTUnwrap(sprite.animation(forKey: "gait") as? CAKeyframeAnimation)
    XCTAssertEqual(walk.values?.count, 6)
    XCTAssertEqual(walk.duration, 1.2, accuracy: 0.001)
    XCTAssertEqual(walk.calculationMode, .discrete)
    view.update(pose: FlightPose(height: 1), still: false, time: 13)
    XCTAssertNil(sprite.animation(forKey: "gait"))
    let stride = StandingLeg.Frame(offset: 0.8, look: .right, movement: .uprightStep(1, left: false))
    view.update(pose: FlightPose(height: 1), still: false, time: 13.2, lookout: stride)
    XCTAssertEqual(sprite.affineTransform().tx, 7)
    view.update(pose: FlightPose(height: 1), still: true, time: 13.4, reducedMotion: true, lookout: stride)
    XCTAssertEqual(sprite.affineTransform().tx, 0)
    view.update(pose: FlightPose(height: 1), still: true, time: 13, sleeping: true)
    let asleep = try XCTUnwrap(sprite.contents as AnyObject?)
    let breathing = try XCTUnwrap(sprite.animation(forKey: SleepSprite.key) as? CAKeyframeAnimation)
    XCTAssertEqual(breathing.duration, 6.4)
    XCTAssertEqual(breathing.values?.count, 8)
    XCTAssertEqual(breathing.calculationMode, .discrete)
    XCTAssertNil(sprite.animation(forKey: "gait"))
    view.update(pose: FlightPose(height: 0.5, dancingUp: false), still: false, time: 14, sleeping: true)
    XCTAssertTrue(asleep === sprite.contents as AnyObject?)
    view.update(pose: FlightPose(height: 1), still: true, time: 14, sleeping: true, reducedMotion: true)
    XCTAssertNil(sprite.animation(forKey: SleepSprite.key))
    for height in [0.0, 1.0] {
      view.update(pose: FlightPose(height: height), still: false, time: 15)
      XCTAssertNil(sprite.animation(forKey: SleepSprite.key))
      XCTAssertEqual(sprite.animation(forKey: "gait") != nil, height == 0)
      XCTAssertNotNil(sprite.contents)
      view.update(pose: FlightPose(height: height), still: true, time: 16, sleeping: true)
      XCTAssertNil(sprite.animation(forKey: "gait"))
    }
    view.update(pose: FlightPose(height: 1), still: true, time: 14)
    XCTAssertNil(sprite.animation(forKey: "gait"))
    XCTAssertNotNil(sprite.contents)
    view.update(pose: FlightPose(height: 0.5, dancingUp: false), still: false, time: 15)
    XCTAssertNil(sprite.animation(forKey: "gait"))
    XCTAssertNotNil(sprite.contents)
  }

  func testSensorReadingDescribesLatestMotionAndClearsOnRestart() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let sensor = Sensor()
    let tracker = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    tracker.start()
    defer { tracker.stop() }
    let send = try XCTUnwrap(sensor.deliver)
    var t = 100.0
    func feed(_ z: Double = 1, rotation: Double = 0) {
      t += 0.04
      send([Sample(t, Vector(0, 0, z), Vector(0, rotation, 0), .other, .hardware)])
    }
    XCTAssertEqual(DeskReading(model: tracker), .offline)
    feed()
    XCTAssertEqual(DeskReading(model: tracker), .waiting)
    feed()
    XCTAssertEqual(DeskReading(model: tracker), .quiet)
    for i in 0..<15 { feed(i.isMultiple(of: 2) ? 1.03 : 0.97) }
    XCTAssertEqual(DeskReading(model: tracker), .vibration)
    feed(1.4)
    XCTAssertEqual(DeskReading(model: tracker), .impact)
    feed(rotation: 25)
    XCTAssertEqual(DeskReading(model: tracker), .tilt)
    for _ in 0..<60 { feed() }
    XCTAssertEqual(DeskReading(model: tracker), .quiet)
    tracker.live()
    XCTAssertEqual(DeskReading(model: tracker), .offline)
  }

  func testSkyFollowsLocalTimeAcrossMidnightAndTimeZones() {
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(secondsFromGMT: 0)!
    let midnight = Date(timeIntervalSince1970: 0)
    func sky(_ hour: Int) -> DeskSky {
      DeskSky(at: midnight.addingTimeInterval(Double(hour) * 3600), calendar: utc)
    }
    XCTAssertFalse(sky(6).isNight)
    XCTAssertTrue(sky(18).isNight)
    for start in [6, 18] {
      let rising = sky(start + 2), highest = sky(start + 6), setting = sky(start + 10)
      XCTAssertLessThan(rising.center.x, highest.center.x)
      XCTAssertLessThan(highest.center.x, setting.center.x)
      XCTAssertLessThan(highest.center.y, min(rising.center.y, setting.center.y))
    }
    XCTAssertEqual(sky(0).daylight, 0)
    XCTAssertEqual(sky(12).daylight, 1)
    var seoul = utc
    seoul.timeZone = TimeZone(identifier: "Asia/Seoul")!
    let localMorning = DeskSky(at: midnight, calendar: seoul)
    XCTAssertFalse(localMorning.isNight)
    XCTAssertEqual(localMorning.center, sky(9).center)
  }

  func testDeskTripsDriveOppositeFlightsAndReducedMotionUsesFinalPose() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let clips = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("recordings/desk-trips")
    func samples(_ id: String) throws -> [Sample] { try CSV.load(clips.appendingPathComponent(id + ".csv")) }
    let profile = try CalibrationEngine.directionReference(
      up: ["B", "C"].map { try CalibrationEngine.signature(samples($0)) },
      down: ["A", "D"].map { try CalibrationEngine.signature(samples($0)) }, origin: .hardware)
    try SessionStore(directory: dir).write(profile, "profile.json")
    let sensor = Sensor()
    let tracker = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    tracker.start()
    defer { tracker.stop() }
    tracker.correct(.sitting)
    XCTAssertNil(tracker.flight)
    let app = AppDelegate()
    app.model = tracker
    app.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    defer { NSStatusBar.system.removeStatusItem(app.item) }
    tracker.onTick = { [weak app] in app?.refresh() }
    for (id, rising) in [("C", true), ("D", false)] {
      let batch = try XCTUnwrap(sensor.deliver)
      let trace = try samples(id)
      let midTrip = rising ? 35.0 : 22.0
      let previous = tracker.state.stable
      let count = tracker.state.archive.completions.count
      let mean = try XCTUnwrap(tracker.averageTravel(rising: rising))
      batch(Array(trace.prefix { $0.time <= midTrip }))
      XCTAssertEqual(tracker.positionTitle, rising ? "Rising" : "Lowering")
      XCTAssertEqual(DeskReading(model: tracker), rising ? .rising : .lowering)
      XCTAssertEqual(tracker.displayedPosition, rising ? .movingUp : .movingDown)
      XCTAssertTrue(app.item.button?.title.contains(tracker.positionTitle) == true)
      XCTAssertNil(tracker.displayedElapsed)
      XCTAssertEqual(app.item.button?.title.trimmingCharacters(in: .whitespaces), rising ? "↑ Rising" : "↓ Lowering")
      XCTAssertEqual(app.makeStatusMenu().items.first?.title, tracker.positionTitle)
      let estimate = try XCTUnwrap(tracker.flight)
      XCTAssertEqual(estimate.expected, mean)
      let early = estimate.pose(at: estimate.began + 0.1*mean).height
      let late = estimate.pose(at: estimate.began + 0.8*mean).height
      XCTAssertEqual(late > early, rising)
      XCTAssertEqual(estimate.pose(at: estimate.began + 2*mean).height, rising ? 0.94 : 0.06, accuracy: 0.001)
      XCTAssertNil(tracker.state.moving)
      XCTAssertEqual(tracker.state.stable, previous)
      XCTAssertEqual(tracker.state.archive.completions.count, count)
      let now = Date()
      tracker.state.account(from: now.addingTimeInterval(-4), to: now, activity: .active, pauseIdle: false)
      XCTAssertGreaterThanOrEqual(tracker.state.elapsed, 4)
      batch(Array(trace.drop { $0.time <= midTrip }))
      XCTAssertEqual(tracker.state.elapsed, 0)
      XCTAssertEqual(tracker.displayedElapsed, 0)
      XCTAssertTrue(app.makeStatusMenu().items.first?.title.contains("00:00") == true)
      XCTAssertTrue(app.item.button?.title.contains("00:00") == true)
      XCTAssertEqual(tracker.positionTitle, rising ? "Standing" : "Sitting")
      XCTAssertTrue(app.item.button?.title.contains(tracker.positionTitle) == true)
      let flight = try XCTUnwrap(tracker.flight)
      XCTAssertEqual(flight.rising, rising)
      XCTAssertEqual(tracker.state.stable, rising ? .standing : .sitting)
      let start = try XCTUnwrap(flight.startHeight)
      let dest = rising ? 1.0 : 0.0
      let mid = flight.began + flight.span/2
      let pose = FlightPose.current(standing: rising, flight: flight, time: mid, reduced: false)
      XCTAssertEqual(pose.height, (start+dest)/2, accuracy: 0.001)
      XCTAssertEqual(pose.tilt < 0, rising)
      let still = FlightPose.current(standing: rising, flight: flight, time: mid, reduced: true)
      XCTAssertEqual(still.height, rising ? 1 : 0)
      XCTAssertEqual(still.tilt, 0)
      let live = try XCTUnwrap(tracker.state.archive.durations)
      let learned = rising ? live.up : live.down
      XCTAssertEqual(learned.count, 1)
      XCTAssertEqual(tracker.averageTravel(rising: rising)!, (mean*2 + learned.seconds)/3, accuracy: 0.00001)
      tracker.correct(tracker.state.stable)
      XCTAssertEqual(tracker.flight?.began, flight.began)
    }
    XCTAssertEqual(tracker.state.archive.completions.count, 2)
    tracker.live()
    XCTAssertNil(tracker.flight)
    let saved = try XCTUnwrap(SessionStore(directory: dir).read(Archive.self, "history.json"))
    XCTAssertEqual(saved.durations?.up.count, 1)
    XCTAssertEqual(saved.durations?.down.count, 1)
    let restored = Tracker(directory: dir, testing: true, makeHardware: { Sensor() })
    restored.live()
    defer { restored.stop() }
    XCTAssertEqual(restored.averageTravel(rising: false), tracker.averageTravel(rising: false))
  }

  func testConfirmedRiseRestartsClockWhenRestoredPostureAlreadySaysStanding() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let clips = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("recordings/desk-trips")
    func clip(_ id: String) throws -> [Sample] { try CSV.load(clips.appendingPathComponent(id + ".csv")) }
    let profile = try CalibrationEngine.directionReference(
      up: ["B", "C"].map { try CalibrationEngine.signature(clip($0)) },
      down: ["A", "D"].map { try CalibrationEngine.signature(clip($0)) }, origin: .hardware)
    let store = SessionStore(directory: dir)
    try store.write(profile, "profile.json")
    var archive = Archive()
    archive.lastPosition = .standing
    try store.write(archive, "history.json")
    let sensor = Sensor()
    let tracker = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    tracker.live()
    defer { tracker.stop() }
    let now = Date()
    tracker.state.account(from: now.addingTimeInterval(-4), to: now, activity: .active, pauseIdle: true)
    tracker.snooze()
    try XCTUnwrap(sensor.deliver)(clip("C"))
    XCTAssertEqual(tracker.state.stable, .standing)
    XCTAssertEqual(tracker.state.elapsed, 0)
    XCTAssertEqual(tracker.state.archive.completions.count, 1)
    XCTAssertEqual(tracker.state.archive.intervals.first?.duration, 4)
    XCTAssertTrue(tracker.notice.isEmpty)
    XCTAssertEqual(tracker.remaining, Double(tracker.settings.standMinutes * 60))
  }

  func testSleepWakeAndLockRestorePositionWithoutAddingTransitionsOrSleepingTime() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let sensor = Sensor()
    let m = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    m.start()
    defer { m.stop() }
    let center = NSWorkspace.shared.notificationCenter
    for p in [Position.sitting, .standing, .unknown] {
      m.correct(p)
      let start = Date()
      m.state.account(from: start, to: start.addingTimeInterval(4), activity: .active, pauseIdle: true)
      let starts = sensor.starts
      center.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
      center.post(name: NSWorkspace.willSleepNotification, object: nil)
      m.live()
      XCTAssertEqual(sensor.starts, starts)
      XCTAssertEqual(m.activity, .sleeping)
      XCTAssertEqual(m.state.elapsed, 0)
      XCTAssertEqual(m.state.position, p)
      center.post(name: NSWorkspace.didWakeNotification, object: nil)
      XCTAssertEqual(sensor.starts, starts)
      center.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
      XCTAssertEqual(sensor.starts, starts + 1)
      XCTAssertEqual(m.state.position, p)
      XCTAssertLessThan(m.state.elapsed, 1)
      XCTAssertTrue(m.state.archive.completions.isEmpty)
    }
  }

  func testMenuClockShowsEverySecondAcross43To46() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let m = Tracker(directory: dir, testing: true, makeHardware: { Sensor() })
    m.start()
    defer { m.stop() }
    m.settings.pauseIdle = false
    m.correct(.sitting)
    let now = Date()
    for i in 0..<14 {
      let start = now.addingTimeInterval(Double(i * 3 - 42))
      m.state.account(from: start, to: start.addingTimeInterval(3), activity: .active, pauseIdle: false)
    }
    let delegate = AppDelegate()
    delegate.model = m
    delegate.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    defer { NSStatusBar.system.removeStatusItem(delegate.item) }
    var titles: [String] = []
    let complete = expectation(description: "Reached 46 seconds")
    m.onTick = {
      delegate.refresh()
      let title = delegate.item.button?.title ?? ""
      if title != titles.last {
        titles.append(title)
        if title == " Sitting  ·  00:46" { complete.fulfill() }
      }
    }
    m.tick()
    wait(for: [complete], timeout: 7)
    XCTAssertEqual(titles, (42...46).map { " Sitting  ·  00:\($0)" })
    m.onTick = nil
  }

  func testIdleAndWakeDuringARecordedDescentDoNotProduceARise() throws {
    let clips = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("recordings/desk-trips")
    func clip(_ id: String) throws -> [Sample] { try CSV.load(clips.appendingPathComponent(id + ".csv")) }
    let profile = try CalibrationEngine.directionReference(
      up: ["B", "C"].map { try CalibrationEngine.signature(clip($0)) },
      down: ["A", "D"].map { try CalibrationEngine.signature(clip($0)) }, origin: .hardware)
    let descent = try clip("D")
    for finishesWhileAway in [true, false] {
      let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: dir) }
      try SessionStore(directory: dir).write(profile, "profile.json")
      let sensor = Sensor()
      let tracker = Tracker(directory: dir, testing: true, makeHardware: { sensor })
      tracker.start()
      defer { tracker.stop() }
      tracker.correct(.standing)
      let send = try XCTUnwrap(sensor.deliver)
      send(Array(descent.prefix { $0.time < 22 }))
      XCTAssertEqual(tracker.menuState, "Lowering")
      tracker.tick(idleSeconds: 301)
      XCTAssertEqual(tracker.menuState, "Away")
      let rest = Array(descent.drop { $0.time < 22 })
      if finishesWhileAway { send(rest) }
      tracker.tick(idleSeconds: 0)
      XCTAssertEqual(tracker.menuState, finishesWhileAway ? "Sitting" : "Lowering")
      if !finishesWhileAway { send(rest) }
      XCTAssertEqual(tracker.menuState, "Sitting")
      XCTAssertEqual(tracker.events.map(\.type), [.descending])
      XCTAssertEqual(tracker.state.archive.completions.count, 1)
    }
  }

  func testReturningFromInputIdleStartsFreshClockAndReminderWithoutLosingHistory() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    for position in [Position.sitting, .standing] {
      let tracker = Tracker(directory: dir.appendingPathComponent(position.rawValue), testing: true)
      let delegate = AppDelegate()
      delegate.model = tracker
      delegate.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      defer { NSStatusBar.system.removeStatusItem(delegate.item) }
      tracker.onTick = { delegate.refresh() }
      defer { tracker.onTick = nil }
      tracker.correct(position)
      tracker.settings.sitMinutes = 1
      tracker.settings.standMinutes = 1
      let start = Date(), uptime = ProcessInfo.processInfo.systemUptime
      func tick(_ second: Int, idle: Double) {
        tracker.tick(at: start.addingTimeInterval(Double(second)), uptime: uptime + Double(second), idleSeconds: idle)
      }
      tick(0, idle: 74)
      for second in 1...45 { tick(second, idle: Double(74 + second)) }
      tracker.snooze()
      let before = tracker.state.elapsed
      let previous = try XCTUnwrap(tracker.state.archive.intervals.last?.session)
      tick(46, idle: 120)
      tick(47, idle: 121)
      XCTAssertTrue(tracker.isAway)
      XCTAssertEqual(delegate.item.button?.title, " Away")
      XCTAssertEqual(tracker.state.elapsed, before)
      tick(48, idle: 0)
      XCTAssertFalse(tracker.isAway)
      XCTAssertEqual(tracker.wakeFrame, 0)
      XCTAssertEqual(delegate.item.button?.title, " " + position.rawValue + "  ·  00:00")
      XCTAssertEqual(tracker.state.elapsed, 0)
      XCTAssertEqual(tracker.remaining, 60)
      XCTAssertTrue(tracker.notice.isEmpty)
      tick(49, idle: 0)
      XCTAssertEqual(tracker.state.elapsed, 1)
      XCTAssertEqual(tracker.wakeFrame, 5)
      XCTAssertEqual(tracker.state.stable, position)
      XCTAssertNotEqual(tracker.state.archive.intervals.last?.session, previous)
      XCTAssertEqual(tracker.state.archive.intervals.reduce(0) { $0 + $1.duration }, before + 1, accuracy: 0.001)
      XCTAssertTrue(tracker.state.archive.completions.isEmpty)
      tick(51, idle: 0)
      XCTAssertNil(tracker.wakeFrame)
      tick(52, idle: 0)
      XCTAssertNil(tracker.wakeFrame)
    }
  }

  func testAwaySettlesOnceFromBothPositionsAndCanWakeMidCrouch() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    for position in [Position.sitting, .standing] {
      let model = Tracker(directory: dir, testing: true)
      model.correct(position)
      let start = Date(), uptime = ProcessInfo.processInfo.systemUptime
      func tick(_ delta: Double, away: Bool) {
        model.tick(at: start.addingTimeInterval(delta), uptime: uptime + delta, idleSeconds: away ? 300 : 0)
      }
      tick(0, away: true)
      XCTAssertEqual(model.settling, SettlingPose(index: 0, standing: position == .standing))
      tick(0.81, away: true)
      XCTAssertEqual(model.settling?.index, 4)
      tick(0.82, away: false)
      XCTAssertNil(model.settling)
      XCTAssertEqual(model.wakeFrame, 0)
      XCTAssertEqual(model.interruptedSettle?.index, 4)
      tick(4, away: true)
      tick(6.22, away: true)
      XCTAssertEqual(model.settling?.index, 11)
      tick(6.5, away: true)
      tick(7, away: true)
      XCTAssertNil(model.settling)
      XCTAssertTrue(model.isAway)
      tick(8, away: false)
      XCTAssertNil(model.interruptedSettle)
      XCTAssertEqual(model.wakeFrame, 0)
      XCTAssertEqual(model.state.stable, position)
    }
  }

  @MainActor func testMenuBarBreakQuietlyReturnsToClockAndClearsOnSnoozeOrPostureChange() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let tracker = Tracker(directory: dir, testing: true)
    let app = AppDelegate()
    app.model = tracker
    app.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    defer { NSStatusBar.system.removeStatusItem(app.item) }
    let button = try XCTUnwrap(app.item.button)
    tracker.settings.sitMinutes = 1
    tracker.settings.standMinutes = 1
    func reachBreak() {
      let now = Date()
      for i in 0..<15 {
        let start = now.addingTimeInterval(Double(4 * i - 60))
        tracker.state.account(from: start, to: start.addingTimeInterval(4), activity: .active, pauseIdle: true)
      }
      tracker.tick(idleSeconds: 0)
    }
    tracker.correct(.sitting)
    reachBreak()
    let first = try XCTUnwrap(tracker.menuBreak)
    app.refresh(at: first.expires - 1)
    XCTAssertTrue(button.title.contains("Stand break"))
    app.refresh(at: first.expires)
    XCTAssertTrue(button.title.contains("Sitting"))
    XCTAssertTrue(button.title.contains("01:00"))
    tracker.correct(.standing)
    XCTAssertNil(tracker.menuBreak)
    tracker.previewBreak(after: .sitting)
    reachBreak()
    let second = try XCTUnwrap(tracker.menuBreak)
    app.refresh(at: second.expires - 1)
    XCTAssertTrue(button.title.contains("Sit break"))
    tracker.snooze()
    XCTAssertNil(tracker.menuBreak)
    XCTAssertEqual(tracker.remaining, 600, accuracy: 0.1)
    tracker.settings.notifications = false
    tracker.correct(.sitting)
    reachBreak()
    XCTAssertNil(tracker.menuBreak)
    XCTAssertTrue(tracker.notice.isEmpty)
  }

  func testStandBreakStretchPlaysOnceWhileTheBubbleHasItsOwnShorterLifetime() throws {
    let reminder = Tracker.MenuBreak(position: .sitting, message: "Stand up", at: 100)
    func cue(_ age: Double) throws -> MenuBreakCue {
      try XCTUnwrap(MenuBreakCue(reminder, at: 100 + age))
    }
    let reaches = try (0..<16).map { try cue(Double($0) / 4).stretch }
    XCTAssertEqual(reaches.first, 0)
    XCTAssertEqual(reaches.max(), 6)
    let peak = try XCTUnwrap(reaches.firstIndex(of: 6))
    XCTAssertEqual(Array(reaches.prefix(through: peak)), reaches.prefix(through: peak).sorted())
    XCTAssertEqual(Array(reaches.dropFirst(peak)), reaches.dropFirst(peak).sorted(by: >))
    XCTAssertEqual(try cue(10).stretch, 0)
    XCTAssertTrue(try cue(4.99).showsBubble)
    XCTAssertFalse(try cue(5).showsBubble)
    XCTAssertNil(MenuBreakCue(reminder, at: 112))
    let sit = try XCTUnwrap(MenuBreakCue(.init(position: .standing, message: "Sit break", at: 100), at: 101))
    XCTAssertTrue(sit.showsBubble)
    XCTAssertTrue(sit.invitesSitting)
    XCTAssertEqual(sit.stretch, 0)
  }

  @MainActor func testStandBreakBubbleIsAnchoredPassiveAndShownOnce() throws {
    let item = NSStatusBar.system.statusItem(withLength: 145)
    defer { NSStatusBar.system.removeStatusItem(item) }
    let button = try XCTUnwrap(item.button)
    button.attributedTitle = NSAttributedString(string: " ↑  Stand break", attributes: [.font: NSFont.menuBarFont(ofSize: 11)])
    let presentation = MenuBreakPresentation(button: button)
    let reminder = Tracker.MenuBreak(position: .sitting, message: "Stand up", at: 100)
    func update(at time: Double, reduced: Bool = false) {
      presentation.update(MenuBreakCue(reminder, at: time), button: button, reduced: reduced, controlsOpen: false)
    }
    let prior = Set(NSApp.windows.map(ObjectIdentifier.init))
    update(at: 100)
    defer { presentation.dismissBubble() }
    let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? NSPanel }.first {
      !prior.contains(ObjectIdentifier($0)) && $0.isVisible
    })
    let anchor = try XCTUnwrap(button.window).convertToScreen(button.convert(button.bounds, to: nil))
    XCTAssertEqual(panel.frame.maxY, anchor.minY - 2, accuracy: 1)
    XCTAssertTrue(panel.ignoresMouseEvents)
    XCTAssertFalse(panel.canBecomeKey)
    XCTAssertFalse(panel.canBecomeMain)
    let title = try XCTUnwrap(button.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue.contains("Stand break") })
    XCTAssertGreaterThan(title.frame.width, 0)
    XCTAssertNotNil(title.layer?.animation(forKey: "breakFade"))
    update(at: 102)
    XCTAssertTrue(panel.isVisible)
    update(at: 105)
    XCTAssertFalse(panel.isVisible)
    XCTAssertFalse(title.isHidden)
    update(at: 112)
    XCTAssertTrue(title.isHidden)
    update(at: 100, reduced: true)
    XCTAssertFalse(title.isHidden)
    XCTAssertNil(title.layer?.animation(forKey: "breakFade"))
    presentation.dismissBubble()
    update(at: 101, reduced: true)
    XCTAssertFalse(NSApp.windows.contains { !prior.contains(ObjectIdentifier($0)) && $0 is NSPanel && $0.isVisible })
  }

  @MainActor func testStandBreakPreviewOnlyChangesTheStatusItem() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let tracker = Tracker(directory: dir, testing: true)
    let app = AppDelegate()
    app.model = tracker
    app.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    defer { NSStatusBar.system.removeStatusItem(app.item) }
    let button = try XCTUnwrap(app.item.button)
    tracker.correct(.standing)
    tracker.settings.notifications = false
    let now = Date()
    tracker.state.account(from: now.addingTimeInterval(-4), to: now, activity: .active, pauseIdle: false)
    tracker.snooze()
    let notice = tracker.notice, elapsed = tracker.state.elapsed, remaining = tracker.remaining
    var time = ProcessInfo.processInfo.systemUptime
    tracker.onTick = { app.refresh(at: time) }
    defer { tracker.onTick = nil }
    for _ in 0..<2 {
      tracker.previewBreak(after: .sitting, at: time)
      XCTAssertEqual(button.title.trimmingCharacters(in: .whitespaces), "↑  Stand break")
      XCTAssertEqual(button.toolTip, "Stand break preview")
      time += 10
    }
    app.refresh(at: time)
    XCTAssertTrue(button.title.contains("Stand break"))
    app.refresh(at: time + 2)
    XCTAssertTrue(button.title.contains("Standing"))
    XCTAssertEqual(tracker.state.elapsed, elapsed)
    XCTAssertEqual(tracker.remaining, remaining)
    XCTAssertEqual(tracker.notice, notice)
    XCTAssertNil(tracker.menuBreak)
    XCTAssertFalse(tracker.settings.notifications)
    XCTAssertTrue(tracker.state.archive.completions.isEmpty)
  }

  @MainActor func testStatusItemKeepsItsWidthWhenSwitchingPositions() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let delegate = AppDelegate()
    delegate.model = Tracker(directory: dir, testing: true)
    delegate.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    defer { NSStatusBar.system.removeStatusItem(delegate.item) }
    let button = try XCTUnwrap(delegate.item.button)
    let cell = try XCTUnwrap(button.cell)
    delegate.model.correct(.sitting)
    delegate.refresh()
    let title = button.attributedTitle
    let dot = (title.string as NSString).range(of: "·")
    XCTAssertNotEqual(dot.location, NSNotFound)
    if dot.location != NSNotFound {
      let before = title.attributedSubstring(from: NSRange(location: dot.location - 2, length: 2))
      let after = title.attributedSubstring(from: NSRange(location: dot.location + 1, length: 2))
      XCTAssertEqual(before.size().width, after.size().width, accuracy: 0.1)
    }
    let sittingWidth = cell.cellSize.width
    delegate.model.correct(.standing)
    delegate.refresh()
    XCTAssertGreaterThan(sittingWidth, 0)
    XCTAssertEqual(cell.cellSize.width, sittingWidth, accuracy: 0.5)
  }

  @MainActor func testStatusClickTogglesControlsWithoutWaitingForAnotherClick() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let delegate = AppDelegate()
    delegate.model = Tracker(directory: dir, testing: true)
    delegate.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    defer { NSStatusBar.system.removeStatusItem(delegate.item) }
    let event = try XCTUnwrap(NSEvent.mouseEvent(
      with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    delegate.refresh()
    RunLoop.main.run(until: Date().addingTimeInterval(0.12))
    var shown = 0
    let observer = NotificationCenter.default.addObserver(forName: NSPopover.willShowNotification,
                                                          object: nil, queue: nil) { _ in shown += 1 }
    defer { NotificationCenter.default.removeObserver(observer) }
    let button = try XCTUnwrap(delegate.item.button)
    let window = try XCTUnwrap(button.window)
    let bounds = window.convertToScreen(button.convert(button.bounds, to: nil))
    let anchor = NSPoint(x: bounds.midX, y: bounds.midY)
    for expected in [1, 1, 2] {
      // The system menu bar can deliver mouse-down globally before forwarding mouse-up.
      delegate.dismissForOutsideClick(at: anchor)
      delegate.handleStatusClick(event)
      RunLoop.main.run(until: Date().addingTimeInterval(0.03))
      XCTAssertEqual(shown, expected)
    }
    delegate.dismissForOutsideClick(at: NSPoint(x: bounds.maxX + 10, y: bounds.midY))
    delegate.handleStatusClick(event)
    RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    XCTAssertEqual(shown, 3, "An outside click dismisses the popover, so the next status click opens it.")
    delegate.handleStatusClick(event)
  }

  @MainActor func testQuickMenuCorrectionsAndPauseSurviveDockReconnectAndRelaunch() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let sensor = Sensor()
    let tracker = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    tracker.start()
    defer { tracker.stop() }
    let oldDelivery = try XCTUnwrap(sensor.deliver)
    let delegate = AppDelegate()
    delegate.model = tracker
    let menu = delegate.makeStatusMenu()
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Standing"))
    XCTAssertEqual(tracker.state.stable, .standing)
    let now = Date()
    tracker.state.account(from: now.addingTimeInterval(-4), to: now, activity: .active, pauseIdle: true)
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Pause tracking"))
    let pausedTime = tracker.state.elapsed
    XCTAssertEqual(delegate.makeStatusMenu().items.first?.title, "Paused  ·  00:04")
    XCTAssertEqual(delegate.makeStatusMenu().item(withTitle: "Standing")?.state, .on)
    XCTAssertFalse(try XCTUnwrap(delegate.makeStatusMenu().item(withTitle: "Sitting")).isEnabled)
    let dock = DeskAccessory(id: "D", name: "Desk")
    tracker.selectDeskDevices([dock])
    tracker.updateDeskAccessories([dock])
    tracker.tick(at: now.addingTimeInterval(120), uptime: ProcessInfo.processInfo.systemUptime + 120, idleSeconds: 0)
    oldDelivery([Sample(0, Vector(0,0,1), nil, .other, .hardware)])
    XCTAssertFalse(tracker.online)
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(tracker.state.elapsed, pausedTime)
    let restoredSensor = Sensor()
    let restored = Tracker(directory: dir, testing: true, makeHardware: { restoredSensor })
    restored.start()
    defer { restored.stop() }
    restored.updateDeskAccessories([dock])
    XCTAssertTrue(restored.trackingPaused)
    XCTAssertEqual(restoredSensor.starts, 0)
    let resumeMenu = delegate.makeStatusMenu()
    resumeMenu.performActionForItem(at: resumeMenu.indexOfItem(withTitle: "Resume tracking"))
    XCTAssertEqual(sensor.starts, 2)
    XCTAssertFalse(tracker.trackingPaused)
    XCTAssertEqual(tracker.state.elapsed, pausedTime)
    XCTAssertEqual(tracker.state.stable, .standing)
    XCTAssertTrue(tracker.state.archive.completions.isEmpty)
  }

  func testInputIdleOnlyRestartsTheTimerAfterAnActualPause() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let tracker = Tracker(directory: dir, testing: true)
    tracker.settings.idleMinutes = 5
    tracker.correct(.sitting)
    let start = Date(), uptime = ProcessInfo.processInfo.systemUptime
    func tick(_ second: Int, idle: Double) {
      tracker.tick(at: start.addingTimeInterval(Double(second)), uptime: uptime + Double(second), idleSeconds: idle)
    }
    tick(0, idle: 298)
    let initial = tracker.state.elapsed
    tick(1, idle: 299)
    tick(2, idle: 0)
    XCTAssertEqual(tracker.state.elapsed, initial + 2)
    tracker.settings.pauseIdle = false
    tick(3, idle: 300)
    tick(4, idle: 301)
    tick(5, idle: 0)
    XCTAssertEqual(tracker.state.elapsed, initial + 5)
    XCTAssertEqual(tracker.state.archive.intervals.count, 1)
    tracker.settings.pauseIdle = true
    tick(6, idle: 300)
    XCTAssertTrue(tracker.pausedForInput)
    tracker.settings.pauseIdle = false
    tick(7, idle: 301)
    XCTAssertFalse(tracker.pausedForInput)
    XCTAssertEqual(tracker.state.elapsed, 0)
    tick(8, idle: 302)
    tick(9, idle: 0)
    XCTAssertEqual(tracker.state.elapsed, 2)
    XCTAssertEqual(tracker.state.archive.intervals.count, 2)
  }

  func testDeskAccessoryGatesStartupRemovalAndReconnection() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let dock = DeskAccessory(id: "1111:0001", name: "Dock audio")
    let other = DeskAccessory(id: "1111:0002", name: "Other audio")
    let sensor = Sensor()
    let model = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    model.correct(.standing)
    model.selectDeskDevices([dock])
    model.start()
    defer { model.stop() }
    XCTAssertTrue(model.awayFromDesk)
    XCTAssertEqual(sensor.starts, 0)
    model.updateDeskAccessories([other])
    XCTAssertEqual(sensor.starts, 0)
    model.updateDeskAccessories([other, dock])
    XCTAssertEqual(sensor.starts, 1)
    let deliver = try XCTUnwrap(sensor.deliver)
    let samples = try CSV.load(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("recordings/desk-trips/A.csv"))
    deliver(Array(samples.prefix(30)))
    XCTAssertTrue(model.online)
    let beforeAway = Date()
    model.state.account(from: beforeAway.addingTimeInterval(-4), to: beforeAway, activity: .active, pauseIdle: true)
    XCTAssertEqual(model.state.elapsed, 4)
    model.updateDeskAccessories([other])
    deliver(samples)
    // Pass the idle time explicitly. The real machine may have been idle long enough to pause tracking.
    model.tick(idleSeconds: 0)
    model.correct(.sitting)
    XCTAssertFalse(model.online)
    XCTAssertTrue(model.events.isEmpty)
    XCTAssertEqual(model.state.elapsed, 0)
    XCTAssertEqual(model.state.stable, .standing)
    XCTAssertTrue(model.state.archive.completions.isEmpty)
    let restored = Tracker(directory: dir, testing: true)
    XCTAssertEqual(restored.settings.selectedDeskDevices, [dock])
    XCTAssertTrue(restored.awayFromDesk)
    model.updateDeskAccessories([dock])
    XCTAssertEqual(sensor.starts, 2)
    XCTAssertEqual(model.wakeFrame, 0)
    XCTAssertFalse(model.awayFromDesk)
    XCTAssertEqual(model.state.stable, .standing)
    XCTAssertEqual(model.state.elapsed, 0)
    XCTAssertEqual(model.state.archive.intervals.reduce(0) { $0 + $1.duration }, 4)
    model.updateDeskAccessories([])
    model.selectDeskDevices([])
    XCTAssertFalse(model.awayFromDesk)
    XCTAssertEqual(sensor.starts, 3)
  }

  func testSetupKeepsTrackingUntilLastSelectedDeviceLeaves() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let sensor = Sensor()
    let m = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    let display = DeskAccessory(id: "display:test", name: "Desk monitor")
    let webcam = DeskAccessory(id: "1111:0002", name: "Desk webcam")
    m.start()
    defer { m.stop() }
    m.updateDeskAccessories([display, webcam])
    m.completeSetup(position: .sitting, sit: 30, stand: 5, pauseIdle: true,
                    devices: [display, webcam], openCalibration: true)
    XCTAssertEqual(m.panel, .calibration)
    XCTAssertFalse(m.calibrating)
    m.updateDeskAccessories([webcam])
    XCTAssertFalse(m.awayFromDesk)
    XCTAssertEqual(sensor.starts, 1)
    m.updateDeskAccessories([])
    XCTAssertTrue(m.awayFromDesk)
    m.updateDeskAccessories([display])
    XCTAssertFalse(m.awayFromDesk)
    XCTAssertEqual(sensor.starts, 2)
    XCTAssertEqual(Tracker(directory: dir, testing: true).settings.selectedDeskDevices, [display, webcam])
  }

  func testSetupPersistsAndLegacyUsersKeepTheirRhythm() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let m = Tracker(directory: dir, testing: true)
    XCTAssertTrue(m.needsSetup)
    XCTAssertEqual(m.settings.sitMinutes, 30)
    XCTAssertEqual(m.settings.standMinutes, 5)
    m.completeSetup(position: .standing, sit: 40, stand: 8, pauseIdle: false, devices: [], openCalibration: false)
    let restored = Tracker(directory: dir, testing: true)
    XCTAssertFalse(restored.needsSetup)
    XCTAssertEqual(restored.settings.standMinutes, 8)
    XCTAssertFalse(restored.settings.pauseIdle)
    XCTAssertEqual(restored.state.stable, .standing)
    restored.correct(.unknown)
    XCTAssertEqual(Tracker(directory: dir, testing: true).state.stable, .unknown)
    let legacy = #"{"deskAccessory":{"id":"1111:0001","name":"CalDigit"},"sitMinutes":50,"standMinutes":10,"idleMinutes":7,"pauseIdle":true,"notifications":false,"sensitivity":1}"#
    try Data(legacy.utf8).write(to: dir.appendingPathComponent("settings.json"))
    let upgraded = Tracker(directory: dir, testing: true)
    XCTAssertFalse(upgraded.needsSetup)
    XCTAssertEqual(upgraded.settings.sitMinutes, 50)
    XCTAssertEqual(upgraded.settings.idleMinutes, 7)
    XCTAssertEqual(upgraded.settings.selectedDeskDevices.map(\.id), ["1111:0001"])
    upgraded.selectDeskDevices([])
    XCTAssertTrue(Tracker(directory: dir, testing: true).settings.selectedDeskDevices.isEmpty)
  }
}

extension LifecycleTests {
  func testFirstSetupLearnsTravelFromOneRoundTripAndRetriesOnlyRejectedTrip() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let sensor = Sensor()
    let tracker = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    tracker.start()
    defer { tracker.stop() }
    let send = try XCTUnwrap(sensor.deliver)
    var t = 100.0
    send([Sample(t, Vector(0, 0, 1), nil, .other, .hardware)])
    tracker.completeSetup(position: .sitting, sit: 30, stand: 5, pauseIdle: true, devices: [], openCalibration: true)
    XCTAssertEqual(tracker.panel, .calibration)
    tracker.beginCalibration()
    XCTAssertEqual(tracker.calibrationMode.trips, 2)
    XCTAssertEqual(tracker.calDirection, .up)
    let clips = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("recordings/desk-trips")
    func trip(_ id: String, capture: Bool = true) throws {
      var frames = try CSV.load(clips.appendingPathComponent(id + ".csv"))
      let base = t + 1.0 / 133 - frames[0].time
      for i in frames.indices { frames[i].time += base }
      t = try XCTUnwrap(frames.last?.time)
      if capture { tracker.beginTrip() }
      send(frames)
      if capture { tracker.finishTrip() }
    }
    try trip("B")
    XCTAssertEqual(tracker.calibrationAttempts.last?.measure.map { $0.speed > 0 }, true)
    try trip("B") // A rise where the descent belongs.
    XCTAssertEqual(tracker.calDirection, .down)
    XCTAssertEqual(tracker.calibrationClips.count, 1)
    XCTAssertFalse(tracker.calNote.isEmpty)
    XCTAssertNotNil(tracker.calibrationAttempts.last?.error)
    XCTAssertNil(try tracker.store.read(Profile.self, "profile.json"))
    try trip("A")
    XCTAssertFalse(tracker.calibrating)
    XCTAssertEqual(tracker.state.stable, .sitting)
    let profile = try XCTUnwrap(tracker.store.read(Profile.self, "profile.json"))
    XCTAssertEqual(profile.signalVersion, 3)
    XCTAssertTrue(profile.validForLiveDirection)
    XCTAssertEqual(profile.up.count, 1)
    XCTAssertEqual(profile.down.count, 1)
    XCTAssertEqual(tracker.calibrationAttempts.count, 3)
    XCTAssertTrue(tracker.state.archive.completions.isEmpty)
    let profileFile = dir.appendingPathComponent("profile.json")
    let original = try Data(contentsOf: profileFile)
    try trip("C", capture: false)
    XCTAssertEqual(tracker.state.stable, .standing)
    try trip("D", capture: false)
    XCTAssertEqual(tracker.state.stable, .sitting)
    XCTAssertEqual(tracker.state.archive.durations?.up.count, 1)
    XCTAssertEqual(tracker.state.archive.durations?.down.count, 1)
    XCTAssertEqual(try Data(contentsOf: profileFile), original)
    let reopened = Tracker(directory: dir, testing: true, makeHardware: { Sensor() })
    reopened.live()
    XCTAssertEqual(reopened.detector.profile?.created, profile.created)
    reopened.stop()
  }

  func testCalibrationStartsWithADescentWhenTheDeskIsStanding() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let sensor = Sensor()
    let tracker = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    tracker.start()
    defer { tracker.stop() }
    sensor.deliver?([Sample(100, Vector(0, 0, 1), nil, .other, .hardware)])
    tracker.correct(.standing)
    tracker.beginCalibration()
    XCTAssertEqual(tracker.calDirection, .down)
    tracker.cancelCalibration()
    tracker.beginCalibration(mode: .presets)
    XCTAssertEqual(tracker.calDirection, .up, "Preset calibration always rises first")
  }

  func testOptionalPresetCalibrationStillRequiresIndependentFourthPair() throws {
    let demo = try CalibrationEngine.demoProfile()
    var examples: [Signature] = []
    for (up, down) in zip(demo.up, demo.down) {
      examples += [up, down]
      XCTAssertNil(try CalibrationMode.presets.profile(for: examples))
    }
    let validation = try [0, 900].map { offset in
      try CalibrationEngine.signature((0..<900).map { Synthetic.sample(index: $0 + offset, start: 0) })
    }
    XCTAssertNil(try CalibrationMode.presets.profile(for: examples + [validation[0]]))
    XCTAssertThrowsError(try CalibrationMode.presets.profile(for: examples + [validation[0], validation[0]]))
    let saved = try XCTUnwrap(CalibrationMode.presets.profile(for: examples + validation))
    XCTAssertTrue(saved.wellFormed)
    XCTAssertFalse(saved.validForLiveDirection)
  }

  func testCancelledCalibrationKeepsOriginalProfileDuringCaptureAndAfterRestart() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let demo = try CalibrationEngine.demoProfile()
    let profile = try CalibrationEngine.train(up: demo.up, down: demo.down, origin: .hardware)
    try SessionStore(directory: dir).write(profile, "profile.json")
    let file = dir.appendingPathComponent("profile.json")
    let original = try Data(contentsOf: file)
    let sensor = Sensor()
    let tracker = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    tracker.start()
    defer { tracker.stop() }
    sensor.deliver?([Sample(100, Vector(0, 0, 1), nil, .other, .hardware)])
    tracker.beginCalibration()
    XCTAssertTrue(tracker.calibrating)
    tracker.beginTrip()
    XCTAssertEqual(try Data(contentsOf: file), original)
    tracker.cancelCalibration()
    XCTAssertEqual(tracker.detector.profile?.created, profile.created)
    tracker.live()
    XCTAssertEqual(tracker.detector.profile?.created, profile.created)
    let reopened = Tracker(directory: dir, testing: true, makeHardware: { Sensor() })
    reopened.start()
    defer { reopened.stop() }
    XCTAssertEqual(reopened.detector.profile?.created, profile.created)
  }

  func testInstanceSecuresLegacyDirectoryAndRejectsSecondWriter() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
    let instance = DesktopInstance()
    try withExtendedLifetime(instance) {
      XCTAssertTrue(try instance.claim(in: dir) {})
      XCTAssertFalse(try DesktopInstance().claim(in: dir) {})
      let mode = try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? NSNumber
      XCTAssertEqual(mode?.intValue, 0o700)
    }
  }

  @MainActor func testReplayImportFailureAndSourceSwitchLeaveHardwareActive() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let tracker = Tracker(directory: dir, testing: true, makeHardware: { Sensor() })
    tracker.start()
    defer { tracker.stop() }
    let file = dir.appendingPathComponent("trip.csv")
    try Data("bad header\n".utf8).write(to: file)
    tracker.replay(file)
    for _ in 0..<100 where tracker.note == "Opening recording…" {
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTAssertTrue(tracker.note.contains("CSV header"))
    XCTAssertEqual(tracker.source, .hardware)
    try CSV.save([Synthetic.sample(index: 1, start: 0)], to: file)
    tracker.replay(file)
    tracker.live()
    try await Task.sleep(nanoseconds: 100_000_000)
    XCTAssertEqual(tracker.source, .hardware)
    tracker.replay(file)
    for _ in 0..<100 where tracker.source != .replay { try await Task.sleep(nanoseconds: 10_000_000) }
    XCTAssertEqual(tracker.source, .replay)
  }
}

extension LifecycleTests {
  func testSupportArchiveIncludesOnlyOptInRelativeMotionAndRecentDiagnostics() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let sensor = Sensor()
    let tracker = Tracker(directory: dir, testing: true, makeHardware: { sensor })
    tracker.live()
    let deliver = try XCTUnwrap(sensor.deliver)
    let sample = Sample(987654321, Vector(0, 0, 1), Vector(1, 2, 3), .other, .hardware)
    deliver([sample])

    let archive = dir.appendingPathComponent("bug report.zip")
    func extract(_ name: String) throws -> URL {
      try tracker.bugReport().write(to: archive)
      let folder = dir.appendingPathComponent(name)
      let zip = Process()
      zip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
      zip.arguments = ["-q", archive.path, "-d", folder.path]
      try zip.run()
      zip.waitUntilExit()
      XCTAssertEqual(zip.terminationStatus, 0)
      return folder
    }

    let without = try extract("without motion")
    XCTAssertEqual(try fm.contentsOfDirectory(atPath: without.path), ["diagnostics.txt"])
    tracker.bugMotion.start(source: tracker.sourceTitle, at: ProcessInfo.processInfo.systemUptime - 1)
    var second = sample
    second.time += 0.05
    deliver([sample, second])
    tracker.correct(.standing)
    tracker.toggleTracking()
    XCTAssertFalse(tracker.bugMotion.recording)
    let withMotion = try extract("with motion")
    XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: withMotion.path)), ["diagnostics.txt", "motion.csv"])
    let data = try CSV.load(withMotion.appendingPathComponent("motion.csv"))
    XCTAssertEqual(data.count, 2)
    XCTAssertEqual(data.first?.time, 0)
    XCTAssertEqual(try XCTUnwrap(data.last?.time), 0.05, accuracy: 0.000001)
    XCTAssertEqual(data.last?.gyro, sample.gyro)
    let log = try String(contentsOf: withMotion.appendingPathComponent("diagnostics.txt"), encoding: .utf8)
    XCTAssertTrue(log.contains("Manual position: Standing"))
    XCTAssertTrue(log.contains("Tracking paused"))
    XCTAssertFalse(log.contains(dir.path))
    XCTAssertFalse(log.contains("987654321"))
  }

  func testSupportMotionStopsAtDeadlineOrClockDiscontinuity() {
    let motion = BugMotion()
    let frame = Sample(500, Vector(0, 0, 1), nil, .other, .hardware)
    motion.start(source: "Test", at: 12)
    motion.append(frame, uptime: 11)
    XCTAssertTrue(motion.samples.isEmpty)
    motion.append(frame, uptime: 12)
    motion.append(frame, uptime: 13)
    XCTAssertFalse(motion.recording)
    XCTAssertEqual(motion.samples.count, 1)
    motion.start(source: "Test", at: 20)
    motion.expire(at: 50)
    motion.append(frame, uptime: 51)
    XCTAssertFalse(motion.recording)
    XCTAssertTrue(motion.samples.isEmpty)
  }
}
