import Foundation

package protocol SensorProvider: AnyObject {
  var source: Source { get }
  func start(batch: @escaping ([Sample]) -> Void, ended: @escaping (String) -> Void)
  func stop()
}

// All deliveries occur on the main run loop. Clients invalidate previous deliveries on a source change.
package final class TimedProvider: SensorProvider {
  package let source: Source
  private let recording: [Sample]
  private var timer: Timer?
  package init(synthetic: Void = ()) {
    source = .synthetic
    recording = []
  }
  package init(recording: [Sample]) {
    self.recording = recording
    source = .replay
  }
  package func start(batch: @escaping ([Sample]) -> Void, ended: @escaping (String) -> Void) {
    stop()
    let clock = ProcessInfo.processInfo.systemUptime
    let epoch = Date().timeIntervalSince1970
    var index = 0
    let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] timer in
      guard let self else {
        timer.invalidate()
        return
      }
      let elapsed = ProcessInfo.processInfo.systemUptime - clock
      var frames: [Sample] = []
      if self.source == .synthetic {
        let limit = Int(elapsed * 100)
        index = max(index, limit - 100)
        while index <= limit {
          frames.append(Synthetic.sample(index: index, start: epoch))
          index += 1
        }
      } else if let first = self.recording.first {
        while index < self.recording.count && self.recording[index].time - first.time <= elapsed
          && frames.count < 4096
        {
          frames.append(self.recording[index])
          index += 1
        }
      }
      if !frames.isEmpty { batch(frames) }
      if self.source == .replay && index >= self.recording.count {
        timer.invalidate()
        ended("Replay complete")
      }
    }
    self.timer = timer
    RunLoop.main.add(timer, forMode: .common)
  }
  package func stop() {
    timer?.invalidate()
    timer = nil
  }
}
/// Private pipe between the bundled reader and app. Public recordings remain CSV.
struct SensorStreamDecoder {
  private var pending = Data()
  private var needsHeader = true
  /// DTS1 rows hold seven doubles. DTS2 appends the lid angle (NaN when unavailable).
  private var columns = 7

  mutating func read(_ chunk: Data) throws -> [Sample] {
    pending.append(chunk)
    if needsHeader {
      guard pending.count >= 4 else { return [] }
      if pending.starts(with: "DTS1".utf8) { columns = 7 }
      else if pending.starts(with: "DTS2".utf8) { columns = 8 }
      else { throw Failure("Unrecognized sensor stream.") }
      pending.removeFirst(4)
      needsHeader = false
    }
    let columns = columns
    let rowSize = columns * MemoryLayout<UInt64>.size
    let count = pending.count / rowSize
    guard count > 0 else { return [] }
    let samples = try pending.withUnsafeBytes { bytes -> [Sample] in
      var samples: [Sample] = []
      samples.reserveCapacity(count)
      for row in 0..<count {
        func value(_ column: Int) -> Double {
          let bits = bytes.loadUnaligned(fromByteOffset: row * rowSize + column * 8, as: UInt64.self)
          return Double(bitPattern: UInt64(littleEndian: bits))
        }
        let accel = Vector(value(1), value(2), value(3))
        let g = Vector(value(4), value(5), value(6))
        let gyro = g.x.isNaN && g.y.isNaN && g.z.isNaN ? nil : g
        let lid = columns == 8 && !value(7).isNaN ? value(7) : nil
        let sample = Sample(value(0), accel, gyro, .other, .hardware, lid: lid)
        guard sample.valid else { throw Failure("Invalid sensor measurement.") }
        samples.append(sample)
      }
      return samples
    }
    pending = Data(pending.suffix(pending.count % rowSize))
    return samples
  }

  func finish() throws {
    guard pending.isEmpty else { throw Failure("Incomplete sensor frame.") }
  }
}

package final class HardwareProvider: SensorProvider {
  package let source = Source.hardware
  private let helper: URL
  private var process: Process?
  package init(helper: URL) { self.helper = helper }
  package func start(batch: @escaping ([Sample]) -> Void, ended: @escaping (String) -> Void) {
    stop()
    let p = Process()
    let stream = Pipe()
    let errors = Pipe()
    p.executableURL = helper
    p.arguments = ["--activate", "--binary"]
    p.standardOutput = stream
    p.standardError = errors
    do { try p.run() } catch {
      ended(error.localizedDescription)
      return
    }
    process = p
    DispatchQueue.global(qos: .utility).async {
      let handle = stream.fileHandleForReading
      var decoder = SensorStreamDecoder()
      do {
        while true {
          let reachedEnd = try autoreleasepool {
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return true }
            let frames = try decoder.read(chunk)
            if !frames.isEmpty { DispatchQueue.main.async { batch(frames) } }
            return false
          }
          if reachedEnd { break }
        }
        try decoder.finish()
        p.waitUntilExit()
        let details = String(
          decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        DispatchQueue.main.async {
          ended("Sensor stream ended. " + details.trimmingCharacters(in: .whitespacesAndNewlines))
        }
      } catch {
        if p.isRunning { p.terminate() }
        DispatchQueue.main.async { ended(error.localizedDescription) }
      }
    }
  }
  package func stop() {
    if let p = process, p.isRunning { p.terminate() }
    process = nil
  }
  deinit { stop() }
}
