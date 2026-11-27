import Darwin
import Foundation

/// Bound reads on the opened descriptor, including files that grow during import.
package enum RecordingInput {
  static func chunks(at url: URL, limit: Int, consume: (Data, Int) throws -> Void) throws {
    guard url.isFileURL else { throw Failure("Choose a local recording file.") }
    let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
      throw Failure("Choose a regular file.")
    }
    let tooLarge = Failure("File exceeds the import limit of \(limit / 1_000_000) MB.")
    guard info.st_size <= limit else { throw tooLarge }
    var count = 0
    while let data = try file.read(upToCount: 65_536), !data.isEmpty {
      try Task.checkCancellation()
      count += data.count
      guard count <= limit else { throw tooLarge }
      try consume(data, Int(info.st_size))
    }
  }

  package static func json<T: Decodable>(_ type: T.Type, at url: URL) throws -> T {
    var data = Data()
    try chunks(at: url, limit: 4_000_000) { chunk, _ in data.append(chunk) }
    return try JSONDecoder().decode(type, from: data)
  }
}
