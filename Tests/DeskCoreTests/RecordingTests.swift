import XCTest

@testable import DeskCore

final class RecordingTests: XCTestCase {
  func testRoundTripAndMissingGyro() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    var sample = Synthetic.sample(index: 42, start: 0)
    sample.gyro = nil
    try CSV.save([sample], to: file)
    let result = try XCTUnwrap(CSV.load(file).first)
    XCTAssertEqual(result.accel, sample.accel)
    XCTAssertNil(result.gyro)
    XCTAssertEqual(result.origin, .synthetic)
    XCTAssertThrowsError(try CSV.parse("0,nan,0,1,,,,UP,hardware"))
  }
}
