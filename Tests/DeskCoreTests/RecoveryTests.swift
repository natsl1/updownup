import Foundation
import XCTest

@testable import DeskCore

final class RecoveryTests: XCTestCase {
  func testAmbiguousOrPartialTravelInvalidatesPhysicalState() throws {
    let p = try CalibrationEngine.demoProfile()
    let complete = (0..<900).map { Synthetic.sample(index: $0, start: 0) }
    let short = (0..<650).map { Synthetic.sample(index: $0, start: 0, duration: 2) }
    var state = DeskStateManager()
    state.set(.sitting)
    let up = try XCTUnwrap(Analysis.events(complete, profile: p).first)
    state.apply(up)
    XCTAssertEqual(state.stable, .standing)
    state.apply(try XCTUnwrap(Analysis.events(short, profile: p).first))
    XCTAssertEqual(state.stable, .unknown)
    XCTAssertEqual(state.archive.completions.count, 1)
    state.apply(up)
    XCTAssertEqual(state.stable, .standing)
    state.apply(try XCTUnwrap(Analysis.events(complete).first))
    XCTAssertEqual(state.stable, .unknown)
  }
  func testQuietInputAndIntermittentTypingDoNotConfirmTravel() throws {
    let p = try CalibrationEngine.demoProfile()
    let clip = (0..<3000).map { i -> Sample in
      let t = Double(i) / 100
      let burst = (i % 57) < 7 ? 0.018 * sin(2 * .pi * 19 * t) : 0
      return Sample(t, Vector(burst, 0, 1 + burst), nil, .other, .synthetic)
    }
    XCTAssertFalse(Analysis.events(clip, profile: p).contains { [.up, .down].contains($0.type) })
  }
  func testEvaluationDirectoryRefusesReplayOfTrainingOrSyntheticData() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = SessionStore(directory: dir)
    defer { try? FileManager.default.removeItem(at: dir) }
    let demo = try CalibrationEngine.demoProfile()
    let profile = try CalibrationEngine.train(up: demo.up, down: demo.down, origin: .hardware)
    try store.write(profile, "profile.json")
    let file = dir.appendingPathComponent("fixture.csv")
    let manifest = [EvaluationClip(file: file.lastPathComponent, events: [])]
    try store.write(manifest, "fixture.trial.json")
    func evaluate() throws -> EvaluationResult {
      try FieldEvaluation.run(
        profileFile: dir.appendingPathComponent("profile.json"), manifest: dir)
    }
    // Exercise provenance and time guards using only in-memory mathematical fixtures.
    var samples = (0..<150).map {
      Synthetic.sample(index: $0, start: profile.created.timeIntervalSince1970 + 10)
    }
    try CSV.save(samples, to: file)
    XCTAssertThrowsError(try evaluate())
    for i in samples.indices {
      samples[i].origin = .hardware
      samples[i].time -= 100
    }
    try CSV.save(samples, to: file)
    XCTAssertThrowsError(try evaluate())
    for i in samples.indices { samples[i].time += 100 }
    try CSV.save(samples, to: file)
    XCTAssertEqual(try evaluate().files, 1)
    try store.write(manifest, "duplicate.trial.json")
    XCTAssertThrowsError(try evaluate())
  }
}
