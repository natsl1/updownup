import AppKit

/// Every app copy in this user's session competes for the same lock, before starting a sensor.
final class DesktopInstance {
  private let center = DistributedNotificationCenter.default()
  private let reopen = Notification.Name("local.desktrace.app.bringWindowForward")
  private var lockFD: Int32 = -1
  private var observer: NSObjectProtocol?

  func claim(in directory: URL, bringForward: @escaping () -> Void) throws -> Bool {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    // Older releases created this app-owned folder using the login umask.
    let dirFD = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
    guard dirFD >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { Darwin.close(dirFD) }
    var info = stat()
    guard fstat(dirFD, &info) == 0, info.st_uid == geteuid() else { throw POSIXError(.EACCES) }
    if info.st_mode & 0o077 != 0, fchmod(dirFD, info.st_mode & 0o700) != 0 {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EACCES)
    }
    let path = directory.appendingPathComponent("desktop-instance.lock").path
    let fd = Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    // Subscribe before claiming so a concurrent launch can already request our window.
    observer = center.addObserver(forName: reopen, object: nil, queue: .main) { [weak self] _ in
      guard let self, self.lockFD >= 0 else { return }
      bringForward()
    }
    if flock(fd, LOCK_EX | LOCK_NB) == 0 {
      lockFD = fd
      return true
    }
    let error = errno
    Darwin.close(fd)
    if error == EWOULDBLOCK {
      center.postNotificationName(reopen, object: nil, userInfo: nil, deliverImmediately: true)
      return false
    }
    throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
  }

  deinit {
    if let observer { center.removeObserver(observer) }
    if lockFD >= 0 { Darwin.close(lockFD) }
  }
}
