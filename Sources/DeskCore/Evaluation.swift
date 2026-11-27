import Foundation

package struct TruthEvent: Codable {
  package init(direction: Label, start: Double, stop: Double) {
    self.direction = direction
    self.start = start
    self.stop = stop
  }
  package let direction: Label
  package let start, stop: Double  // Seconds from first CSV sample, independently annotated.
}
package struct EvaluationClip: Codable {
  package init(file: String, events: [TruthEvent]) {
    self.file = file
    self.events = events
  }
  package let file: String
  package let events: [TruthEvent]
}
package struct EvaluationResult: Encodable {
  package var files = 0, expected = 0, detected = 0, correctDirection = 0, falseTransitions = 0
  package var observedSeconds = 0.0, latencies: [Double] = []
  package init() {}
  package var recall: Double? { expected == 0 ? nil : Double(detected) / Double(expected) }
  package var directionAccuracy: Double? {
    detected == 0 ? nil : Double(correctDirection) / Double(detected)
  }
  package var falsePerHour: Double? {
    observedSeconds > 0 ? 3600 * Double(falseTransitions) / observedSeconds : nil
  }
  package mutating func add(_ clip: [Sample], events: [TruthEvent], profile: Profile) throws {
    guard profile.origin == .hardware && profile.wellFormed, let first = clip.first,
      let last = clip.last,
      first.origin == .hardware, last.time > first.time,
      clip.allSatisfy({ $0.origin == .hardware }),
      zip(clip, clip.dropFirst()).allSatisfy({ (0.00001...0.2).contains($1.time - $0.time) })
    else {
      throw Failure("Evaluation requires a continuous hardware recording and a hardware profile.")
    }
    let duration = last.time - first.time
    var lastEnd = 0.0
    for e in events {
      guard [.up, .down].contains(e.direction), e.start >= lastEnd, e.stop > e.start,
        e.stop <= duration
      else {
        throw Failure(
          "Ground truth must contain ordered, nonoverlapping full trips within the clip.")
      }
      lastEnd = e.stop
    }
    let predictions = Analysis.events(clip, profile: profile).filter {
      [.up, .down].contains($0.type)
    }
    var used = Set<Int>()
    for truth in events {
      let match = predictions.indices.filter { i in
        let p = predictions[i]
        let start = p.start - first.time
        let stop = p.stop - first.time
        let overlap = max(0, min(stop, truth.stop) - max(start, truth.start))
        let union = max(stop, truth.stop) - min(start, truth.start)
        return !used.contains(i) && union > 0 && overlap / union >= 0.5
      }.min {
        abs(predictions[$0].stop - first.time - truth.stop)
          < abs(predictions[$1].stop - first.time - truth.stop)
      }
      if let match {
        used.insert(match)
        detected += 1
        if (predictions[match].type == .up) == (truth.direction == .up) { correctDirection += 1 }
        latencies.append(predictions[match].decided - first.time - truth.stop)
      }
    }
    files += 1
    observedSeconds += duration
    expected += events.count
    falseTransitions += predictions.count - used.count
  }
}
package enum FieldEvaluation {
  package static func run(profileFile: URL, manifest: URL) throws -> EvaluationResult {
    let p = try RecordingInput.json(Profile.self, at: profileFile)
    let directory = (try manifest.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true
    let base = (directory ? manifest : manifest.deletingLastPathComponent()).resolvingSymlinksInPath().standardizedFileURL
    let manifests =
      directory
      ? try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasSuffix(".trial.json") } : [manifest]
    let entries: [EvaluationClip] = try manifests.flatMap {
      guard $0.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent().path == base.path else {
        throw Failure("Choose a manifest inside the evaluation directory.")
      }
      return try RecordingInput.json([EvaluationClip].self, at: $0)
    }
    guard !entries.isEmpty else { throw Failure("Empty evaluation manifest.") }
    var result = EvaluationResult()
    var used = [ClosedRange<Double>]()
    for entry in entries {
      let url = base.appendingPathComponent(entry.file)
        .resolvingSymlinksInPath()
      guard url.standardizedFileURL.pathComponents.starts(with: base.pathComponents),
        url.pathExtension.lowercased() == "csv", !url.pathComponents.contains("calibration") else {
        throw Failure("Choose evaluation CSV files inside the manifest directory.")
      }
      let samples = try CSV.load(url)
      let time = samples.first!.time...samples.last!.time
      guard !used.contains(where: { $0.overlaps(time) }),
        time.lowerBound > p.created.timeIntervalSince1970
      else {
        throw Failure("Use distinct recordings captured after profile training and validation.")
      }
      used.append(time)
      try result.add(samples, events: entry.events, profile: p)
    }
    return result
  }
}
