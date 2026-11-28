import Foundation

package struct Profile: Codable {
  package var directionOnly: Bool?
  package let replayOnly: Bool?
  package let signalVersion: Int?
  package let origin: Origin
  package let up, down: [Signature]
  package let created: Date
  package func score(_ s: Signature, against templates: [Signature], corroborateWithDuration: Bool = false) -> Double {
    let scores = templates.map { ref -> Double in
      guard s.onset * ref.onset > 0 && s.braking * ref.braking > 0 else { return 0 }
      func ratio(_ a: Double, _ b: Double) -> Double { min(a, b) / max(1e-9, max(a, b)) }
      if signalVersion == 2 {
        // Pulse spacing is stable across full preset trips. Motor harmonics vary with load.
        let start = ratio(abs(s.onset), abs(ref.onset))
        let brake = ratio(abs(s.braking), abs(ref.braking))
        let pulses = (start + brake) / 2
        if directionOnly == true {
          let vibration = ratio(s.rms, ref.rms)
          let motionScore = 0.50 * pulses + 0.35 * vibration + 0.15 * ratio(s.duty, ref.duty)
          guard corroborateWithDuration, s.duty >= 0.85, min(start, brake) >= 0.5, vibration >= 0.5
          else { return motionScore }
          let duration = ratio(s.duration, ref.duration)
          guard duration >= 0.90 else { return motionScore }
          // On a sustained, directionally previewed trip, spacing between pulses can
          // explain a moderate mismatch in motor strength. Keep strong short trips valid.
          return motionScore + 0.20 * max(0, duration - vibration)
        }
        return 0.45 * ratio(s.duration, ref.duration) + 0.20 * pulses
          + 0.15 * ratio(s.rms, ref.rms) + 0.10 * ratio(s.duty, ref.duty)
          + 0.10 * max(0, s.correlation(with: ref))
      }
      let freq = ref.frequency > 0 && s.frequency > 0 ? ratio(s.frequency, ref.frequency) : 0.5
      return 0.5 * max(0, s.correlation(with: ref)) + 0.22 * ratio(s.duration, ref.duration)
        + 0.18 * ratio(s.rms, ref.rms) + 0.1 * freq
    }.sorted()
    guard !scores.isEmpty else { return 0 }
    let middle = scores.count / 2
    if signalVersion == 2 && scores.count.isMultiple(of: 2) {
      return (scores[middle - 1] + scores[middle]) / 2
    }
    return scores[middle]
  }
  // Compare the signed endpoints, their spacing and the shape of the vertical signal.
  // Require agreement with a majority of the saved trips (both in a two-trip profile).
  static func pulsePairScore(_ sample: Signature, against templates: [Signature]) -> Double {
    guard sample.directional, sample.peakAngle < 3.5, sample.peakGyro < 9, !templates.isEmpty else { return 0 }
    let scores = templates.map { ref -> Double in
      let start = sample.onset / ref.onset, brake = sample.braking / ref.braking
      let time = sample.duration / ref.duration
      guard (0.55...1.8).contains(start), (0.55...1.8).contains(brake),
            (0.80...1.20).contains(time), sample.correlation(with: ref) >= 0.70 else { return 0 }
      return 0.40 * min(time, 1 / time) + 0.30 * min(start, 1 / start) + 0.30 * min(brake, 1 / brake)
    }.sorted()
    return scores[(scores.count - 1) / 2]
  }
  package var wellFormed: Bool {
    directionOnly != true && replayOnly != true && validTemplates(minimum: 3)
  }
  package var validForReplay: Bool {
    directionOnly != true && replayOnly == true && signalVersion == 2 && validTemplates(minimum: 1)
  }
  package var validForLiveDirection: Bool {
    guard directionOnly == true, replayOnly == false, signalVersion == 2, origin == .hardware,
      validTemplates(minimum: 2)
    else { return false }
    return directionExamplesAgree(up) && directionExamplesAgree(down)
  }

  fileprivate func directionExamplesAgree(_ group: [Signature]) -> Bool {
    group.indices.allSatisfy { i in
      let sample = group[i]
      let others = group.indices.filter { $0 != i }.map { group[$0] }
      guard !sample.relocated else { return false }
      if sample.cleanPulsePair == true, others.isEmpty || Self.pulsePairScore(sample, against: others) >= TransitionDetector.directionThreshold {
        return true
      }
      return sample.duty > 0.55 && (others.isEmpty || score(sample, against: others) >= TransitionDetector.directionThreshold)
    }
  }
  fileprivate static func validExample(_ sample: Signature) -> Bool {
    sample.directional && sample.shape.count == 16 && sample.shape.allSatisfy(\.isFinite)
      && (1.2...55).contains(sample.duration) && sample.rms > 0
  }

  private func validTemplates(minimum: Int) -> Bool {
    (signalVersion == nil || signalVersion == 2)
      && [up, down].allSatisfy { group in
        (minimum...5).contains(group.count)
          && group.allSatisfy(Self.validExample)
      } && up.allSatisfy { $0.onset * up[0].onset > 0 }
      && down.allSatisfy { $0.onset * up[0].onset < 0 }
  }
}
extension Profile {
  package init(validating previous: Profile, at date: Date) {
    self.init(
      directionOnly: previous.directionOnly, replayOnly: previous.replayOnly, signalVersion: previous.signalVersion,
      origin: previous.origin, up: previous.up, down: previous.down, created: date)
  }
}
package enum CalibrationEngine {
  package static func signature(_ clip: [Sample]) throws -> Signature {
    try signature(clip, learningDirection: false)
  }

  package static func signature(_ clip: [Sample], learningDirection: Bool) throws -> Signature {
    guard let first = clip.first, let last = clip.last,
      clip.allSatisfy({ $0.origin == first.origin && $0.valid }),
      zip(clip, clip.dropFirst()).allSatisfy({ $1.time > $0.time && $1.time - $0.time < 0.2 })
    else {
      throw Failure("Capture interrupted or invalid. Record the whole trip again.")
    }
    let events = Analysis.events(clip, learningDirection: learningDirection)
    guard events.count == 1, let e = events.first, e.start - first.time > 0.65,
      last.time - e.stop >= 0.48,
      e.features.duration >= 1.2, e.features.directional, !e.features.relocated,
      e.features.duty > 0.45 || (learningDirection && e.features.cleanPulsePair == true)
    else {
      throw Failure(
        "Couldn’t pick out a full desk movement. Leave the desk still for a second before and after it moves."
      )
    }
    return e.features
  }
  /// A small calibration set may be used to study replay, but never as a live validated profile.
  package static func replayReference(up: [Signature], down: [Signature], origin: Origin) throws
    -> Profile
  {
    let p = Profile(
      replayOnly: true, signalVersion: 2, origin: origin, up: up, down: down, created: Date())
    guard p.validForReplay else {
      throw Failure("Replay needs consistent, opposite signed trips in both directions.")
    }
    return p
  }
  package static func train(up: [Signature], down: [Signature], origin: Origin) throws -> Profile {
    let p = Profile(
      replayOnly: false, signalVersion: 2, origin: origin, up: up, down: down, created: Date())
    guard p.wellFormed else {
      throw Failure("The recordings need to show three distinct rises and three distinct descents.")
    }
    for group in [up, down] {
      for i in group.indices {
        let others = group.enumerated().compactMap { $0.offset == i ? nil : $0.element }
        guard p.score(group[i], against: others) >= 0.81,
          others.allSatisfy({
            min($0.duration, group[i].duration) / max($0.duration, group[i].duration) > 0.80
          })
        else {
          throw Failure("Runs are inconsistent. Check laptop placement and repeat calibration.")
        }
      }
    }
    return p
  }
  /// A guide may accept an individual trip, but only a complete live profile may be installed.
  package static func guidedDirectionProfile(up: [Signature], down: [Signature]) throws -> Profile? {
    let p = Profile(directionOnly: true, replayOnly: false, signalVersion: 2, origin: .hardware,
                    up: up, down: down, created: Date())
    guard up.allSatisfy(Profile.validExample), p.directionExamplesAgree(up) else { throw Failure("The rise did not match. Record this rise again.") }
    guard down.allSatisfy(Profile.validExample), p.directionExamplesAgree(down) else { throw Failure("The descent did not match. Record this descent again.") }
    if let rise = up.first, let descent = down.first, rise.onset * descent.onset >= 0 {
      throw Failure("The rise and descent must start in opposite directions.")
    }
    guard up.count >= 2 && down.count >= 2 else { return nil }
    guard p.validForLiveDirection else { throw Failure("The four trips could not confirm both directions.") }
    return p
  }

  package static func directionReference(up: [Signature], down: [Signature], origin: Origin) throws -> Profile {
    let p = Profile(directionOnly: true, replayOnly: false, signalVersion: 2, origin: origin,
                    up: up, down: down, created: Date())
    guard p.validForLiveDirection else {
      throw Failure("Direction tracking needs at least two consistent hardware recordings per direction.")
    }
    return p
  }
  package static func validate(_ profile: Profile, up: Signature, down: Signature) throws {
    guard TransitionDetector.classify(up, profile: profile).0 == .up,
      TransitionDetector.classify(down, profile: profile).0 == .down
    else {
      throw Failure("The last pair didn’t match the earlier rises and descents. The new profile couldn’t be saved.")
    }
  }
  package static func demoProfile() throws -> Profile {
    func clip(_ down: Bool, _ duration: Double) throws -> Signature {
      let offset = down ? Int((duration + 4) * 100) : 0
      return try signature(
        (0..<Int((duration + 4) * 100)).map {
          Synthetic.sample(index: $0 + offset, start: 0, duration: duration)
        })
    }
    let lengths = [4.75, 5.0, 5.25]
    let p = try train(
      up: lengths.map { try clip(false, $0) }, down: lengths.map { try clip(true, $0) },
      origin: .synthetic)
    try validate(p, up: clip(false, 4.90), down: clip(true, 4.90))
    return p
  }
}
