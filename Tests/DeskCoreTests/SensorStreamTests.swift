import XCTest
@testable import DeskCore

final class SensorStreamTests: XCTestCase {
  private func encode(_ samples: [Sample]) -> Data {
    var data = Data("DTS1".utf8)
    for s in samples {
      let g = s.gyro ?? Vector(repeating: .nan)
      for n in [s.time, s.accel.x, s.accel.y, s.accel.z, g.x, g.y, g.z] {
        withUnsafeBytes(of: n.bitPattern.littleEndian) { data.append(contentsOf: $0) }
      }
    }
    return data
  }

  func testEveryPipeSplitIncludingMissingGyro() throws {
    let samples = [Sample(100, Vector(-0.25, 0.5, 1), nil, .other, .hardware),
                   Sample(100.0075, Vector(0.01, 0, 1), Vector(-1, 2, 3), .other, .hardware)]
    let stream = encode(samples)
    for cut in 0...stream.count {
      var decoder = SensorStreamDecoder()
      let decoded = try decoder.read(stream.prefix(cut)) + decoder.read(stream.suffix(from: cut))
      try decoder.finish()
      XCTAssertEqual(decoded.map(\.time), samples.map(\.time))
      XCTAssertEqual(decoded.map(\.accel), samples.map(\.accel))
      XCTAssertEqual(decoded.map(\.gyro), samples.map(\.gyro))
      XCTAssertTrue(decoded.allSatisfy { $0.origin == .hardware && $0.label == .other })
    }
  }

  func testLidAngleStreamCarriesTheHingeAngle() throws {
    var data = Data("DTS2".utf8)
    for (t, lid) in [(1.0, 130.0), (1.0075, Double.nan)] {
      for n in [t, 0, 0, 1, 0, 0, 0, lid] {
        withUnsafeBytes(of: n.bitPattern.littleEndian) { data.append(contentsOf: $0) }
      }
    }
    var decoder = SensorStreamDecoder()
    let decoded = try decoder.read(data)
    try decoder.finish()
    XCTAssertEqual(decoded.map(\.lid), [130, nil])
    XCTAssertEqual(decoded.map(\.time), [1.0, 1.0075])
  }

  func testBrokenFramesCannotBecomeMeasurements() throws {
    var decoder = SensorStreamDecoder()
    XCTAssertThrowsError(try decoder.read(Data("DTS9".utf8)))
    for bad in [Vector(.nan, 0, 1), Vector(.infinity, 0, 0)] {
      var invalid = SensorStreamDecoder()
      XCTAssertThrowsError(try invalid.read(encode([Sample(1, .zero, bad, .other, .hardware)])))
    }
    var partial = SensorStreamDecoder()
    XCTAssertTrue(try partial.read(encode([Sample(1, .zero, nil, .other, .hardware)]).dropLast()).isEmpty)
    XCTAssertThrowsError(try partial.finish())
  }

  func testSavedTripsKeepPreviewAndEventTimingAcrossTransport() throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("recordings/desk-trips")
    let clips = try ["A", "B", "C", "D"].map { try CSV.load(folder.appendingPathComponent($0 + ".csv")) }
    let signatures = try clips.map(CalibrationEngine.signature)
    let profile = try CalibrationEngine.directionReference(up: [signatures[1], signatures[2]],
      down: [signatures[0], signatures[3]], origin: .hardware)
    for (clip, expected) in zip(clips, [EventType.descending, .ascending, .ascending, .descending]) {
      let wire = encode(clip)
      var decoded: [Sample] = [], decoder = SensorStreamDecoder()
      for offset in stride(from: 0, to: wire.count, by: 751) {
        decoded += try decoder.read(wire[offset..<min(offset + 751, wire.count)])
      }
      try decoder.finish()
      var oldHints: [Double] = [], newHints: [Double] = []
      let old = Analysis.events(clip, profile: profile) { time, _ in oldHints.append(time) }
      let new = Analysis.events(decoded, profile: profile) { time, _ in newHints.append(time) }
      XCTAssertEqual(decoded.count, clip.count)
      XCTAssertEqual(new.map(\.type), [expected])
      XCTAssertEqual(new.map(\.decided), old.map(\.decided))
      XCTAssertEqual(newHints, oldHints)
      XCTAssertEqual(newHints.count, 2)
    }
  }
}
