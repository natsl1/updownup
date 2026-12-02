import DeskCore
import Foundation

func diagnostics(_ samples: [Sample]) throws {
  guard let first = samples.first, let last = samples.last, last.time > first.time else {
    throw Failure("Need at least two timestamped samples.")
  }
  var processor = SignalProcessor()
  var count = 0
  var square = 0.0
  var peak = 0.0
  for s in samples {
    if let f = processor.process(s) {
      square += f.vertical * f.vertical
      peak = max(peak, f.vibration)
      count += 1
    }
  }
  print(
    String(
      format: "%@ · %d samples · %.2f Hz · vertical RMS %.6f g · peak vibration %.6f g",
      first.origin.rawValue, samples.count, Double(samples.count - 1) / (last.time - first.time),
      sqrt(square / Double(max(1, count))), peak))
}
func command(_ a: [String]) throws {
  switch a.first {
  case "fit-replay", "fit-direction":
    guard (4...12).contains(a.count), a.count.isMultiple(of: 2) else {
      throw Failure("Expected an output path followed by pairs of UP and DOWN recordings.")
    }
    var up: [Signature] = []
    var down: [Signature] = []
    for i in stride(from: 2, to: a.count, by: 2) {
      for (index, file) in a[i...i + 1].enumerated() {
        let clip = try CSV.load(URL(fileURLWithPath: file))
        guard clip.first?.origin == .hardware else { throw Failure("Expected a hardware clip.") }
        let sig = try CalibrationEngine.signature(clip, learningDirection: a.first == "fit-direction")
        if index == 0 { up.append(sig) } else { down.append(sig) }
      }
    }
    let fit = a.first == "fit-direction" ? CalibrationEngine.directionReference : CalibrationEngine.replayReference
    let profile = try fit(up, down, .hardware)
    try JSONEncoder().encode(profile).write(to: URL(fileURLWithPath: a[1]), options: .atomic)
  case "fit-travel" where a.count >= 4 && a.count % 2 == 0:
    // Signal version 3: one or more rise/descent pairs, measured from velocity.
    var up: [Signature] = [], down: [Signature] = []
    for (i, path) in a.dropFirst(2).enumerated() {
      let rising = i.isMultiple(of: 2)
      let sig = try CalibrationEngine.travelSignature(try CSV.load(URL(fileURLWithPath: path)), rising: rising)
      if let m = sig.travel {
        print(String(format: "%@  %@  %.0f mm/s  %.0f cm  ramps %.1f/%.1f s", rising ? "UP  " : "DOWN",
                     URL(fileURLWithPath: path).lastPathComponent, m.speed * 1000, m.distance * 100, m.rampUp, m.rampDown))
      }
      if rising { up.append(sig) } else { down.append(sig) }
    }
    guard let profile = try CalibrationEngine.travelProfile(up: up, down: down) else { throw Failure("Need both directions.") }
    let encoder = JSONEncoder()
    try encoder.encode(profile).write(to: URL(fileURLWithPath: a[1]))
  case "replay", "trace":
    guard a.count >= 3 else { throw Failure("Expected a profile and one or more CSV files.") }
    let profile = try RecordingInput.json(Profile.self, at: URL(fileURLWithPath: a[1]))
    guard profile.validForReplay || profile.validForLiveDirection || profile.wellFormed else {
      throw Failure("Invalid profile.")
    }
    for path in a.dropFirst(2) {
      let samples = try CSV.load(URL(fileURLWithPath: path))
      guard samples[0].origin == profile.origin else { throw Failure("Mismatched sensor origin.") }
      if a.first == "trace" { print(URL(fileURLWithPath: path).lastPathComponent) }
      let reportHint: (Double, EventType?) -> Void = { time, hint in
        let title = hint == .up ? "Rising" : hint == .down ? "Lowering" : "Preview ended"
        print(String(format: "  %6.2f s  %@", time - samples[0].time, title))
      }
      let events = Analysis.events(samples, profile: profile, hintChanged: a.first == "trace" ? reportHint : nil)
      print(
        "\(URL(fileURLWithPath:path).lastPathComponent) | \(samples.count) samples | \(events.count) events"
      )
      for e in events {
        print(
          String(
            format: "  %.2f–%.2f s  %@  match %.3f  %@", e.start - samples[0].time,
            e.stop - samples[0].time, e.type.rawValue, e.confidence, e.reason))
      }
    }
  case "evaluate" where a.count == 3:
    let r = try FieldEvaluation.run(
      profileFile: URL(fileURLWithPath: a[1]), manifest: URL(fileURLWithPath: a[2]))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try encoder.encode(r), as: UTF8.self))
    func metric(_ x: Double?) -> String { x.map { String(format: "%.4f", $0) } ?? "N/A" }
    print(
      "Recall \(metric(r.recall)) · direction accuracy \(metric(r.directionAccuracy)) · false transitions/hour \(metric(r.falsePerHour))"
    )
  case "inspect" where a.count == 2:
    try diagnostics(CSV.load(URL(fileURLWithPath: a[1])))
  case "synthetic" where a.count == 2:
    let samples = (0..<1800).map { Synthetic.sample(index: $0, start: 0) }
    try CSV.save(samples, to: URL(fileURLWithPath: a[1]))
    try diagnostics(samples)
  case "record" where a.count == 4:
    guard let label = Label(rawValue: a[1]), let seconds = Int(a[2]), (1...3600).contains(seconds)
    else { throw Failure("Use UP, DOWN, IDLE or OTHER and 1–3600 seconds.") }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
      .appendingPathComponent("desk-sensor")
    p.arguments = ["--activate", "--seconds", String(seconds)]
    let pipe = Pipe()
    p.standardOutput = pipe
    try p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else {
      throw Failure("Hardware reader failed. No recording saved.")
    }
    let samples = try String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
      .dropFirst().map {
        var sample = try CSV.parse($0)
        sample.label = label
        return sample
      }
    try CSV.save(samples, to: URL(fileURLWithPath: a[3]))
    try diagnostics(samples)
  default:
    throw Failure(
      "deskdiag inspect FILE | synthetic FILE | record LABEL SECONDS FILE | evaluate PROFILE MANIFEST | fit-replay OUT UP DOWN [UP DOWN ...] | fit-direction OUT UP DOWN UP DOWN [UP DOWN ...] | fit-travel OUT UP DOWN [UP DOWN ...] | replay PROFILE FILE ... | trace PROFILE FILE ..."
    )
  }
}
do { try command(Array(CommandLine.arguments.dropFirst())) } catch {
  FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
  exit(1)
}
