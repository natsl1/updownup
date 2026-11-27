import Darwin
import XCTest
@testable import DeskCore

final class ReleaseInputTests: XCTestCase {
  func testPublishedRecordingsUseOnlyElapsedTime() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("recordings")
    let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
    var count = 0
    for case let file as URL in files where file.pathExtension == "csv" {
      let samples = try CSV.load(file)
      XCTAssertEqual(samples.first?.time, 0, file.lastPathComponent)
      XCTAssertLessThan(try XCTUnwrap(samples.last).time, 120, file.lastPathComponent)
      count += 1
    }
    XCTAssertEqual(count, 5)
    let profile = try RecordingInput.json(Profile.self, at: root.appendingPathComponent("desk-trips/replay-profile.json"))
    XCTAssertEqual(profile.created.timeIntervalSinceReferenceDate, 0)
  }

  private var dir: URL!
  override func setUpWithError() throws {
    dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
  }
  override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

  func testCSVAcrossChunksAndFinalUnterminatedRow() throws {
    let url = dir.appendingPathComponent("trip.csv")
    let lines = (0..<8000).map { CSV.line(Synthetic.sample(index: $0, start: 0)) }
    try ([CSV.header] + lines).joined(separator: "\r\n").write(to: url, atomically: true, encoding: .utf8)
    let samples = try CSV.load(url)
    XCTAssertEqual(samples.count, lines.count)
    XCTAssertEqual(samples.last?.time, 79.99)
    XCTAssertEqual(samples.first?.gyro, .zero)
    try ([CSV.header] + lines).joined(separator: "\u{2028}").write(to: url, atomically: true, encoding: .utf8)
    XCTAssertEqual(try CSV.load(url).count, lines.count)
  }

  func testRejectsNonRegularAndOversizeRecordingInputs() throws {
    let pipe = dir.appendingPathComponent("input")
    XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
    XCTAssertThrowsError(try CSV.load(pipe))
    let json = dir.appendingPathComponent("profile.json")
    try Data(count: 4_000_001).write(to: json)
    XCTAssertThrowsError(try RecordingInput.json(Profile.self, at: json)) {
      XCTAssertTrue($0.localizedDescription.contains("limit"))
    }
  }

  func testManifestMustKeepResolvedClipsInsideItsDirectory() throws {
    let clips = dir.appendingPathComponent("evaluation")
    let store = SessionStore(directory: clips)
    let outside = dir.appendingPathComponent("outside.csv")
    try CSV.save([Synthetic.sample(index: 0, start: 0)], to: outside)
    let profile = try CalibrationEngine.demoProfile()
    try store.write(profile, "profile.json")
    try FileManager.default.createSymbolicLink(at: clips.appendingPathComponent("link.csv"), withDestinationURL: outside)
    for name in ["../outside.csv", "link.csv"] {
      try store.write([EvaluationClip(file: name, events: [])], "test.trial.json")
      XCTAssertThrowsError(try FieldEvaluation.run(profileFile: clips.appendingPathComponent("profile.json"), manifest: clips)) {
        XCTAssertTrue($0.localizedDescription.contains("inside the manifest directory"))
      }
    }
  }

  func testStoredControlValuesStayRepresentable() {
    var prefs = Preferences()
    prefs.sitMinutes = .max
    prefs.standMinutes = -10
    prefs.idleMinutes = 0
    prefs.sensitivity = 1e250
    let safe = prefs.withinControlRanges()
    XCTAssertEqual(safe.sitMinutes, 240)
    XCTAssertEqual(safe.standMinutes, 1)
    XCTAssertEqual(safe.idleMinutes, 1)
    XCTAssertEqual(safe.sensitivity, 1.5)
  }
}
