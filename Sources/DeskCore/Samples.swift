import Foundation
import simd

package typealias Vector = SIMD3<Double>
package enum Origin: String, Codable { case hardware, synthetic }
package enum Label: String, CaseIterable, Codable {
  case up = "UP"
  case down = "DOWN"
  case idle = "IDLE"
  case other = "OTHER"
}
package enum Source: String {
  case hardware = "Live hardware"
  case replay = "Recorded replay"
  case synthetic = "Synthetic demo"
}
package struct Failure: LocalizedError {
  package let message: String
  package init(_ message: String) { self.message = message }
  package var errorDescription: String? { message }
}
package struct Sample {
  package var time: Double
  package var accel: Vector
  package var gyro: Vector?
  package var label: Label
  package var origin: Origin
  /// Display hinge angle in degrees, when the Mac reports one.
  package var lid: Double?
  package init(_ time: Double, _ accel: Vector, _ gyro: Vector?, _ label: Label, _ origin: Origin, lid: Double? = nil) {
    self.time = time
    self.accel = accel
    self.gyro = gyro
    self.label = label
    self.origin = origin
    self.lid = lid
  }
  package var valid: Bool {
    time.isFinite && abs(time) < 1e11 && simd_length(accel).isFinite && simd_length(accel) <= 16
      && (gyro.map { simd_length($0) <= 4000 } ?? true)
      && (lid.map { $0.isFinite && (0...360).contains($0) } ?? true)
  }
}
package enum CSV {
  package static let header = "time_s,ax_g,ay_g,az_g,gx_dps,gy_dps,gz_dps,label,source,lid_deg"
  /// Recordings made before the lid angle column was added.
  package static let headerWithoutLid = "time_s,ax_g,ay_g,az_g,gx_dps,gy_dps,gz_dps,label,source"
  package static func parse(_ line: Substring, columns: Int = 10) throws -> Sample {
    let p = line.split(separator: ",", omittingEmptySubsequences: false)
    guard p.count == columns, let t = Double(p[0]), let x = Double(p[1]), let y = Double(p[2]),
      let z = Double(p[3]),
      let label = Label(rawValue: String(p[7])), let origin = Origin(rawValue: String(p[8]))
    else {
      throw Failure("Invalid CSV row or source label.")
    }
    var gyro: Vector?
    if !p[4...6].allSatisfy(\.isEmpty) {
      guard let x = Double(p[4]), let y = Double(p[5]), let z = Double(p[6]) else {
        throw Failure("Incomplete gyroscope vector.")
      }
      gyro = Vector(x, y, z)
    }
    var lid: Double?
    if columns == 10 && !p[9].isEmpty {
      guard let degrees = Double(p[9]) else { throw Failure("Invalid lid angle.") }
      lid = degrees
    }
    let sample = Sample(t, Vector(x, y, z), gyro, label, origin, lid: lid)
    guard sample.valid else { throw Failure("Nonfinite or out-of-range measurement.") }
    return sample
  }
  package static func line(_ s: Sample) -> String {
    let g = s.gyro.map { "\($0.x),\($0.y),\($0.z)" } ?? ",,"
    let lid = s.lid.map { String(format: "%.0f", $0) } ?? ""
    return
      "\(s.time),\(s.accel.x),\(s.accel.y),\(s.accel.z),\(g),\(s.label.rawValue),\(s.origin.rawValue),\(lid)"
  }
  package static func load(_ url: URL) throws -> [Sample] {
    var tail = Data()
    var samples: [Sample] = []
    var needsHeader = true
    var columns = 10
    let maxRowBytes = 65_536
    func parseBlock(_ bytes: Data.SubSequence) throws {
      guard let text = String(data: bytes, encoding: .utf8) else { throw Failure("Expected a UTF-8 CSV file.") }
      for line in text.split(whereSeparator: \.isNewline) {
        if needsHeader {
          guard line == header || line == headerWithoutLid else { throw Failure("Expected a updownup CSV header.") }
          columns = line == header ? 10 : 9
          needsHeader = false
          continue
        }
        guard line.utf8.count <= maxRowBytes else { throw Failure("CSV row is too long.") }
        let sample = try parse(line, columns: columns)
        if let last = samples.last, last.time >= sample.time || last.origin != sample.origin {
          throw Failure("Time must increase and capture source must stay constant.")
        }
        samples.append(sample)
      }
    }
    try RecordingInput.chunks(at: url, limit: 128_000_000) { chunk, fileBytes in
      tail.append(chunk)
      // Finish at a line boundary; CRLF split between two reads produces an empty line.
      let end: Data.Index?
      if let index = tail.lastIndex(where: { $0 == 10 || $0 == 13 }) {
        end = index
      } else {
        // Preserve the other newline forms accepted by Swift's isNewline.
        let separators = ["\u{b}", "\u{c}", "\u{85}", "\u{2028}", "\u{2029}"]
        end = separators.compactMap { tail.range(of: Data($0.utf8), options: .backwards)?.upperBound }.max().map { $0 - 1 }
      }
      if let end {
        let block = tail[...end]
        let firstBlock = samples.isEmpty
        try parseBlock(block)
        if firstBlock && !samples.isEmpty {
          let estimate = min(262_144, samples.count * fileBytes / block.count)
          samples.reserveCapacity(estimate)
        }
        tail.removeSubrange(...end)
      }
      guard tail.count <= maxRowBytes else { throw Failure("CSV row is too long.") }
    }
    try parseBlock(tail[...])
    guard !samples.isEmpty else { throw Failure("Expected a updownup CSV with samples.") }
    return samples
  }
  package static func save(_ samples: [Sample], to url: URL) throws {
    guard !samples.isEmpty else { throw Failure("No samples to save.") }
    try (header + "\n" + samples.map(line).joined(separator: "\n") + "\n").write(
      to: url, atomically: true, encoding: .utf8)
  }
}
package enum Synthetic {
  // Known mathematical fixture, deliberately simple. Each cycle includes both directions.
  package static func sample(index: Int, start: Double, duration: Double = 5) -> Sample {
    let time = Double(index) / 100
    let block = duration + 4
    let u = time.truncatingRemainder(dividingBy: block) - 2
    let up = Int(time / block).isMultiple(of: 2)
    var linear = 0.00025 * sin(time * 174)
    var vibration = 0.0
    var label = Label.idle
    if u >= 0 && u < duration {
      label = up ? .up : .down
      let sign = up ? 1.0 : -1.0
      let edge = 0.42
      if u < edge { linear += sign * 0.044 * sin(.pi * u / edge) }
      if u > duration - edge { linear -= sign * 0.044 * sin(.pi * (duration - u) / edge) }
      vibration = 0.009 * sin(2 * .pi * 18 * u)
    }
    return Sample(
      start + time, Vector(vibration * 0.4, 0, 1 + linear + vibration), .zero, label, .synthetic)
  }
}
