import AppKit
import DeskCore
import IOKit

/// Monitor connection metadata only. Device enumeration never opens an input or camera stream.
final class DeskAccessories {
  private let port = IONotificationPortCreate(kIOMainPortDefault)
  private var iterators: [io_iterator_t] = []
  private var screenObserver: NSObjectProtocol?
  private let changed: ([DeskAccessory]) -> Void

  init(changed: @escaping ([DeskAccessory]) -> Void) { self.changed = changed }

  func start() {
    screenObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.refresh() }
    if let port {
      IONotificationPortSetDispatchQueue(port, .main)
      for kind in ["IOUSBHostDevice", "IOHIDDevice"] {
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
          var iterator: io_iterator_t = 0
          let result = IOServiceAddMatchingNotification(port, event, IOServiceMatching(kind), { info, iter in
            guard let info else { return }
            DeskAccessories.drain(iter)
            Unmanaged<DeskAccessories>.fromOpaque(info).takeUnretainedValue().refresh()
          }, Unmanaged.passUnretained(self).toOpaque(), &iterator)
          if result == KERN_SUCCESS {
            iterators.append(iterator)
            Self.drain(iterator)
          }
        }
      }
    }
    refresh()
  }

  private static func drain(_ iterator: io_iterator_t) {
    while case let entry = IOIteratorNext(iterator), entry != 0 { IOObjectRelease(entry) }
  }

  private func refresh() {
    var devices: [String: DeskAccessory] = [:]
    for kind in ["IOUSBHostDevice", "IOHIDDevice"] {
      var iter: io_iterator_t = 0
      guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kind), &iter) == KERN_SUCCESS
      else { continue }
      defer { IOObjectRelease(iter) }
      while case let entry = IOIteratorNext(iter), entry != 0 {
        defer { IOObjectRelease(entry) }
        func property(_ key: String) -> AnyObject? {
          IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        let usb = kind == "IOUSBHostDevice"
        if !usb {
          guard let transport = property("Transport") as? String, transport.hasPrefix("Bluetooth"),
                (property("PrimaryUsagePage") as? NSNumber)?.intValue == 1,
                (property("PrimaryUsage") as? NSNumber)?.intValue == 6 else { continue }
        }
        guard let vendor = property(usb ? "idVendor" : "VendorID") as? NSNumber,
              let product = property(usb ? "idProduct" : "ProductID") as? NSNumber,
              let name = property(usb ? "USB Product Name" : "Product") as? String, !name.isEmpty,
              (property("Built-In") as? NSNumber)?.boolValue != true else { continue }
        let model = String(format: "%04x:%04x", vendor.uint16Value, product.uint16Value)
        let id = usb ? model : "bluetooth:" + model
        devices[id] = DeskAccessory(id: id, name: name)
      }
    }

    var count: UInt32 = 0
    if CGGetOnlineDisplayList(0, nil, &count) == .success && count > 0 {
      var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
      let capacity = count
      if CGGetOnlineDisplayList(capacity, &displays, &count) == .success {
        for id in displays.prefix(Int(count)) where CGDisplayIsBuiltin(id) == 0 {
          guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { continue }
          let key = "display:" + (CFUUIDCreateString(nil, uuid) as String)
          let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
          }
          devices[key] = DeskAccessory(id: key, name: screen?.localizedName ?? "External display")
        }
      }
    }
    changed(devices.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) })
  }

  func stop() {
    if let token = screenObserver { NotificationCenter.default.removeObserver(token); screenObserver = nil }
    if let port { IONotificationPortSetDispatchQueue(port, nil) }
    for iter in iterators { IOObjectRelease(iter) }
    iterators = []
  }
  deinit { stop(); if let port { IONotificationPortDestroy(port) } }
}
