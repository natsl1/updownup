import AppKit

// Settings, session history and motion recordings are private to this account.
umask(0o077)
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
