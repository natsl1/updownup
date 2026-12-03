import AppKit
import CoreGraphics
import DeskCore
import ServiceManagement
import SwiftUI

enum Panel: String {
  case today = "Today"
  case setup = "Set up updownup"
  case diagnostics = "Diagnostics"
  case history = "History"
  case settings = "Settings"
}
func clockText(_ value: Double, padMinutes: Bool = false) -> String {
  let s = Int(max(0, value))
  return s >= 3600
    ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    : String(format: padMinutes ? "%02d:%02d" : "%d:%02d", s / 60, s % 60)
}
enum CalibrationMode {
  case direction, presets
  /// Direction tracking measures travel from velocity, so one rise and one descent suffice.
  var trips: Int { self == .direction ? 2 : 8 }

  func profile(for clips: [Signature]) throws -> Profile? {
    let up = stride(from: 0, to: clips.count, by: 2).map { clips[$0] }
    let down = stride(from: 1, to: clips.count, by: 2).map { clips[$0] }
    switch self {
    case .direction:
      // Direction trips may start from either height. Group them by measured travel.
      let rises = clips.filter { ($0.travel?.speed ?? 0) > 0 }
      let descents = clips.filter { ($0.travel?.speed ?? 0) < 0 }
      return try CalibrationEngine.travelProfile(up: rises, down: descents)
    case .presets:
      guard clips.count == 6 || clips.count == trips else { return nil }
      let trained = try CalibrationEngine.train(up: Array(up.prefix(3)), down: Array(down.prefix(3)), origin: .hardware)
      guard clips.count == trips else { return nil }
      try CalibrationEngine.validate(trained, up: up[3], down: down[3])
      return Profile(validating: trained, at: Date())
    }
  }
}

final class Tracker: ObservableObject {
  @Published var panel = Panel.today
  private(set) var needsSetup = false
  @Published var settings = Preferences() {
    didSet {
      if oldValue.notifications && !settings.notifications {
        breakPreview = nil
        notice = ""
        onTick?()
      }
      persistSettings()
    }
  }
  @Published var note = ""
  struct MenuBreak {
    let position: Position
    static let duration = 12.0
    let started: Double
    var expires: Double { started + Self.duration }
    let message: String

    init(position: Position, message: String, at time: Double) {
      self.position = position
      self.message = message
      started = time
    }

    var title: String {
      switch position {
      case .sitting: return "↑  Stand break"
      case .standing: return "↓  Sit break"
      default: return "◇  Move break"
      }
    }
  }
  @Published private(set) var menuBreak: MenuBreak?
  private var breakPreview: MenuBreak?

  func previewBreak(after position: Position, at time: Double = ProcessInfo.processInfo.systemUptime) {
    breakPreview = MenuBreak(position: position, message: position == .standing ? "Sit break preview" : "Stand break preview", at: time)
    onTick?()
  }

  func visibleMenuBreak(at time: Double) -> MenuBreak? {
    if let preview = breakPreview, time < preview.expires { return preview }
    return menuBreak.flatMap { time < $0.expires ? $0 : nil }
  }

  @Published var notice = "" {
    didSet { menuBreak = nil }
  }
  @Published var loginStatus = ""
  @Published var label = DeskCore.Label.other
  @Published var scenario = "Normal input"
  var state = DeskStateManager(), reminder = ReminderEngine()
  var processor = SignalProcessor(), detector: TransitionDetector = {
    var d = TransitionDetector()
    d.travelMode = true
    return d
  }()
  var source = Source.hardware, origin = Origin.hardware,
    status = "Connecting to the motion sensors"
  var activity = Activity.active, online = false, events: [Detection] = [],
    chart: [FeatureFrame] = [], rate = 0.0
  private(set) var pausedForInput = false
  @Published var evaluationMode = false
  var markedStart: Double?, markedStop: Double?
  var trialDirectory: URL?
  var raw: [Sample]?, recordingLabel = DeskCore.Label.other
  private(set) var calibrationMode = CalibrationMode.direction
  /// Direction calibration starts from the desk's current height. Preset calibration always rises first.
  private(set) var calibrationStartsUp = true
  /// Every saved trip of the current calibration, kept for the problem report.
  struct CalibrationAttempt {
    let direction: DeskCore.Label
    let measure: TravelMeasure?
    let error: String?
    let file: String
    let at: Date
  }
  private(set) var calibrationAttempts: [CalibrationAttempt] = []
  /// Folder holding this calibration's raw trip recordings.
  var calibrationFolder: URL { recordings.appendingPathComponent("calibration/\(calRun)") }
  var calibrationClips: [Signature] = [], calibrating = false, calCapture: [Sample]?, calNote = "",
    calRun = ""
  @Published private(set) var travelHint: Position?
  var displayedPosition: Position { travelHint ?? state.position }
  var positionTitle: String {
    switch displayedPosition {
    case .movingUp: return "Rising"
    case .movingDown: return "Lowering"
    default: return displayedPosition.rawValue
    }
  }
  var displayedElapsed: Double? { upwardPreview == nil ? state.elapsed : nil }
  var upwardPreview: Bool? {
    switch displayedPosition {
    case .movingUp: return true
    case .movingDown: return false
    default: return nil
    }
  }
  @Published private(set) var flight: DeskFlight?
  var onTick: (() -> Void)?
  var displaySignals = false
  let bugMotion = BugMotion()
  private(set) var reportLog: [(time: Double, message: String)] = []
  private func logEvent(_ message: String, at time: Double = ProcessInfo.processInfo.systemUptime) {
    if reportLog.count == 60 { reportLog.removeFirst() }
    reportLog.append((time, message))
  }
  let store: SessionStore
  private lazy var demoProfile = try? CalibrationEngine.demoProfile()
  private var liveProfile: Profile?, liveArchive = Archive(),
    storageReady = false
  /// The last trip rejected for an unfamiliar speed or distance. If the user then sets the
  /// position it pointed to, the trip becomes a confirmed example in the profile.
  private var rejectedTrip: (signature: Signature, rising: Bool, at: Double)?
  /// Events the live detector reported while a calibration trip was recording.
  private var calLiveEvents: [Detection] = []
  static let correctionWindow = 120.0
  private var sensor: SensorProvider?, generation = 0, tickTimer: Timer?
  private var lastDate = Date(), lastTick = ProcessInfo.processInfo.systemUptime,
    lastDelivery = 0.0, lastFlush = 0.0, lastPaint = 0.0
  private var sleeping = false, locked = false, reconnect = false
  private var lastSampleTime: Double?, rateStart = 0.0, rateCount = 0, chartStamp = 0.0
  private var subscriptions: [(NotificationCenter, NSObjectProtocol)] = []
  private let makeHardware: () -> SensorProvider
  private let isTest: Bool
  init(directory: URL, testing: Bool = false, makeHardware: @escaping () -> SensorProvider = {
    let helper = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("desk-sensor")
    return HardwareProvider(helper: helper)
  }) {
    self.makeHardware = makeHardware
    store = SessionStore(directory: directory)
    isTest = testing
    do {
      liveArchive = try store.read(Archive.self, "history.json") ?? Archive()
      let savedSettings = try store.read(Preferences.self, "settings.json")
      settings = (savedSettings ?? Preferences()).withinControlRanges()
      if let p = try store.read(Profile.self, "profile.json"), p.origin == .hardware,
        p.validForLiveDirection || p.wellFormed
      {
        liveProfile = p
      }
      // Setup now records the chosen position before it finishes, so a saved position alone
      // does not mean setup is complete.
      needsSetup = !(settings.finishedSetup ?? (savedSettings != nil || liveProfile != nil))
      storageReady = true
    } catch {
      note =
        "Local data could not be read. Writes paused to preserve the files. "
        + error.localizedDescription
    }
    state = DeskStateManager(archive: liveArchive, restorePosition: true)

  }
  @Published private(set) var accessories: [DeskAccessory] = []
  var isAway: Bool { pausedForInput || awayFromDesk }
  var trackingPaused: Bool { settings.trackingPaused == true }
  var canSetPosition: Bool { !trackingPaused && !awayFromDesk && !calibrating }
  var menuState: String { trackingPaused ? "Paused" : isAway ? "Away" : positionTitle }
  @Published private(set) var settling: SettlingPose?
  private(set) var interruptedSettle: SettlingPose?
  private var settleBegan: Double?
  private var settleStanding = false
  private(set) var restTick: Int?
  @Published private(set) var wakeFrame: Int?
  private(set) var wakeBegan: Double?
  private var previouslyAway = false
  @Published private(set) var standingLeg: StandingLeg?
  private(set) var standingStop = 0.0

  private func updateStandingWalk(at time: Double) {
    let stable = state.stable == .standing && upwardPreview == nil
    let inFlight = flight.map { $0.expected != nil || time < $0.began + $0.span } ?? false
    if stable && !inFlight && !isAway && !sleeping && !locked && !trackingPaused &&
        activity == .active && wakeFrame == nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      if let leg = standingLeg, time < leg.end { return }
      var random = SystemRandomNumberGenerator()
      standingLeg = StandingLeg(from: standingLeg?.to ?? standingStop, at: time, using: &random)
    } else if let leg = standingLeg {
      standingStop = leg.frame(at: time).offset
      standingLeg = nil
    } else if !stable && !inFlight {
      standingStop = 0
    }
  }

  private func updateRestAnimation(at time: Double) {
    let away = isAway
    if sleeping || locked || trackingPaused {
      settleBegan = nil
      wakeBegan = nil
    } else if away && !previouslyAway {
      settleStanding = state.stable == .standing
      let gaitTick = wakeBegan.map { (restTick ?? 0) + Int(max(0, time - $0 - WakePose.duration) * 5) } ?? Int(time * 5)
      restTick = settleStanding ? nil : gaitTick
      interruptedSettle = nil
      settleBegan = time
      wakeBegan = nil
    } else if !away && previouslyAway {
      interruptedSettle = settleBegan.flatMap { SettlingPose.frame(elapsed: time - $0) }
        .flatMap { $0 < 10 ? SettlingPose(index: $0, standing: settleStanding) : nil }
      settleBegan = nil
      wakeBegan = time
    }
    let next = settleBegan.flatMap { SettlingPose.frame(elapsed: time - $0) }
      .map { SettlingPose(index: $0, standing: settleStanding) }
    if settling != next { settling = next }
    previouslyAway = away
    let frame = wakeBegan.flatMap { WakePose.frame(elapsed: time - $0) }
    if frame != wakeFrame { wakeFrame = frame }
    updateStandingWalk(at: time)
  }

  private var accessoryMonitor: DeskAccessories?
  var awayFromDesk: Bool {
    let selected = settings.selectedDeskDevices
    guard source == .hardware && !selected.isEmpty else { return false }
    return !selected.contains { saved in accessories.contains { $0.id == saved.id } }
  }

  func selectDeskDevices(_ devices: [DeskAccessory]) {
    let wasAway = awayFromDesk
    settings.selectedDeskDevices = devices
    applyDeskConnection(wasAway: wasAway)
  }
  func updateDeskAccessories(_ devices: [DeskAccessory]) {
    guard devices != accessories else { return }
    let wasAway = awayFromDesk
    accessories = devices
    applyDeskConnection(wasAway: wasAway)
  }
  private func applyDeskConnection(wasAway: Bool) {
    guard sensor != nil, wasAway != awayFromDesk else { return }
    if trackingPaused {
      updateRestAnimation(at: ProcessInfo.processInfo.systemUptime)
      onTick?()
      return
    }
    if awayFromDesk {
      generation += 1
      sensor?.stop()
      lost("Desk accessory disconnected")
      saveHistory()
    } else if !sleeping && !locked {
      live()
    }
    updateRestAnimation(at: ProcessInfo.processInfo.systemUptime)
    onTick?()
  }
  var remaining: Double {
    reminder.remaining(position: state.stable, elapsed: state.elapsed, settings: settings)
  }
  func averageTravel(rising: Bool) -> Double? {
    guard let profile = detector.profile else { return nil }
    let seeds = rising ? profile.up : profile.down
    var total = seeds.reduce(0.0) { $0 + $1.duration }
    var count = seeds.count
    if source == .hardware, let times = state.archive.durations, times.profileDate == profile.created {
      let live = rising ? times.up : times.down
      total += live.seconds
      count += live.count
    }
    return count > 0 && total > 0 ? total / Double(count) : nil
  }
  private(set) var replayStart: Double?
  var sourceTitle: String { source == .replay ? "Replay · \(origin.rawValue)" : source.rawValue }
  var profileTitle: String {
    if detector.profile?.directionOnly == true { return "Direction tracking" }
    if detector.profile?.replayOnly == true { return "Replay-only reference" }
    return detector.profile == nil ? "Calibration needed" : "Profile ready"
  }
  var recordings: URL { store.directory.appendingPathComponent("Recordings") }
  func start(demo: Bool = false) {
    listen()
    if !isTest {
      accessoryMonitor = DeskAccessories { [weak self] in self?.updateDeskAccessories($0) }
      accessoryMonitor?.start()
      locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
    if demo { switchSource(TimedProvider(), origin: .synthetic) } else { live() }
    updateRestAnimation(at: ProcessInfo.processInfo.systemUptime)
    // Sample within each displayed second so callback jitter cannot cross two boundaries.
    let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
    t.tolerance = 0.02
    RunLoop.main.add(t, forMode: .common)
    tickTimer = t
  }
  private func listen() {
    func add(_ center: NotificationCenter, _ name: Notification.Name, _ f: @escaping () -> Void) {
      let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in f() }
      subscriptions.append((center, token))
    }
    let ws = NSWorkspace.shared.notificationCenter
    let dist = DistributedNotificationCenter.default()
    add(ws, NSWorkspace.willSleepNotification) { [weak self] in self?.suspend(sleep: true) }
    add(ws, NSWorkspace.didWakeNotification) { [weak self] in self?.resume(sleep: true) }
    add(ws, NSWorkspace.sessionDidResignActiveNotification) { [weak self] in
      self?.suspend(sleep: false)
    }
    add(ws, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in
      self?.resume(sleep: false)
    }
    add(dist, .init("com.apple.screenIsLocked")) { [weak self] in self?.suspend(sleep: false) }
    add(dist, .init("com.apple.screenIsUnlocked")) { [weak self] in self?.resume(sleep: false) }
  }
  private func suspend(sleep: Bool) {
    tick()
    if sleep { sleeping = true } else { locked = true }
    if source == .hardware && !reconnect && !trackingPaused {
      generation += 1
      sensor?.stop()
      reconnect = true
      lost("Monitoring paused")
      saveHistory()
    }
    tick()
  }
  private func resume(sleep: Bool) {
    if sleep { sleeping = false } else { locked = false }
    lastDate = Date()
    lastTick = ProcessInfo.processInfo.systemUptime
    if !locked && !sleeping && reconnect && !trackingPaused {
      reconnect = false
      live()
    }
    tick()
  }
  func live() {
    switchSource(makeHardware(), origin: .hardware)
  }
  func demo() { switchSource(TimedProvider(), origin: .synthetic) }
  func replay() {
    let open = NSOpenPanel()
    open.allowedContentTypes = [.commaSeparatedText]
    open.allowsMultipleSelection = false
    open.begin { [weak self] response in
      guard response == .OK, let file = open.url else { return }
      self?.replay(file)
    }
  }
  func replay(_ file: URL) {
    replayLoad?.cancel()
    note = "Opening recording…"
    let loader = Task.detached(priority: .userInitiated) { () throws -> ([Sample], Profile?) in
      let samples = try CSV.load(file)
      let referenceURL = file.deletingLastPathComponent().appendingPathComponent("replay-profile.json")
      guard FileManager.default.fileExists(atPath: referenceURL.path) else { return (samples, nil) }
      let folder = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
      guard referenceURL.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path == folder.path else {
        throw Failure("Keep the replay reference beside the recording.")
      }
      let profile = try RecordingInput.json(Profile.self, at: referenceURL)
      guard profile.validForReplay, profile.origin == samples[0].origin else {
        throw Failure("Invalid replay reference for this recording.")
      }
      return (samples, profile)
    }
    replayLoad = loader
    Task { @MainActor [weak self] in
      let result = await loader.result
      guard !loader.isCancelled, let self else { return }
      replayLoad = nil
      do {
        let (samples, reference) = try result.get()
        note = ""
        switchSource(TimedProvider(recording: samples), origin: samples[0].origin, replayReference: reference)
      } catch { note = error.localizedDescription }
    }
  }

  private var replayLoad: Task<([Sample], Profile?), Error>?
  private func cancelImport() {
    guard let replayLoad else { return }
    replayLoad.cancel()
    self.replayLoad = nil
    note = ""
  }
  private func switchSource(_ next: SensorProvider, origin: Origin, replayReference: Profile? = nil)
  {
    bugMotion.stop()
    logEvent("Source selected: \(next.source.rawValue)")
    cancelImport()
    if raw != nil { finishRecording() }
    if source == .hardware {
      liveArchive = state.archive
      saveHistory()
    }
    generation += 1
    sensor?.stop()
    cancelCalibration()
    processor = SignalProcessor()
    travelHint = nil
    flight = nil
    source = next.source
    self.origin = origin
    sensor = next
    let reference = source == .replay ? replayReference : nil
    detector = TransitionDetector(
      profile: reference ?? (origin == .hardware ? liveProfile : demoProfile))
    // Live desks use the vibration-free travel detector unless an older profile is loaded.
    detector.travelMode = origin == .hardware
    state = DeskStateManager(archive: source == .hardware ? liveArchive : Archive(),
                             restorePosition: source == .hardware)
    reminder.reset()
    notice = ""
    chart = []
    replayStart = nil
    events = []
    online = false
    rate = 0
    chartStamp = 0
    lastSampleTime = nil
    rateCount = 0
    lastDate = Date()
    lastTick = ProcessInfo.processInfo.systemUptime
    startCurrentSensor()
  }

  private func startCurrentSensor() {
    guard let sensor else { return }
    if trackingPaused {
      status = "Tracking paused"
      objectWillChange.send()
      return
    }
    status = "Waiting for samples"
    if source == .hardware && (sleeping || locked) {
      reconnect = true
      status = "Monitoring paused"
      objectWillChange.send()
      return
    }
    if awayFromDesk {
      status = "Desk accessory disconnected"
      objectWillChange.send()
      return
    }
    let activeGeneration = generation
    sensor.start(
      batch: { [weak self] frames in
        guard let self, self.generation == activeGeneration else { return }
        self.receive(frames)
      },
      ended: { [weak self] message in
        guard let self, self.generation == activeGeneration else { return }
        self.lost(message)
      })
    objectWillChange.send()
  }
  // MARK: Updates

  let updater = AppUpdater()
  enum UpdateOutcome: Equatable {
    case installed(String)
    case failed(from: String, to: String)
  }
  /// Result of an update that quit and relaunched the app, shown at the top of Settings.
  @Published var updateOutcome: UpdateOutcome?
  /// Reads and clears the marker saved before an update quit the app. Returns true when there was one.
  func finishPendingUpdate() -> Bool {
    guard !isTest, let pending = settings.pendingUpdate, let current = updater.currentVersion else { return false }
    var prefs = settings
    prefs.pendingUpdate = nil
    if current == pending.to {
      prefs.availableVersion = nil
      updateOutcome = .installed(current)
      logEvent("Updated from \(pending.from) to \(current)")
    } else {
      updateOutcome = .failed(from: current, to: pending.to)
      logEvent("Update to \(pending.to) didn't finish; still \(current)")
    }
    settings = prefs
    return true
  }
  private var updateTimer: Timer?
  /// Checks at launch if due, then hourly while open so weekly and longer intervals don't wait for a relaunch.
  func startUpdateChecks() {
    guard !isTest, updater.currentVersion != nil, updateTimer == nil else { return }
    updater.willRelaunch = { [weak self] version in
      guard let self, let from = updater.currentVersion else { return }
      settings.pendingUpdate = version.map { PendingUpdate(from: from, to: $0, started: Date()) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.checkForUpdatesIfDue(atLaunch: true) }
    let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.checkForUpdatesIfDue(atLaunch: false) }
    t.tolerance = 300
    RunLoop.main.add(t, forMode: .common)
    updateTimer = t
  }
  /// A release found by an earlier check is looked up again at launch, whatever the interval, so its
  /// banner comes back after a relaunch. Checks are otherwise as often as the chosen frequency.
  private func checkForUpdatesIfDue(atLaunch: Bool) {
    let waiting = atLaunch && settings.updateFrequency != .never && settings.availableVersion.map {
      $0 != settings.skippedVersion && UpdateVersion.isNewer($0, than: updater.currentVersion ?? $0)
    } == true
    guard waiting || settings.updateFrequency.isDue(now: Date(), lastCheck: settings.lastUpdateCheck, atLaunch: atLaunch)
    else { return }
    checkForUpdates(userInitiated: false)
  }
  func checkForUpdates(userInitiated: Bool = true) {
    updater.check(userInitiated: userInitiated, skipping: userInitiated ? nil : settings.skippedVersion) { [weak self] latest in
      guard let self else { return }
      var prefs = settings
      prefs.lastUpdateCheck = Date()
      let newer = updater.currentVersion.map { UpdateVersion.isNewer(latest, than: $0) } ?? false
      prefs.availableVersion = newer ? latest : nil
      settings = prefs
    }
  }
  func skipUpdate() {
    guard let version = updater.release?.version else { return }
    settings.skippedVersion = version
    updater.dismiss()
  }

  func toggleTracking() {
    let pause = !trackingPaused
    logEvent(pause ? "Tracking paused" : "Tracking resumed")
    bugMotion.stop()
    if pause {
      tick()
      cancelImport()
      if raw != nil { finishRecording() }
      if calibrating { cancelCalibration() }
      generation += 1
      sensor?.stop()
      detector.reset()
      processor = SignalProcessor()
      chart = []
      chartStamp = -.infinity
      travelHint = nil
      flight = nil
      state.moving = nil
      online = false
      lastSampleTime = nil
      rateCount = 0
      rate = 0
      notice = ""
      status = "Tracking paused"
      saveHistory()
    }
    settings.trackingPaused = pause
    lastDate = Date()
    lastTick = ProcessInfo.processInfo.systemUptime
    if !pause {
      reconnect = false
      startCurrentSensor()
    }
    updateRestAnimation(at: lastTick)
    onTick?()
  }

  private func lost(_ reason: String) {
    bugMotion.stop()
    switch reason {
    case "Desk accessory disconnected", "Monitoring paused", "Sample stream stalled": logEvent(reason)
    case _ where reason.contains("No readable accelerometer"): logEvent("No readable accelerometer")
    default: logEvent("Sensor stream ended")
    }
    online = false
    status = reason
    invalidate(keepPosition: source == .hardware)
    rate = 0
    if raw != nil { finishRecording() }
    if calibrating {
      cancelCalibration()
      calNote = "Capture interrupted. Start calibration again."
    }
    objectWillChange.send()
  }
  private func invalidate(keepPosition: Bool = false) {
    chart.removeAll(keepingCapacity: true)
    chartStamp = -.infinity
    processor = SignalProcessor()
    detector.reset()
    travelHint = nil
    flight = nil
    lastSampleTime = nil
    rateCount = 0
    reminder.reset()
    if keepPosition { state.restartSession() } else { state.set(.unknown) }
    notice = ""
  }
  private func receive(_ frames: [Sample]) {
    guard !frames.isEmpty else { return }
    if !online { logEvent("Sensor stream started") }
    if source == .replay && replayStart == nil { replayStart = frames[0].time }
    online = true
    status = "Receiving samples"
    lastDelivery = ProcessInfo.processInfo.systemUptime
    detector.sensitivity = settings.sensitivity
    for sample in frames {
      if let t = lastSampleTime, sample.time - t > 0.20 || sample.time <= t {
        invalidate(keepPosition: source == .hardware)
        if calibrating {
          cancelCalibration()
          calNote = "The sensor stream skipped samples. Restart calibration."
        }
      }
      let sampleUptime = lastDelivery - (frames[frames.count - 1].time - sample.time)
      if bugMotion.recording {
        bugMotion.append(sample, uptime: sampleUptime)
      }
      lastSampleTime = sample.time
      if rateCount == 0 { rateStart = sample.time }
      rateCount += 1
      if sample.time - rateStart >= 1 {
        rate = Double(rateCount - 1) / (sample.time - rateStart)
        rateCount = 0
      }
      if raw != nil {
        var s = sample
        s.label = recordingLabel
        raw?.append(s)
        if (raw?.count ?? 0) >= 100000 { finishRecording() }
      }
      if calCapture != nil {
        calCapture?.append(sample)
        if sample.time - (calCapture?.first?.time ?? sample.time) > 65 {
          calCapture = nil
          calNote = "Capture exceeded 65 seconds. Retry this trip."
        }
      }
      guard let f = processor.process(sample) else { continue }
      if sample.time - chartStamp >= 0.025 {
        chart.append(f)
        chartStamp = sample.time
        // Diagnostics only reads the latest half-second at up to 40 Hz.
        if chart.count > 32 { chart.removeFirst(chart.count - 32) }
      }
      let previousDisplay = displayedPosition
      if let e = detector.consume(f) {
        if calibrating && calCapture != nil { calLiveEvents.append(e) }
        logEvent("\(e.type.rawValue) · \(e.reason) · confidence \(e.confidence)", at: sampleUptime)
        events.insert(e, at: 0)
        if events.count > 25 { events.removeLast() }
        if !calibrating, let profile = detector.profile {
          if profile.signalVersion == 3 && source == .hardware {
            if e.type == .uncertain, let travel = e.features.travel {
              rejectedTrip = (e.features, travel.speed > 0, sampleUptime)
            } else if e.type == .ascending || e.type == .descending {
              rejectedTrip = nil
            }
          }
          let previous = state.stable
          let beganSession = state.apply(e, directionOnly: detector.profile?.directionOnly == true)
          if beganSession && source == .hardware { state.recordTravel(e, profile: profile) }
          if previous != state.stable {
            updateFlight(from: previous, detected: true, time: sampleUptime)
          } else if flight?.expected != nil {
            flight = nil
          }
          if beganSession || previous != state.stable {
            reminder.reset()
            notice = ""
          }
          saveHistory()
        }
      }
      if detector.profile?.directionOnly == true {
        // Direction evidence is provisional until braking. Accounting uses the stable session.
        let current: Position? = calibrating ? nil : detector.movementHint.map { $0 == .up ? .movingUp : .movingDown }
        if current != travelHint {
          travelHint = current
        }
      } else if !calibrating && detector.isMoving && state.moving == nil, let hint = detector.movementHint {
        state.moving = hint == .up ? .movingUp : .movingDown
      }
      if let rising = upwardPreview, !calibrating {
        if (flight?.expected == nil || flight?.rising != rising),
           let onset = detector.movementStart, let mean = averageTravel(rising: rising) {
          flight = DeskFlight(rising: rising, began: sampleUptime - max(0, sample.time - onset), expected: mean)
        }
      } else if flight?.expected != nil {
        flight = nil
      }
      if previousDisplay != displayedPosition {
        logEvent("Position: \(positionTitle)", at: sampleUptime)
        if upwardPreview != nil { menuBreak = nil }
        objectWillChange.send()
        onTick?()
      }
    }
    let now = ProcessInfo.processInfo.systemUptime
    if displaySignals && panel == .diagnostics && now - lastPaint >= 0.14 {
      lastPaint = now
      objectWillChange.send()
    }
  }
  func tick(at now: Date = Date(), uptime monotonic: Double = ProcessInfo.processInfo.systemUptime,
            idleSeconds: Double = CGEventSource.secondsSinceLastEventType(
              .combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!)) {
    bugMotion.expire(at: monotonic)
    let previousSecond = Int(state.elapsed)
    let previousActivity = activity
    let dt = monotonic - lastTick
    let current = ActivityMonitor.state(
      idleSeconds: idleSeconds, threshold: settings.idleMinutes, locked: locked, sleeping: sleeping)
    let wasPausedForInput = pausedForInput
    pausedForInput = current == .idle && settings.pauseIdle
    if !trackingPaused && (dt > 5 || abs(now.timeIntervalSince(lastDate) - dt) > 2) {
      invalidate(keepPosition: source == .hardware)
    } else if !trackingPaused && !calibrating && !awayFromDesk && current.countsTime(pauseIdle: settings.pauseIdle) {
      if wasPausedForInput {
        // Receiving input starts a new timed session even if the desk stayed in the same position.
        state.restartSessionTimer()
        reminder.reset()
        notice = ""
      } else if previousActivity.countsTime(pauseIdle: settings.pauseIdle) {
        state.account(from: lastDate, to: now, activity: current, pauseIdle: settings.pauseIdle)
      }
    }
    if activity != current { logEvent("Activity: \(current.rawValue)", at: monotonic) }
    activity = current
    updateRestAnimation(at: monotonic)
    lastTick = monotonic
    lastDate = now
    if online && monotonic - lastDelivery > 1.2 { lost("Sample stream stalled") }
    if current != .active && menuBreak != nil { menuBreak = nil }
    if settings.notifications && !trackingPaused && !calibrating && !awayFromDesk,
      let message = reminder.poll(
        position: displayedPosition, elapsed: state.elapsed, activity: activity, settings: settings)
    {
      notice = message
      if source == .hardware {
        breakPreview = nil
        menuBreak = MenuBreak(position: state.stable, message: message, at: monotonic)
      }
    }
    if monotonic - lastFlush >= 30 {
      saveHistory()
      lastFlush = monotonic
    }
    if previousSecond != Int(state.elapsed) || previousActivity != current || wasPausedForInput != pausedForInput {
      objectWillChange.send()
    }
    onTick?()
  }
  func completeSetup(position: Position?, sit: Int, stand: Int, pauseIdle: Bool,
                     devices: [DeskAccessory]) {
    guard source == .hardware else { return }
    var prefs = settings
    prefs.sitMinutes = sit
    prefs.standMinutes = stand
    prefs.pauseIdle = pauseIdle
    prefs.finishedSetup = true
    prefs.selectedDeskDevices = devices
    let wasAway = awayFromDesk
    settings = prefs
    applyDeskConnection(wasAway: wasAway)
    if let position { correct(position) }
    needsSetup = false
    panel = .today
  }
  private func updateFlight(from previous: Position, detected: Bool, time: Double = ProcessInfo.processInfo.systemUptime) {
    guard state.stable != previous else { return }
    if state.stable.confirmed && (detected || previous.confirmed) {
      let rising = state.stable == .standing
      let start = detected && flight?.expected != nil && flight?.rising == rising ? flight?.pose(at: time).height : nil
      flight = DeskFlight(rising: rising, began: time, startHeight: start)
    } else {
      flight = nil
    }
  }

  func correct(_ p: Position) {
    guard !trackingPaused && !awayFromDesk else { return }
    let previous = state.stable
    state.set(p)
    logEvent("Manual position: \(p.rawValue)")
    learnFromCorrection(to: p, from: previous)
    updateFlight(from: previous, detected: false)
    reminder.reset()
    notice = ""
    saveHistory()
    objectWillChange.send()
    onTick?()
  }
  /// A rejected trip followed by a manual change to the height it pointed to is a labelled example.
  private func learnFromCorrection(to p: Position, from previous: Position,
                                   now: Double = ProcessInfo.processInfo.systemUptime) {
    guard let trip = rejectedTrip else { return }
    rejectedTrip = nil
    guard !calibrating, storageReady, source == .hardware, previous != p,
      now - trip.at <= Self.correctionWindow, p == (trip.rising ? .standing : .sitting),
      let profile = liveProfile, detector.profile?.signalVersion == 3,
      let learned = profile.learning(trip.signature, rising: trip.rising)
    else { return }
    do {
      try store.write(learned, "profile.json")
    } catch {
      note = error.localizedDescription
      return
    }
    liveProfile = learned
    detector.profile = learned
    let measure = trip.signature.travel
    logEvent(String(format: "Learned a %@ from your correction · %.0f cm at %.0f mm/s",
                    trip.rising ? "rise" : "descent", abs(measure?.distance ?? 0) * 100, abs(measure?.speed ?? 0) * 1000))
  }
  func snooze() {
    reminder.snooze(elapsed: state.elapsed, minutes: 10)
    notice = "Snoozed for 10 counted minutes."
    objectWillChange.send()
  }
  private func saveHistory() {
    guard storageReady && source == .hardware else { return }
    do { try store.write(state.archive, "history.json") } catch {
      note = error.localizedDescription
    }
  }
  private func persistSettings() {
    guard storageReady else { return }
    do { try store.write(settings, "settings.json") } catch { note = error.localizedDescription }
  }
  func record() {
    guard online else { return }
    markedStart = nil
    markedStop = nil
    trialDirectory = nil
    if evaluationMode, source == .hardware, let profile = liveProfile, profile.wellFormed, !calibrating {
      trialDirectory = recordings.appendingPathComponent(
        "evaluation/\(Int(profile.created.timeIntervalSince1970))")
    }
    recordingLabel = label
    raw = []
    note = ""
    objectWillChange.send()
  }
  func markMotor() {
    guard raw?.isEmpty == false else { return }
    let stamp = Date().timeIntervalSince1970
    if markedStart == nil { markedStart = stamp } else { markedStop = stamp }
    objectWillChange.send()
  }
  func finishRecording() {
    guard let samples = raw else { return }
    raw = nil
    do {
      let dir = trialDirectory ?? recordings.appendingPathComponent("diagnostics")
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let file = dir.appendingPathComponent(
        "\(source.rawValue)-\(scenario)-\(UUID().uuidString.prefix(8)).csv")
      try CSV.save(samples, to: file)
      note = "Saved \(samples.count) samples in \(dir.lastPathComponent)."
      if trialDirectory != nil, let first = samples.first, let last = samples.last {
        var truth: [TruthEvent] = []
        if recordingLabel == .up || recordingLabel == .down {
          guard let a = markedStart, let b = markedStop, a >= first.time, b > a, b <= last.time
          else {
            throw Failure("CSV saved. Missing motor markers exclude this trip from evaluation.")
          }
          truth = [
            TruthEvent(direction: recordingLabel, start: a - first.time, stop: b - first.time)
          ]
        }
        let entry = EvaluationClip(file: file.lastPathComponent, events: truth)
        try JSONEncoder().encode([entry]).write(
          to: file.deletingPathExtension().appendingPathExtension("trial.json"), options: .atomic)
        note = "Evaluation trial and ground truth saved in \(dir.lastPathComponent)."
      }
    } catch { note = error.localizedDescription }
    objectWillChange.send()
  }
  /// Where a new calibration would begin: standing only when the desk is known to be up.
  var calibrationStartsStanding: Bool { state.stable == .standing }
  func beginCalibration(mode: CalibrationMode = .direction) {
    guard source == .hardware && online && !calibrating else { return }
    rejectedTrip = nil
    guard storageReady else {
      calNote = "Resolve the local data error before starting calibration."
      objectWillChange.send()
      return
    }
    detector.reset()
    detector.profile = nil
    // The guide asks for a still desk right now. Learn gravity from it and arm quickly,
    // so the live reading follows the very first trip.
    detector.armTravelQuickly()
    travelHint = nil
    flight = nil
    state.moving = nil
    calibrationMode = mode
    calibrationStartsUp = mode == .presets || !calibrationStartsStanding
    calibrationAttempts = []
    calibrating = true
    calibrationClips = []
    calCapture = nil
    calNote = ""
    calRun = UUID().uuidString
    objectWillChange.send()
  }
  /// Direction tracking records from wherever the desk is: a failed trip may have moved it.
  /// The profile is complete once both directions have a trip.
  var calDirection: DeskCore.Label {
    guard calibrationMode == .direction else {
      return calibrationClips.count.isMultiple(of: 2) == calibrationStartsUp ? .up : .down
    }
    return state.stable == .standing ? .down : .up
  }
  /// Directions already recorded in this calibration.
  var calibratedRise: Bool { calibrationClips.contains { ($0.travel?.speed ?? 0) > 0 } }
  var calibratedDescent: Bool { calibrationClips.contains { ($0.travel?.speed ?? 0) < 0 } }
  func beginTrip() {
    guard calibrating, calCapture == nil, online else { return }
    calCapture = []
    calLiveEvents = []
    // Keep the last failure visible while the trip is retried. A saved trip clears it.
    objectWillChange.send()
  }
  func finishTrip() {
    guard var clip = calCapture else { return }
    calCapture = nil
    let label = calDirection
    let index = calibrationClips.count
    for i in clip.indices { clip[i].label = label }
    let file = "\(index+1)-\(label.rawValue)-\(UUID().uuidString.prefix(6)).csv"
    do {
      let dir = calibrationFolder
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try CSV.save(clip, to: dir.appendingPathComponent(file))
      guard clip.allSatisfy({ $0.origin == .hardware }) else { throw Failure("Live desk samples are required.") }
      let sig = calibrationMode == .direction
        ? try liveBackedTravelSignature(clip, rising: label == .up)
        : try CalibrationEngine.signature(clip)
      calibrationAttempts.append(CalibrationAttempt(direction: label, measure: sig.travel, error: nil, file: file, at: Date()))
      let proposed = calibrationClips + [sig]
      let candidate: Profile?
      do {
        candidate = try calibrationMode.profile(for: proposed)
      } catch where calibrationMode == .presets {
        // A failed preset fit can implicate several earlier trips.
        cancelCalibration()
        calNote = error.localizedDescription
        return
      }
      if let candidate {
        if let previous = liveProfile {
          try store.write(previous, "previous-profile-" + UUID().uuidString + ".json")
        }
        try store.write(candidate, "profile.json")
        liveProfile = candidate
        detector.reset()
        detector.profile = candidate
        calibrating = false
        // The last trip leaves the desk at the opposite height from where calibration began.
        correct(label == .up ? .standing : .sitting)
        calNote = calibrationMode == .direction ? "Direction tracking is ready." : "Desk presets are calibrated."
      }
      calibrationClips = proposed
      if candidate == nil {
        calNote = ""
        // The saved trip left the desk at the other height. The next trip starts there.
        if calibrationMode == .direction { correct(label == .up ? .standing : .sitting) }
      }
    } catch {
      calibrationAttempts.append(CalibrationAttempt(direction: label, measure: nil, error: error.localizedDescription, file: file, at: Date()))
      calNote = error.localizedDescription + (calibrationMode == .direction
        ? " Set where the desk is now, then record the next trip from there."
        : " Retry from " + (label == .up ? "sitting" : "standing") + " height.")
    }
    objectWillChange.send()
  }
  /// Measures the trip from the recording. When that fails but the live reading already saw
  /// exactly one complete trip in the right direction, and nothing else, that trip is used, so
  /// the guide never says a movement registered and then rejects it.
  private func liveBackedTravelSignature(_ clip: [Sample], rising: Bool) throws -> Signature {
    let live = liveCalibrationTrip(rising: rising)
    calLiveEvents = []
    do {
      return try CalibrationEngine.travelSignature(clip, rising: rising)
    } catch {
      guard let live else { throw error }
      logEvent("Calibration used the live trip: \(error.localizedDescription)")
      return live
    }
  }
  /// The trip the live reading confirmed during the recording, by the same rule as the recording.
  /// Any lid or rotation event during the recording leaves nothing confirmed.
  private func liveCalibrationTrip(rising: Bool) -> Signature? {
    guard calLiveEvents.allSatisfy({ $0.type != .unrelated }) else { return nil }
    let trips = calLiveEvents.filter { $0.features.travel != nil && ($0.type == .ascending || $0.type == .descending) }
    return try? CalibrationEngine.chooseTrip(trips.map(\.features), rising: rising)
  }
  /// What the live reading has confirmed for the trip being recorded.
  var calLiveTrip: TravelMeasure? {
    guard calibrating, calCapture != nil else { return nil }
    return liveCalibrationTrip(rising: calDirection == .up)?.travel
  }
  /// Why the live reading set a movement aside during this recording, if it did.
  var calLiveRejection: String? {
    guard calibrating, calCapture != nil else { return nil }
    if let e = calLiveEvents.last(where: { $0.type == .unrelated }) { return e.reason }
    if calLiveEvents.contains(where: { $0.type == .uncertain }) { return "Travel without a clear stop" }
    if !calLiveEvents.isEmpty && calLiveTrip == nil { return "The desk moved the other way" }
    return nil
  }
  /// Throw away the trip being recorded and start it again.
  func restartTrip() {
    guard calibrating else { return }
    calCapture = nil
    calLiveEvents = []
    beginTrip()
  }
  func cancelCalibration() {
    if calibrating {
      detector.reset()
      detector.profile = liveProfile
      state.moving = nil
    }
    calibrationClips = []
    calCapture = nil
    calibrating = false
    calNote = ""
    objectWillChange.send()
  }
  func setLogin(_ on: Bool) {
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
      loginStatus =
        SMAppService.mainApp.status == .requiresApproval
        ? "Approve updownup in System Settings → Login Items." : "Login preference updated."
    } catch { loginStatus = error.localizedDescription }
  }
  func stop() {
    cancelImport()
    accessoryMonitor?.stop()
    accessoryMonitor = nil
    tickTimer?.invalidate()
    updateTimer?.invalidate()
    updateTimer = nil
    generation += 1
    sensor?.stop()
    if raw != nil { finishRecording() }
    saveHistory()
    for (center, token) in subscriptions { center.removeObserver(token) }
  }
}
