import Foundation

package enum Position: String, Codable {
  case sitting = "Sitting"
  case standing = "Standing"
  case movingUp = "Moving up"
  case movingDown = "Moving down"
  case unknown = "Unknown"
  package var confirmed: Bool { self == .sitting || self == .standing }
}
package enum Activity: String, Codable {
  case active = "Active"
  case idle = "Idle"
  case locked = "Locked"
  case sleeping = "Sleeping"

  package func countsTime(pauseIdle: Bool) -> Bool {
    self == .active || (self == .idle && !pauseIdle)
  }
}
package struct DeskAccessory: Identifiable, Codable, Equatable {
  package let id: String, name: String
  package init(id: String, name: String) { self.id = id; self.name = name }
}
package struct Preferences: Codable {
  private var deskAccessory: DeskAccessory? // Existing single-device preference.
  private var deskDevices: [DeskAccessory]?
  package var selectedDeskDevices: [DeskAccessory] {
    get { deskDevices ?? deskAccessory.map { [$0] } ?? [] }
    set { deskDevices = newValue; deskAccessory = nil }
  }
  package var sitMinutes = 30, standMinutes = 5, idleMinutes = 2
  package var trackingPaused: Bool?
  package var finishedSetup: Bool?
  package var pauseIdle = true, notifications = true
  package var sensitivity = 1.0
  /// Stored as text so a frequency added by a later version doesn't make older settings unreadable.
  private var updateCheck: String?
  package var updateFrequency: UpdateFrequency {
    get { updateCheck.flatMap(UpdateFrequency.init(rawValue:)) ?? .weekly }
    set { updateCheck = newValue.rawValue }
  }
  package var lastUpdateCheck: Date?
  package var skippedVersion: String?
  /// Newest release the last check found, so a relaunch can show it again without waiting a whole interval.
  package var availableVersion: String?
  package var pendingUpdate: PendingUpdate?
  package init() {}

  package func withinControlRanges() -> Self {
    var result = self
    result.sitMinutes = min(240, max(1, sitMinutes))
    result.standMinutes = min(120, max(1, standMinutes))
    result.idleMinutes = min(60, max(1, idleMinutes))
    result.sensitivity = min(1.5, max(0.65, sensitivity))
    return result
  }
}
package enum ActivityMonitor {
  package static func state(idleSeconds: Double, threshold: Int, locked: Bool, sleeping: Bool)
    -> Activity
  {
    if sleeping { return .sleeping }
    if locked { return .locked }
    return idleSeconds >= Double(threshold) * 60 ? .idle : .active
  }
}
package struct IntervalRecord: Codable, Identifiable {
  package var id = UUID()
  package var session: UUID, start: Date, end: Date, position: Position
  package var duration: Double { max(0, end.timeIntervalSince(start)) }
}
package struct TripDurations: Codable {
  package var seconds = 0.0
  package var count = 0
  package init() {}
  mutating func add(_ duration: Double) {
    seconds += duration
    count += 1
  }
}
package struct DeskDurations: Codable {
  package let profileDate: Date
  package var up = TripDurations(), down = TripDurations()
}
package struct Archive: Codable {
  package var durations: DeskDurations?
  package var intervals: [IntervalRecord] = []
  package var completions: [Date] = []
  package var lastConfirmed: Position?
  package var lastPosition: Position?
  package init() {}
}
package struct DaySummary {
  package var sitting = 0.0, standing = 0.0, longest = 0.0, transitions = 0
  package var timeline: [IntervalRecord] = []
}
package struct DeskStateManager {
  package private(set) var stable = Position.unknown
  package var moving: Position?
  package var position: Position { moving ?? stable }
  package private(set) var elapsed = 0.0
  package private(set) var archive: Archive
  private var session = UUID()
  private var lastDirectionEvent: UUID?
  package init(archive: Archive = Archive(), restorePosition: Bool = false) {
    self.archive = archive
    if restorePosition {
      let previous = archive.lastPosition ?? archive.lastConfirmed ?? .unknown
      stable = previous.confirmed ? previous : .unknown
    }
  }
  package mutating func recordTravel(_ event: Detection, profile: Profile) {
    guard event.features.duration.isFinite, event.features.duration > 0 else { return }
    let rising: Bool
    switch event.type {
    case .ascending, .descending:
      guard profile.directionOnly == true, event.confidence >= TransitionDetector.directionThreshold else { return }
      rising = event.type == .ascending
    case .up, .down:
      guard profile.directionOnly != true, event.confidence >= 0.79 else { return }
      rising = event.type == .up
    default: return
    }
    if archive.durations?.profileDate != profile.created {
      archive.durations = DeskDurations(profileDate: profile.created)
    }
    if rising { archive.durations?.up.add(event.features.duration) }
    else { archive.durations?.down.add(event.features.duration) }
  }
  package mutating func restartSession() {
    moving = nil
    restartSessionTimer()
    archive.lastPosition = stable
  }
  package mutating func restartSessionTimer() {
    elapsed = 0
    session = UUID()
  }
  package mutating func set(_ p: Position, automatic: Bool = false, at now: Date = Date()) {
    moving = nil
    archive.lastPosition = p
    if p == stable && !automatic { return }
    stable = p
    restartSessionTimer()
    if p.confirmed {
      archive.lastConfirmed = p
      if automatic { archive.completions.append(now) }
    }
  }
  /// True when a newly confirmed trip starts a timed session.
  @discardableResult
  package mutating func apply(_ e: Detection, directionOnly: Bool = false, at now: Date = Date()) -> Bool {
    if directionOnly {
      guard e.id != lastDirectionEvent, e.confidence >= TransitionDetector.directionThreshold else { return false }
      switch e.type {
      case .ascending: set(.standing, automatic: true, at: now)
      case .descending: set(.sitting, automatic: true, at: now)
      default: return false
      }
      lastDirectionEvent = e.id
      return true
    }
    moving = nil
    guard (e.type == .up || e.type == .down), e.confidence >= 0.79 else { return false }
    set(e.type == .up ? .standing : .sitting, automatic: true, at: now)
    return true
  }
  package mutating func account(from: Date, to: Date, activity: Activity, pauseIdle: Bool) {
    let dt = to.timeIntervalSince(from)
    guard dt > 0, dt <= 5, activity.countsTime(pauseIdle: pauseIdle)
    else { return }
    elapsed += dt
    guard stable.confirmed else { return }
    if let i = archive.intervals.indices.last, archive.intervals[i].session == session,
      abs(archive.intervals[i].end.timeIntervalSince(from)) < 0.001
    {
      archive.intervals[i].end = to
    } else {
      archive.intervals.append(
        IntervalRecord(session: session, start: from, end: to, position: stable))
    }
  }
  package func summary(on day: Date, calendar: Calendar = .current) -> DaySummary {
    guard let range = calendar.dateInterval(of: .day, for: day) else { return DaySummary() }
    var result = DaySummary()
    for var i in archive.intervals where i.start < range.end && i.end > range.start {
      i.start = max(i.start, range.start)
      i.end = min(i.end, range.end)
      result.timeline.append(i)
      if i.position == .sitting {
        result.sitting += i.duration
        result.longest = max(result.longest, i.duration)
      }
      if i.position == .standing { result.standing += i.duration }
    }
    result.transitions = archive.completions.filter { $0 >= range.start && $0 < range.end }.count
    return result
  }
}
package struct ReminderEngine {
  private var nextAllowed: Double = 0
  package init() {}
  package mutating func reset() { nextAllowed = 0 }
  package mutating func snooze(elapsed: Double, minutes: Int) {
    nextAllowed = elapsed + 60 * Double(minutes)
  }
  package func remaining(position: Position, elapsed: Double, settings: Preferences) -> Double {
    let limit = 60 * Double(position == .standing ? settings.standMinutes : settings.sitMinutes)
    return max(0, max(limit, nextAllowed) - elapsed)
  }
  package mutating func poll(
    position: Position, elapsed: Double, activity: Activity, settings: Preferences
  ) -> String? {
    guard activity == .active, position != .movingUp, position != .movingDown,
      remaining(position: position, elapsed: elapsed, settings: settings) == 0
    else { return nil }
    snooze(elapsed: elapsed, minutes: 10)
    switch position {
    case .standing: return "Your standing interval is complete. Change position when comfortable."
    case .sitting: return "Time for a break. Stand, stretch or take a short walk."
    default: return "Time for a movement break. Your desk position is unknown."
    }
  }
}
package struct SessionStore {
  package let directory: URL
  package init(directory: URL) { self.directory = directory }
  package func read<T: Decodable>(_ type: T.Type, _ name: String) throws -> T? {
    let url = directory.appendingPathComponent(name)
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    return try JSONDecoder().decode(type, from: Data(contentsOf: url))
  }
  package func write<T: Encodable>(_ value: T, _ name: String) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = try JSONEncoder().encode(value)
    try data.write(to: directory.appendingPathComponent(name), options: .atomic)
  }
}
