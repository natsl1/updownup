import Foundation
import simd

package enum EventType: String, Codable {
  case up = "FULL_UP"
  case down = "FULL_DOWN"
  case ascending = "UP"
  case descending = "DOWN"
  case partial = "PARTIAL_MOVEMENT"
  case unrelated = "UNRELATED_MOVEMENT"
  case uncertain = "UNCERTAIN"
}
package struct Signature: Codable {
  package let duration, onset, braking, rms, peakAngle, peakGyro, frequency, duty: Double
  package let shape: [Double]
  var cleanPulsePair: Bool? // Absent from older profiles.
  init(_ frames: [FeatureFrame], onsetPulse: Double? = nil, brakePulse: Double? = nil) {
    let first = frames.first!
    let last = frames.last!
    duration = last.sample.time - first.sample.time
    let edge = min(0.55, max(0.18, duration * 0.18))
    var bins = Array(repeating: 0.0, count: 16)
    var counts = Array(repeating: 0, count: 16)
    var start = 0.0
    var end = 0.0
    var nStart = 0
    var nEnd = 0
    var squares = 0.0
    var ang = 0.0
    var spin = 0.0
    var energized = 0
    var signal: [Double] = []
    var lastValue = 0.0
    for f in frames {
      let t = f.sample.time - first.sample.time
      let bin = min(15, Int(16 * t / max(duration, 0.001)))
      bins[bin] += f.vertical
      counts[bin] += 1
      if t < edge {
        start += f.vertical
        nStart += 1
      }
      if t > duration - edge {
        end += f.vertical
        nEnd += 1
      }
      squares += f.vibration * f.vibration
      ang = max(ang, f.angle)
      spin = max(spin, f.sample.gyro.map(simd_length) ?? 0)
      if f.vibration > 0.0015 { energized += 1 }
      // Interpolate the middle second to a uniform grid for a small DFT at event end.
      while signal.count < 100 && duration >= 1.2 {
        let at = duration / 2 - 0.5 + Double(signal.count) / 100
        if t < at { break }
        let w = min(1, max(0, (t - at) / f.interval))
        signal.append(f.vertical * (1 - w) + lastValue * w)
      }
      lastValue = f.vertical
    }
    onset = onsetPulse ?? (start / Double(max(1, nStart)))
    braking = brakePulse ?? (end / Double(max(1, nEnd)))
    shape = zip(bins, counts).map { $0 / Double(max(1, $1)) }
    rms = sqrt(squares / Double(frames.count))
    peakAngle = ang
    peakGyro = spin
    duty = Double(energized) / Double(frames.count)
    var strongest = 0.0
    var best = 0
    if signal.count == 100 {
      let mean = signal.reduce(0, +) / 100
      let hz = min(45, Int(0.45 * Double(frames.count) / max(duration, 0.01)))
      if hz >= 5 {
        for k in 5...hz {
          var re = 0.0
          var im = 0.0
          for (i, x) in signal.enumerated() {
            let phi = 2 * Double.pi * Double(k * i) / 100
            let y = (x - mean) * (0.5 - 0.5 * cos(2 * .pi * Double(i) / 99))
            re += y * cos(phi)
            im += y * sin(phi)
          }
          let power = re * re + im * im
          if power > strongest {
            strongest = power
            best = k
          }
        }
      }
    }
    frequency = Double(best)
  }
  package var directional: Bool { onset * braking < 0 && min(abs(onset), abs(braking)) > 0.0012 }
  package var relocated: Bool { peakAngle > 7 || peakGyro > 18 }
  package func correlation(with other: Signature) -> Double {
    let dot = zip(shape, other.shape).map(*).reduce(0, +)
    let norm = sqrt(shape.map { $0 * $0 }.reduce(0, +) * other.shape.map { $0 * $0 }.reduce(0, +))
    return max(-1, min(1, dot / max(norm, 1e-12)))
  }
}
package struct Detection: Identifiable, Codable {
  package var id = UUID()
  package let type: EventType
  package let confidence, start, stop, decided: Double
  package let features: Signature
  package let reason: String
}
package struct TransitionDetector {
  package static let directionThreshold = 0.80
  package var profile: Profile?
  package var sensitivity = 1.0
  private var frames: [FeatureFrame] = []
  private var lastMotion = 0.0, quietSince: Double?, suppress = false
  private var warmStart: Double?
  var learningDirection = false
  private var pulseDetector = PulseDetector()
  // Persisted v1 templates encode vibration-defined edges. Keep their original segmentation.
  private var usesPulses: Bool { profile == nil || profile?.signalVersion == 2 }
  package init(profile: Profile? = nil) { self.profile = profile }
  package mutating func reset() {
    pulseDetector = PulseDetector()
    frames = []
    warmStart = nil
    suppress = false
    quietSince = nil
  }
  package var movementStart: Double? { usesPulses ? pulseDetector.movementStart : frames.first?.sample.time }
  package var movementHint: EventType? {
    if profile?.directionOnly == true { return pulseDetector.travelHint }
    if usesPulses {
      guard let onset = pulseDetector.onset, let ref = profile?.up.first else { return nil }
      return onset * ref.onset > 0 ? .up : .down
    }
    guard let p = profile, let first = frames.first, let last = frames.last,
      last.sample.time - first.sample.time > 0.65
    else { return nil }
    let edge = frames.prefix { $0.sample.time - first.sample.time < 0.4 }
    let mean = edge.map(\.vertical).reduce(0, +) / Double(max(1, edge.count))
    guard abs(mean) > 0.002 else { return nil }
    return mean * p.up[0].onset > 0 ? .up : .down
  }
  package var isMoving: Bool { usesPulses ? pulseDetector.onset != nil : !frames.isEmpty }
  package mutating func consume(_ f: FeatureFrame) -> Detection? {
    if usesPulses { return pulseDetector.consume(f, profile: profile, sensitivity: sensitivity, learningDirection: learningDirection) }
    let t = f.sample.time
    if warmStart == nil { warmStart = t }
    guard t - warmStart! > 0.5 else { return nil }
    let threshold = 0.0028 / min(1.5, max(0.65, sensitivity))
    let moving =
      f.vibration > threshold || abs(f.vertical) > 0.010 || f.angle > 5
      || (f.sample.gyro.map(simd_length) ?? 0) > 10
    if suppress {
      if moving {
        quietSince = nil
      } else if let q = quietSince, t - q > 0.6 {
        suppress = false
      } else if quietSince == nil {
        quietSince = t
      }
      return nil
    }
    if moving { lastMotion = t }
    guard moving || !frames.isEmpty else { return nil }
    frames.append(f)
    let overlong = t - frames[0].sample.time > 55 || frames.count > 60000
    guard overlong || t - lastMotion > 0.48 else { return nil }
    let active = Array(frames.prefix { $0.sample.time <= lastMotion })
    frames.removeAll(keepingCapacity: true)
    let sig = Signature(active)
    let result: (EventType, Double, String)
    if overlong {
      suppress = true
      result = (.uncertain, 0, "Continuous or excessive motion")
    } else {
      result = Self.classify(sig, profile: profile)
    }
    return Detection(
      type: result.0, confidence: result.1, start: active[0].sample.time, stop: lastMotion,
      decided: t, features: sig, reason: result.2)
  }
  package static func classify(_ s: Signature, profile: Profile?, travelHint: EventType? = nil) -> (EventType, Double, String) {
    if s.relocated { return (.unrelated, 0.95, "Orientation change or rapid rotation") }
    if s.duration < 0.7 { return (.unrelated, 0.85, "Brief impulse") }
    guard let profile else { return (.uncertain, 0, "A validated profile is required") }
    let up = profile.score(s, against: profile.up, corroborateWithDuration: travelHint == .up)
    let down = profile.score(s, against: profile.down, corroborateWithDuration: travelHint == .down)
    let best = max(up, down)
    if profile.directionOnly == true {
      if s.directional, s.duration >= 1.2, s.duty > 0.55, best >= directionThreshold, abs(up - down) >= 0.15 {
        return (up > down ? .ascending : .descending, best, "Matched start, braking and motor vibration")
      }
      if s.cleanPulsePair == true, let first = profile.up.first {
        let rising = s.onset * first.onset > 0
        let match = Profile.pulsePairScore(s, against: rising ? profile.up : profile.down)
        if match >= directionThreshold {
          return (rising ? .ascending : .descending, match, "Matched start, braking and travel time")
        }
      }
      return (.uncertain, best, "Weak or ambiguous directional evidence")
    }
    let templates = up >= down ? profile.up : profile.down
    let ratio = s.duration / templates.map(\.duration).sorted()[templates.count / 2]
    if ratio < 0.79 && s.duty > 0.45 {
      return (.partial, min(0.85, 1 - ratio / 3), "Shorter than calibrated travel")
    }
    guard s.directional, s.duty > 0.45, (0.79...1.24).contains(ratio),
      best >= 0.79, abs(up - down) >= 0.15
    else {
      return (.uncertain, min(0.78, best), "Incomplete or ambiguous signature")
    }
    return (up > down ? .up : .down, best, "Matched direction, duration and motor signature")
  }
}
package enum Analysis {
  package static func events(_ samples: [Sample], profile: Profile? = nil, learningDirection: Bool = false,
                             hintChanged: ((Double, EventType?) -> Void)? = nil) -> [Detection] {
    var p = SignalProcessor()
    var d = TransitionDetector(profile: profile)
    d.learningDirection = learningDirection
    var out: [Detection] = []
    var lastHint: EventType?
    for s in samples {
      if let frame = p.process(s) {
        if let event = d.consume(frame) { out.append(event) }
      } else {
        d.reset()
      }
      if let hintChanged {
        let current = d.movementHint
        if current != lastHint {
          hintChanged(s.time, current)
          lastHint = current
        }
      }
    }
    return out
  }
}
