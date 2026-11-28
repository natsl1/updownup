import Foundation
import simd

/// Causal detector. A signed push opens the observation and an opposite push closes it.
/// Vibrations between the two may cross the trigger threshold many times.
struct PulseDetector {
  var movementStart: Double? { frames.first?.sample.time }
  private(set) var onset: Double?
  private(set) var travelHint: EventType?
  private var frames: [FeatureFrame] = []
  private var bucket: [FeatureFrame] = []
  private var means: [Double] = []
  private var signedOccupancy: [Double] = []
  private var quietDeadline: Double?
  private var coastBins = 0
  private var coastObserved = false
  private var coherentBrake = false
  private var bucketStart: Double?
  private var warmStart: Double?
  private var restTime = 0.0, restEnergy = 0.0, restVertical = 0.0
  private var restLimit = 0.0015
  private var observedRest = false
  private var lastMotor = 0.0
  private var cooldownUntil = -Double.infinity
  private var recentTrip: (sign: Double, minimumLaunch: Double, until: Double)?
  private var waitingForBrakeRelease = false
  private var braking: Double?
  private var brakeTime = 0.0

  mutating func consume(_ f: FeatureFrame, profile: Profile?, sensitivity: Double, learningDirection: Bool) -> Detection? {
    let t = f.sample.time
    if warmStart == nil { warmStart = t }
    guard t - warmStart! >= 0.5 else { return nil }

    let relocated = f.angle > 7 || (f.sample.gyro.map(simd_length) ?? 0) > 18
    if relocated || abs(f.vertical) > 0.20 {
      let report = t >= cooldownUntil || onset != nil
      frames.append(f)
      let event =
        report ? result(.unrelated, 0.95, relocated ? "Laptop rotation" : "Impact", at: t) : nil
      finish(at: t)
      return event
    }
    guard t >= cooldownUntil else { return nil }
    // Reconnecting during travel can bias the gravity estimate and resemble a start pulse.
    if let profile, profile.directionOnly == true && !observedRest {
      if restTime == 0 {
        let weakestMotor = min(profile.up.map(\.rms).min() ?? 0, profile.down.map(\.rms).min() ?? 0)
        restLimit = min(0.003, max(0.0015, 0.45 * weakestMotor))
      }
      restTime += f.interval
      restEnergy += f.vibration * f.vibration * f.interval
      restVertical += f.vertical * f.interval
      if restTime >= 0.4 {
        observedRest = restEnergy / restTime <= restLimit * restLimit && abs(restVertical / restTime) < 0.0025
        restTime = 0
        restEnergy = 0
        restVertical = 0
      }
      return nil
    }
    if onset != nil { frames.append(f) }
    if f.vibration > 0.0015 { lastMotor = t }
    if let first = frames.first, t - first.sample.time > 55 || frames.count > 60000 {
      let event = result(.uncertain, 0, "Timed out waiting for a braking pulse", at: t)
      finish(at: t)
      return event
    }

    bucket.append(f)
    if bucketStart == nil { bucketStart = t - f.interval }
    guard t - bucketStart! >= 0.10 else { return nil }
    let mean = bucket.reduce(0) { $0 + $1.vertical * $1.interval } / (t - bucketStart!)
    let threshold = 0.0025 / min(1.5, max(0.65, sensitivity))
    let directionMode = profile?.directionOnly == true || learningDirection
    if directionMode {
      // A tap can skew a bin average. Count how long acceleration actually held its sign.
      let occupied = bucket.reduce(0.0) { sum, frame in
        sum + (frame.vertical > threshold ? frame.interval : frame.vertical < -threshold ? -frame.interval : 0)
      }
      signedOccupancy.append(occupied / (t - bucketStart!))
      if signedOccupancy.count > 4 { signedOccupancy.removeFirst() }
    }
    if waitingForBrakeRelease, let recentTrip {
      // The last brake and the next reverse launch have the same sign. Wait for
      // the brake to subside before collecting fresh launch bins.
      if -mean * recentTrip.sign >= threshold {
        bucket = []
        bucketStart = t
        signedOccupancy = []
        return nil
      }
      waitingForBrakeRelease = false
    }
    means.append(mean)
    if means.count > 4 { means.removeFirst() }
    let recent = bucket
    bucket = []
    bucketStart = t
    guard means.count == 4 else { return nil }
    let level = means.reduce(0, +) / 4
    let sign = level >= 0 ? 1.0 : -1.0
    // Require support in two separate bins. A single large tap can bias a window average.
    let pulse = abs(level) >= threshold && means.filter { $0 * sign >= threshold }.count >= 2
    let coherent = pulse && signedOccupancy.filter { $0 * sign >= 0.55 }.count >= 2
    let age = movementStart.map { t - $0 } ?? 0
    if onset == nil, let recentTrip, t <= recentTrip.until, level * recentTrip.sign > 0,
       abs(level) < recentTrip.minimumLaunch { return nil }
    if coherent, age < 0.85, onset.map({ level * $0 > 0 }) ?? true {
      if let profile, let up = profile.up.first {
        let templates = level * up.onset > 0 ? profile.up : profile.down
        if templates.contains(where: { (0.55...1.8).contains(level / $0.onset) }) {
          quietDeadline = (templates.map(\.duration).max() ?? 0) * 1.2 + 0.5
        }
      } else if learningDirection {
        quietDeadline = 55
      }
    }
    guard let firstPulse = onset else {
      if pulse && (f.vibration > 0.0015 || quietDeadline != nil) {
        onset = level
        frames = recent
        lastMotor = t
      }
      return nil
    }
    if age < 0.8 && level * firstPulse > 0 && abs(level) > abs(firstPulse) { onset = level }
    if quietDeadline != nil, braking == nil {
      coastBins = abs(level) < threshold ? coastBins + 1 : 0
      if coastBins >= 3 { coastObserved = true }
      // A second launch in the middle makes the pulse pairing ambiguous.
      if age > 0.85, coastObserved, pulse, level * firstPulse > 0 { quietDeadline = nil }
    }
    let startsBraking = age >= 1.0 && pulse && level * firstPulse < 0 && abs(level) >= 0.25 * abs(firstPulse)
    if travelHint == nil, age >= 0.85, braking == nil, !startsBraking,
       let profile, profile.directionOnly == true, let up = profile.up.first {
      let rising = firstPulse * up.onset > 0
      if quietDeadline != nil && coastObserved {
        travelHint = rising ? .up : .down
      } else {
        let references = rising ? profile.up : profile.down
        // Keep the signed launch pulse, but assess motor vibration on fresh evidence each bin.
        let window = frames.reversed().prefix { t - $0.sample.time <= 0.85 }
        var energy = 0.0, activeDuration = 0.0, duration = 0.0
        for frame in window {
          energy += frame.vibration * frame.vibration * frame.interval
          duration += frame.interval
          if frame.vibration > restLimit { activeDuration += frame.interval }
        }
        let rms = sqrt(energy / duration)
        if activeDuration >= duration * 2 / 3 && references.contains(where: {
          (0.5...2.0).contains(abs(firstPulse / $0.onset)) && (0.5...2.0).contains(rms / $0.rms)
        }) {
          travelHint = rising ? .up : .down
        }
      }
    }
    if let brake = braking {
      if level * brake > 0 {
        if abs(level) > abs(brake) { braking = level }
        if coherent { coherentBrake = true }
      }
      if t - brakeTime >= 0.4 {
        var signature = Signature(frames, onsetPulse: onset, brakePulse: braking)
        if let limit = quietDeadline, age <= limit, coastObserved, coherentBrake,
           signature.peakAngle < 3.5, signature.peakGyro < 9 {
          signature.cleanPulsePair = true
        }
        let (type, confidence, reason) = TransitionDetector.classify(signature, profile: profile, travelHint: travelHint)
        let event = Detection(
          type: type, confidence: confidence, start: frames[0].sample.time,
          stop: t, decided: t, features: signature, reason: reason)
        let brakeSign = brake > 0 ? 1.0 : -1.0
        let brakeStillHeld = means.suffix(2).allSatisfy { $0 * brakeSign >= threshold }
        finish(at: t)
        if (type == .ascending || type == .descending), let profile {
          let examples = type == .ascending ? profile.up : profile.down
          let launches = examples.map { abs($0.onset) }.sorted()
          if let longest = examples.map(\.duration).max() {
            recentTrip = (firstPulse > 0 ? 1 : -1, 0.85 * launches[launches.count / 2], t + longest)
          }
          // A continuous calibrated stream is already armed. Start a fresh pulse
          // window after brake release without imposing the reconnect rest test.
          observedRest = true
          cooldownUntil = t
          waitingForBrakeRelease = brakeStillHeld
        }
        return event
      }
    } else if startsBraking {
      braking = level
      coherentBrake = coherent
      brakeTime = t
    } else if t - lastMotor > 0.85 && age > (quietDeadline ?? 0) {
      let event = result(.uncertain, 0, "Motion ended without an opposite braking pulse", at: t)
      finish(at: t)
      return event
    }
    return nil
  }

  private func result(_ type: EventType, _ confidence: Double, _ reason: String, at t: Double)
    -> Detection
  {
    let signature = Signature(frames, onsetPulse: onset, brakePulse: 0)
    return Detection(
      type: type, confidence: confidence, start: frames[0].sample.time,
      stop: t, decided: t, features: signature, reason: reason)
  }

  private mutating func finish(at t: Double) {
    let previous = recentTrip
    let previousRestLimit = restLimit
    self = Self()
    recentTrip = previous
    restLimit = previousRestLimit
    warmStart = t - 1
    cooldownUntil = t + 0.7
  }
}
