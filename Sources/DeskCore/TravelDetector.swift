import Foundation
import simd

/// Signed desk travel measured from vertical velocity. Positive speed and distance mean rising.
package struct TravelMeasure: Codable, Equatable {
  package let speed: Double      // m/s during the steady part of the trip
  package let distance: Double   // m
  package let rampUp: Double     // s spent accelerating
  package let rampDown: Double   // s spent braking
}

/// Explains a stretch of vertical velocity as rest → ramp up → cruise → ramp down → rest,
/// plus a constant drift that starts with the motion (desk legs tilt as they extend).
/// Prefix sums make every candidate trapezoid an O(1) least-squares fit.
struct TravelFit {
  struct Result {
    let start, end, rampUp, rampDown, speed, bias, sse: Double
    let count: Int
    var rms: Double { sqrt(max(0, sse) / Double(max(1, count))) }
    var distance: Double { speed * (end - start - (rampUp + rampDown) / 2) }
  }
  static let ramps: [Double] = [0.2, 0.5, 1.0, 1.5, 2.0, 3.0]

  /// Times are stored relative to the first sample. Unix timestamps squared in the
  /// prefix sums would lose all precision.
  private let origin: Double
  private let t: [Double]
  private var p0: [Double] = [0], p1: [Double] = [0], p2: [Double] = [0], q0: [Double] = [0], q1: [Double] = [0]
  private let svv: Double, sxx: Double, sxv: Double

  init(times: [Double], velocity v: [Double]) {
    origin = times.first ?? 0
    t = times.map { $0 - (times.first ?? 0) }
    p0.reserveCapacity(t.count + 1)
    for (x, y) in zip(t, v) {
      p0.append(p0.last! + 1)
      p1.append(p1.last! + x)
      p2.append(p2.last! + x * x)
      q0.append(q0.last! + y)
      q1.append(q1.last! + x * y)
    }
    var a = 0.0, b = 0.0, c = 0.0
    for (x, y) in zip(t, v) {
      a += y * y
      b += x * x
      c += x * y
    }
    svv = a
    sxx = b
    sxv = c
  }

  private func index(_ time: Double) -> Int {
    var lo = 0, hi = t.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if t[mid] < time { lo = mid + 1 } else { hi = mid }
    }
    return lo
  }
  private func range(_ a: [Double], _ from: Double, _ to: Double) -> Double {
    let i = index(from), j = index(to)
    return j > i ? a[j] - a[i] : 0
  }

  /// Residual of the best sudden sensor offset, v = b · max(0, t − s). A bump of the desk or an
  /// object set on it can shift gravity a little. The velocity then ramps without levelling off.
  func offsetSSE(starts: [Double]) -> Double {
    guard let last = t.last else { return svv }
    let open = last + 1
    var best = svv
    for absoluteStart in starts {
      let s = absoluteStart - origin
      let xx = range(p2, s, open) - 2 * s * range(p1, s, open) + s * s * range(p0, s, open)
      let xv = range(q1, s, open) - s * range(q0, s, open)
      guard xx > 1e-12 else { continue }
      best = min(best, svv - xv * xv / xx)
    }
    return best
  }

  /// Residual of a pure drift, the "nothing happened" explanation.
  var nullSSE: Double { sxx > 0 ? svv - sxv * sxv / sxx : svv }

  /// Best trapezoid. With `end == nil` the desk is still travelling at the last sample.
  func best(starts: [Double], ends: [Double]?, maximumBias: Double) -> Result? {
    guard let last = t.last else { return nil }
    let open = last + 1
    let ends = ends?.map { $0 - origin }
    var best: Result?
    for absoluteStart in starts {
      let s = absoluteStart - origin
      // Drift regressor x = max(0, t - s).
      let xx = range(p2, s, open) - 2 * s * range(p1, s, open) + s * s * range(p0, s, open)
      let xv = range(q1, s, open) - s * range(q0, s, open)
      for r1 in Self.ramps {
        let a = s, b = s + r1
        let upV = (range(q1, a, b) - s * range(q0, a, b)) / r1
        let upTT = (range(p2, a, b) - 2 * s * range(p1, a, b) + s * s * range(p0, a, b)) / (r1 * r1)
        let upTt = (range(p2, a, b) - s * range(p1, a, b)) / r1
        let upT = (range(p1, a, b) - s * range(p0, a, b)) / r1
        let endCandidates: [Double?] = ends.map { $0.map(Optional.some) } ?? [nil]
        for e in endCandidates {
          for r2 in (e == nil ? [1.0] : Self.ramps) {
            var Tv = upV, TT = upTT, Tt = upTt, sumT = upT
            if let e {
              guard e - s >= r1 + r2 + 1.0 else { continue }
              let c = e - r2
              Tv += range(q0, b, c); TT += range(p0, b, c); Tt += range(p1, b, c); sumT += range(p0, b, c)
              Tv += (e * range(q0, c, e) - range(q1, c, e)) / r2
              TT += (e * e * range(p0, c, e) - 2 * e * range(p1, c, e) + range(p2, c, e)) / (r2 * r2)
              Tt += (e * range(p1, c, e) - range(p2, c, e)) / r2
              sumT += (e * range(p0, c, e) - range(p1, c, e)) / r2
            } else {
              guard last - s >= r1 + 0.6 else { continue }
              Tv += range(q0, b, open); TT += range(p0, b, open); Tt += range(p1, b, open); sumT += range(p0, b, open)
            }
            guard TT > 1e-12 else { continue }
            let Tx = Tt - s * sumT
            let det = TT * xx - Tx * Tx
            var bias = abs(det) > 1e-12 ? (TT * xv - Tx * Tv) / det : 0
            // A larger drift is not plausible. Clamp it and refit the speed.
            bias = min(maximumBias, max(-maximumBias, bias))
            let speed = (Tv - bias * Tx) / TT
            let sse = svv - 2 * speed * Tv - 2 * bias * xv + speed * speed * TT + 2 * speed * bias * Tx + bias * bias * xx
            if sse < (best?.sse ?? .infinity) {
              best = Result(start: s + origin, end: (e ?? last) + origin, rampUp: r1, rampDown: e == nil ? 0 : r2,
                            speed: speed, bias: bias, sse: sse, count: t.count)
            }
          }
        }
      }
    }
    return best
  }
}

/// Causal desk-travel detector that needs no motor vibration.
/// It opens a candidate when vertical velocity changes, then waits until a trapezoid
/// (launch, steady travel, stop) explains the buffered velocity far better than drift.
/// The display hinge angle, when available, rejects lid movement outright.
package struct TravelDetector {
  package struct Range: Equatable {
    package var speed: ClosedRange<Double>      // m/s, magnitude
    package var distance: ClosedRange<Double>   // m, magnitude
  }
  package enum Outcome: Equatable { case trip(TravelMeasure), lidMoved, rotated, noTravel, incomplete }

  static let gravity = 9.80665
  static let windows: [Double] = [0.6, 1.5, 3.0]
  static let floors: [Double] = [0.006, 0.007, 0.009]  // m/s velocity change per window
  static let minimumSpeed = 0.010
  static let minimumDistance = 0.08
  static let maximumBias = 0.006  // m/s², about 0.6 mg
  static let lidTolerance = 3.0   // degrees

  /// Calibrated travel ranges per direction. Without them any plausible trip counts.
  package var up: Range?, down: Range?
  private let armDelay: Double

  private struct Point { let time, velocity: Double; let gravity: Vector; let accel: Vector; let spin: Double; let lid: Double? }
  private struct Candidate {
    let opened, triggered: Double
    let gravity: Vector
    let lid: Double?
    var nextFit: Double
    var hint: EventType?
    var launch: Double?
    var spin = 0.0
    var lastEnd: Double?
  }

  private var gravityEstimate: Vector?
  private var seeded = 0
  private var warmStart: Double?
  private var arm: Double
  private var cooldownUntil = -Double.infinity
  private var lastTime: Double?
  private var integral = 0.0
  private var history: [Point] = []
  private var sigma = [0.002, 0.002, 0.002]
  private var candidate: Candidate?

  package private(set) var travelHint: EventType?
  /// Speed of the travel under way (m/s, positive rising), once a launch is holding.
  package private(set) var liveSpeed: Double?
  /// Latest display hinge angle in degrees, when the Mac reports one.
  package private(set) var latestLid: Double?
  /// The most recent candidate discarded because the Mac or its display moved.
  package private(set) var lastRejection: (outcome: Outcome, time: Double)?
  /// A candidate is open and being checked.
  package var checking: Bool { candidate != nil }
  package var movementStart: Double? { candidate.map { $0.launch ?? $0.opened } }
  package var isMoving: Bool { candidate != nil }

  /// `armDelay` is how long the detector learns gravity and noise before it may trigger.
  /// Live streams use the default. Calibration clips start with a still second and use less.
  package init(up: Range? = nil, down: Range? = nil, armDelay: Double = 4) {
    self.up = up
    self.down = down
    self.armDelay = armDelay
    arm = armDelay
  }

  package mutating func reset() {
    self = TravelDetector(up: up, down: down, armDelay: armDelay)
  }

  private mutating func restart(at t: Double, settle: Double) {
    gravityEstimate = nil
    seeded = 0
    warmStart = t
    arm = settle
    history = []
    integral = 0
    candidate = nil
    travelHint = nil
    liveSpeed = nil
    cooldownUntil = t + 0.7
  }

  private func threshold(_ i: Int) -> Double { max(Self.floors[i], 5 * sigma[i]) }

  private func point(before time: Double) -> Point? {
    var lo = 0, hi = history.count - 1
    guard hi >= 0, history[0].time <= time else { return nil }
    while lo < hi {
      let mid = (lo + hi + 1) / 2
      if history[mid].time <= time { lo = mid } else { hi = mid - 1 }
    }
    return history[lo]
  }

  /// Feed one sample. Returns a finished outcome when a candidate closes.
  package mutating func consume(_ s: Sample) -> (Outcome, start: Double, stop: Double)? {
    let t = s.time
    if let last = lastTime, t - last <= 0 || t - last > 0.2 {
      self = TravelDetector(up: up, down: down, armDelay: armDelay)
    }
    latestLid = s.lid
    let dt = lastTime.map { t - $0 } ?? 0
    lastTime = t
    if warmStart == nil { warmStart = t }
    // Seed gravity with a plain average for the first second.
    if t - warmStart! < 1 || gravityEstimate == nil {
      seeded += 1
      gravityEstimate = gravityEstimate.map { $0 + (s.accel - $0) / Double(seeded) } ?? s.accel
      return nil
    }
    let g = gravityEstimate!
    let n = simd_length(g)
    let r = (simd_dot(s.accel, g / n) - n) * Self.gravity
    integral += r * dt
    let spin = s.gyro.map(simd_length) ?? 0
    history.append(Point(time: t, velocity: integral, gravity: g, accel: s.accel, spin: spin, lid: s.lid))
    if candidate != nil { return moving(at: t) }

    if let first = history.first, t - first.time > 5 {
      history.removeFirst(history.prefix { t - $0.time > 5 }.count)
    }
    var change: [Double?] = []
    for w in Self.windows {
      if let p = point(before: t - w), t - p.time >= w * 0.9 { change.append(integral - p.velocity) } else { change.append(nil) }
    }
    var quiet = true
    for i in change.indices { if let d = change[i], abs(d) > 0.5 * threshold(i) { quiet = false } }
    if quiet {
      // Track gravity and the resting noise only while nothing looks like travel.
      gravityEstimate = g + (s.accel - g) * (1 - exp(-dt / 3))
      for i in change.indices {
        if let d = change[i] {
          sigma[i] = sqrt(max(0, sigma[i] * sigma[i] + (d * d - sigma[i] * sigma[i]) * (1 - exp(-dt / 20))))
        }
      }
    }
    guard t >= cooldownUntil, t - warmStart! >= arm else { return nil }
    for i in change.indices {
      guard let d = change[i], abs(d) >= threshold(i) else { continue }
      let opened = max(history[0].time, t - Self.windows[i] - 1)
      let anchor = point(before: opened) ?? history[0]
      let lids = history.filter { $0.time >= opened - 0.5 && $0.time <= opened }.compactMap(\.lid).sorted()
      candidate = Candidate(opened: opened, triggered: t, gravity: anchor.gravity,
                            lid: lids.isEmpty ? nil : lids[lids.count / 2], nextFit: t + 1)
      history.removeFirst(history.prefix { $0.time < opened }.count)
      return nil
    }
    return nil
  }

  /// A fresh velocity change well after the trigger of a candidate that never launched, once the
  /// velocity had returned to its level before the trigger. A hand resting on the desk can open a
  /// candidate seconds before the desk moves, and fits only look for a launch near the trigger.
  /// A slow real launch never returns to the starting level, so it is not re-opened.
  private func relaunch(_ c: Candidate, at t: Double) -> Double? {
    guard c.hint == nil, let base = history.first else { return nil }
    for i in Self.windows.indices {
      let w = Self.windows[i]
      guard let p = point(before: t - w), t - p.time >= w * 0.9, p.time >= c.triggered + 0.5,
        abs(p.velocity - base.velocity) < 0.5 * threshold(i), abs(integral - p.velocity) >= threshold(i)
      else { continue }
      return max(c.triggered + 0.5, t - w - 1)
    }
    return nil
  }

  /// Velocity relative to the gravity frozen just before the launch, averaged into 50 ms bins.
  private func series() -> (times: [Double], velocity: [Double]) {
    guard let c = candidate, let first = history.first else { return ([], []) }
    let n = simd_length(c.gravity), u = c.gravity / n
    var v = 0.0, previous = first.time
    var times: [Double] = [], velocity: [Double] = []
    var binStart = first.time, sumT = 0.0, sumV = 0.0, count = 0.0
    for p in history {
      v += (simd_dot(p.accel, u) - n) * Self.gravity * (p.time - previous)
      previous = p.time
      if p.time - binStart >= 0.05 && count > 0 {
        times.append(sumT / count)
        velocity.append(sumV / count)
        binStart = p.time
        sumT = 0; sumV = 0; count = 0
      }
      sumT += p.time; sumV += v; count += 1
    }
    if count > 0 { times.append(sumT / count); velocity.append(sumV / count) }
    return (times, velocity)
  }

  private mutating func moving(at t: Double) -> (Outcome, start: Double, stop: Double)? {
    guard var c = candidate, let latest = history.last else { return nil }
    c.spin = max(c.spin, latest.spin)
    candidate = c
    if c.spin > 18 {
      lastRejection = (.rotated, t)
      restart(at: t, settle: 3)
      return (.rotated, c.opened, t)
    }
    if let lid0 = c.lid, let lid = latest.lid, abs(lid - lid0) > Self.lidTolerance {
      lastRejection = (.lidMoved, t)
      restart(at: t, settle: 3)
      return (.lidMoved, c.opened, t)
    }
    if t - c.opened > 70 {
      restart(at: t, settle: 1.5)
      return (.incomplete, c.opened, t)
    }
    if let opened = relaunch(c, at: t) {
      // The trigger was a touch that left the desk still. A launch starts now: re-open here and
      // keep the gravity from before the touch.
      candidate = Candidate(opened: opened, triggered: t, gravity: c.gravity, lid: c.lid, nextFit: t + 1)
      history.removeFirst(history.prefix { $0.time < opened }.count)
      return nil
    }
    guard t >= c.nextFit else { return nil }
    c.nextFit = t + 0.25
    candidate = c
    let (times, velocity) = series()
    guard times.count > 20 else { return nil }
    let fit = TravelFit(times: times, velocity: velocity)
    let null = fit.nullSSE
    let starts = stride(from: c.opened, to: min(t - 0.8, c.triggered + 1.5), by: 0.1).map { $0 }
    guard !starts.isEmpty else { return nil }

    let offset = fit.offsetSSE(starts: stride(from: c.opened, to: t - 0.5, by: 0.1).map { $0 })

    // Travel hint: launched and holding speed, judged without drift so the sign is reliable.
    // A launch must also explain the data better than a sensor offset.
    let on = fit.best(starts: starts, ends: nil, maximumBias: 0)
    let holding = on.map {
      abs($0.speed) >= Self.minimumSpeed && $0.sse <= 0.35 * null && $0.rms <= 0.3 * abs($0.speed) && $0.sse <= offset
    } ?? false
    liveSpeed = holding ? on?.speed : nil
    if c.hint == nil, holding, let on, t - (on.start + on.rampUp) >= 0.6 {
      c.hint = on.speed > 0 ? .up : .down
      c.launch = on.start
      travelHint = c.hint
      candidate = c
    }
    // The best travel explanation so far: launching, travelling with drift, or a finished trip.
    let travelling = fit.best(starts: starts, ends: nil, maximumBias: Self.maximumBias)
    let recentEnds = stride(from: max(c.opened + 1.5, t - 4), to: t - 0.5, by: 0.1).map { $0 }
    let trip = recentEnds.isEmpty ? nil : fit.best(starts: starts, ends: recentEnds, maximumBias: Self.maximumBias)
    let travelSSE = [on, travelling, trip].compactMap { $0?.sse }.min() ?? null
    if t - c.triggered >= 4 && offset <= 0.5 * travelSSE {
      // Velocity keeps ramping: a sensor offset, not a desk. Learn the new gravity.
      restart(at: t, settle: 0.3)
      return (.noTravel, c.opened, t)
    }
    if c.hint == nil && t - c.triggered > 6 {
      if offset <= travelSSE {
        restart(at: t, settle: 0.3)
        return (.noTravel, c.opened, t)
      }
      // Nothing travel-like. Keep the gravity estimate so a launch starting now is still caught.
      candidate = nil
      liveSpeed = nil
      history.removeFirst(history.prefix { t - $0.time > 5 }.count)
      return (.noTravel, c.opened, t)
    }
    return finish(fit: fit, null: null, offset: offset, starts: starts, at: t, final: false)
  }

  private mutating func finish(fit: TravelFit, null: Double, offset: Double, starts: [Double], at t: Double, final: Bool)
    -> (Outcome, start: Double, stop: Double)?
  {
    guard var c = candidate else { return nil }
    let rest = final ? 0.5 : 1.5
    let ends = stride(from: max(c.opened + 1.5, t - 4), to: t - rest, by: 0.1).map { $0 }
    guard !ends.isEmpty, let trip = fit.best(starts: starts, ends: ends, maximumBias: Self.maximumBias) else { return nil }
    // Compare against "still travelling" with the same drift allowance, so drift is not a gentle stop.
    let travelling = fit.best(starts: starts, ends: nil, maximumBias: Self.maximumBias)
    guard trip.sse <= 0.5 * (travelling?.sse ?? null), trip.sse <= 0.25 * null, trip.sse <= 0.5 * offset else { return nil }
    let complete = abs(trip.speed) >= Self.minimumSpeed && trip.rms <= 0.3 * abs(trip.speed)
      && abs(trip.distance) >= Self.minimumDistance && trip.end - trip.start >= 2
    let previousEnd = c.lastEnd
    c.lastEnd = trip.end
    candidate = c
    if !complete { return nil }
    // Wait until the stop stays put as more rest arrives.
    if !final, previousEnd.map({ abs($0 - trip.end) > 0.2 }) ?? true { return nil }
    let measure = TravelMeasure(speed: trip.speed, distance: trip.distance, rampUp: trip.rampUp, rampDown: trip.rampDown)
    restart(at: t, settle: 1.5)
    return (.trip(measure), trip.start, trip.end)
  }

  /// Close an open candidate at the end of a recorded clip, accepting a shorter final rest.
  package mutating func finishClip() -> (Outcome, start: Double, stop: Double)? {
    guard let c = candidate, let t = lastTime else { return nil }
    let (times, velocity) = series()
    guard times.count > 20 else { return nil }
    let fit = TravelFit(times: times, velocity: velocity)
    let starts = stride(from: c.opened, to: min(t - 0.8, c.triggered + 1.5), by: 0.1).map { $0 }
    guard !starts.isEmpty else { return nil }
    let offset = fit.offsetSSE(starts: stride(from: c.opened, to: t - 0.5, by: 0.1).map { $0 })
    return finish(fit: fit, null: fit.nullSSE, offset: offset, starts: starts, at: t, final: true)
  }

  /// No standing desk travels farther than this in one trip.
  static let maximumDistance = 1.0

  /// Whether a measured trip fits the calibrated range for its direction.
  /// Speed identifies the desk (±35%). A desk can stop anywhere along its travel, and calibration
  /// may have recorded only part of it, so distance only needs to be physically plausible.
  package func matches(_ m: TravelMeasure) -> Bool {
    guard let range = m.speed > 0 ? up : down else { return true }
    let speed = abs(m.speed), distance = abs(m.distance)
    return speed >= range.speed.lowerBound * 0.65 && speed <= range.speed.upperBound * 1.35
      && distance >= Self.minimumDistance && distance <= Self.maximumDistance
  }
}
