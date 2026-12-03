import AppKit
import DeskCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
  var item: NSStatusItem!, model: Tracker!, window: NSWindow?
  private var menuSprite: MenuSpriteView?
  private var breakPresentation: MenuBreakPresentation?
  private let quickControls = NSPopover()
  private var localDismissal: Any?, outsideDismissal: Any?
  private var statusMenu: NSMenu?
  private static let stateFont: NSFont = {
    let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
    return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 11) } ?? font
  }()
  private static let sittingPadding: CGFloat = {
    let attrs: [NSAttributedString.Key: Any] = [.font: stateFont]
    return (Position.standing.rawValue as NSString).size(withAttributes: attrs).width
      - (Position.sitting.rawValue as NSString).size(withAttributes: attrs).width
  }()
  private var titleText = ""
  private var lockFD: Int32 = -1
  private let instance = DesktopInstance()
  private var requestedWindow = false
  private let args = Array(CommandLine.arguments.dropFirst())
  private func argument(_ key: String) -> String? {
    guard let i = args.firstIndex(of: key), args.indices.contains(i + 1) else { return nil }
    return args[i + 1]
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    guard geteuid() != 0 else {
      fputs("Run the updownup app as your ordinary macOS user.\n", stderr)
      NSApp.terminate(nil)
      return
    }
    let capture = argument("--capture")
    let appDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("DeskTrace")
    let root = argument("--data-dir").map { URL(fileURLWithPath: $0) } ?? appDirectory
    do {
      guard try instance.claim(in: appDirectory, bringForward: { [weak self] in self?.reopenWindow() }) else {
        NSApp.terminate(nil)
        return
      }
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    } catch {
      fputs(error.localizedDescription + "\n", stderr)
      NSApp.terminate(nil)
      return
    }
    lockFD = Darwin.open(root.appendingPathComponent("session.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard lockFD >= 0 && flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
      fputs("updownup data directory is in use or inaccessible.\n", stderr)
      NSApp.terminate(nil)
      return
    }
    installApplicationMenu()
    model = Tracker(directory: root, testing: capture != nil || args.contains("--benchmark"))
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.target = self
    item.button?.action = #selector(statusButtonPressed)
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    item.button?.imagePosition = .imageLeading
    if let button = item.button {
      menuSprite = MenuSpriteView(button: button)
      breakPresentation = MenuBreakPresentation(button: button)
    }
    model.onTick = { [weak self] in self?.refresh() }
    model.start(demo: args.contains("--demo"))
    let checksUpdates = !args.contains("--demo") && argument("--replay") == nil
    if checksUpdates { model.startUpdateChecks() }
    refresh()
    if let path = argument("--replay") { model.replay(URL(fileURLWithPath: path)) }
    if args.contains("--diagnostics") || args.contains("--replay") || capture != nil {
      show(.diagnostics)
    } else if checksUpdates && model.finishPendingUpdate() {
      // Relaunched by an update: open Settings so its result is in front of the user.
      show(.settings)
    } else if model.needsSetup && !args.contains("--demo") && !args.contains("--benchmark") {
      show(.setup)
    }
    if requestedWindow { reopenWindow() }
    if args.contains("--benchmark") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 35) {
        print(
          "Source \(self.model.sourceTitle), online \(self.model.online), delivered \(self.model.rate) Hz"
        )
        NSApp.terminate(nil)
      }
    }
    if let capture {
      DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
        self.capture(URL(fileURLWithPath: capture))
      }
    }
  }
  func installApplicationMenu() {
    let main = NSApp.mainMenu ?? NSMenu()
    let appMenu: NSMenu
    if let existing = main.items.first?.submenu {
      appMenu = existing
    } else {
      appMenu = NSMenu(title: "updownup")
      let root = NSMenuItem()
      root.submenu = appMenu
      main.insertItem(root, at: 0)
    }
    let quit = appMenu.items.first { $0.action == #selector(NSApplication.terminate(_:)) }
      ?? appMenu.addItem(withTitle: "Quit updownup", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    quit.keyEquivalent = ""
    for key in ["q", "w"] {
      let close = NSMenuItem(title: "Close to Menu Bar", action: #selector(closeToMenuBar), keyEquivalent: key)
      close.target = self
      close.isHidden = key == "w"
      close.allowsKeyEquivalentWhenHidden = true
      appMenu.insertItem(close, at: appMenu.index(of: quit))
    }
    NSApp.mainMenu = main
  }

  @objc private func closeToMenuBar() {
    quickControls.performClose(nil)
    if let window, window.isVisible || window.isMiniaturized { window.performClose(nil) }
  }

  func refresh(at time: Double = ProcessInfo.processInfo.systemUptime) {
    let mark = model.source == .hardware ? "" : model.source == .replay ? "Replay · " : "Demo · "
    let arrow = model.upwardPreview.map { $0 ? "↑ " : "↓ " } ?? ""
    let away = model.isAway
    let state = model.trackingPaused || away ? model.menuState : mark + arrow + model.positionTitle
    let elapsed = away || model.trackingPaused ? "" : (model.displayedElapsed.map { clockText($0, padMinutes: true) } ?? "")
    let visibleBreak = model.visibleMenuBreak(at: time)
    let cue = MenuBreakCue(visibleBreak, at: time)
    let hint = visibleBreak?.title
    let title = hint ?? (elapsed.isEmpty ? state : state + "  ·  " + elapsed)
    let titleChanged = title != titleText
    if titleChanged {
      titleText = title
      let text = NSMutableAttributedString(string: " " + state, attributes: [.font: Self.stateFont])
      if !elapsed.isEmpty {
        let separatorStart = text.length
        text.append(NSAttributedString(string: "  ·  ", attributes: [.font: Self.stateFont]))
        // Keep the timer and popover anchored when the shorter posture name is displayed.
        if model.displayedPosition == .sitting {
          // Split the width difference across the two gaps around the dot.
          for offset in [0, 3] {
            text.addAttribute(.kern, value: Self.sittingPadding / 2,
                              range: NSRange(location: separatorStart + offset, length: 1))
          }
        }
        text.append(NSAttributedString(string: elapsed,
                                       attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)]))
      }
      // Inherit the system text color for light, dark and highlighted menu bars.
      if let button = item.button {
        if let hint {
          // Reserve the normal clock width so neighboring items stay in place.
          button.attributedTitle = text
          let normalWidth = button.cell?.cellSize.width ?? button.bounds.width
          var attributes: [NSAttributedString.Key: Any] = [.font: Self.stateFont]
          if cue != nil && breakPresentation != nil { attributes[.foregroundColor] = NSColor.clear }
          button.attributedTitle = NSAttributedString(string: " " + hint, attributes: attributes)
          item.length = max(normalWidth, button.cell?.cellSize.width ?? normalWidth)
        } else {
          item.length = NSStatusItem.variableLength
          button.attributedTitle = text
        }
      }
    }
    let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if let button = item.button {
      breakPresentation?.update(cue, button: button, reduced: reduced, controlsOpen: quickControls.isShown || statusMenu != nil)
    }
    let pose = FlightPose.current(standing: model.state.stable == .standing, flight: model.flight,
                                  time: time, reduced: reduced, upwardPreview: model.upwardPreview)
    let still = reduced || model.trackingPaused || model.awayFromDesk || (model.activity != .active && pose.dancingUp == nil)
    menuSprite?.update(pose: pose, still: still, time: time, sleeping: away, reducedMotion: reduced,
                       wake: model.wakeFrame.map { WakePose(index: $0, standing: model.state.stable == .standing, interruptedSettle: model.interruptedSettle) },
                       settling: model.settling, stretch: reduced || pose.preparing || pose.dancingUp != nil ? 0 : cue?.stretch ?? 0,
                       lookout: model.standingLeg?.frame(at: time) ?? .init(offset: model.standingStop))
    if let statusMenu { updateStatusMenu(statusMenu) }
    let tip = visibleBreak?.message ?? "Click for controls · Right-click for menu · Double-click to open"
    let tipChanged = item.button?.toolTip != tip
    if tipChanged { item.button?.toolTip = tip }
    if titleChanged || tipChanged {
      item.button?.setAccessibilityLabel("updownup " + (visibleBreak?.message ?? (state + " " + elapsed)))
    }
  }
  @objc private func statusButtonPressed() {
    handleStatusClick(NSApp.currentEvent)
  }

  func handleStatusClick(_ event: NSEvent?) {
    breakPresentation?.dismissBubble()
    if event?.type == .rightMouseUp || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true) {
      quickControls.performClose(nil)
      guard let button = item.button else { return }
      let menu = makeStatusMenu()
      statusMenu = menu
      menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY - 1), in: button)
      statusMenu = nil
    } else if event?.type == .leftMouseUp && event?.clickCount == 2 {
      openFromMenuBar()
    } else {
      toggleQuickControls()
    }
  }

  private func toggleQuickControls() {
    guard let button = item.button else { return }
    if quickControls.isShown { quickControls.performClose(nil); return }
    if quickControls.contentViewController == nil {
      quickControls.animates = false
      quickControls.behavior = .applicationDefined
      quickControls.delegate = self
      quickControls.contentViewController = NSHostingController(rootView: MenuQuickControls(
        m: model, openApp: { [weak self] in self?.openFromMenuBar() }, quit: { NSApp.terminate(nil) }))
    }
    quickControls.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    quickControls.contentViewController?.view.window?.makeKey()
  }

  func popoverDidShow(_ notification: Notification) {
    // Keep the anchor click in the button's toggle handler. A transient popover
    // can dismiss on mouse-down before the button receives the same mouse-up.
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    localDismissal = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { [weak self] event in
      guard let self else { return event }
      if event.type == .keyDown {
        if event.keyCode == 53 { quickControls.performClose(nil); return nil }
      } else if event.window !== quickControls.contentViewController?.view.window &&
                  event.window !== item.button?.window {
        dismissForOutsideClick(at: event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation)
      }
      return event
    }
    outsideDismissal = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
      self?.dismissForOutsideClick(at: event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation)
    }
  }

  func dismissForOutsideClick(at screenPoint: NSPoint) {
    // The menu bar may deliver the press through a different process or window.
    // Its matching release belongs to the status button's toggle handler.
    if let button = item.button, let window = button.window {
      let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
      if anchor.contains(screenPoint) { return }
    }
    quickControls.performClose(nil)
  }

  func popoverDidClose(_ notification: Notification) {
    if let localDismissal { NSEvent.removeMonitor(localDismissal) }
    if let outsideDismissal { NSEvent.removeMonitor(outsideDismissal) }
    localDismissal = nil
    outsideDismissal = nil
  }

  func applicationDidResignActive(_ notification: Notification) {
    guard quickControls.isShown else { return }
    if NSEvent.pressedMouseButtons != 0 {
      dismissForOutsideClick(at: NSEvent.mouseLocation)
    } else {
      quickControls.performClose(nil)
    }
  }

  func makeStatusMenu() -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    func add(_ title: String, _ action: Selector?) {
      menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }
    add("", nil)
    menu.addItem(.separator())
    add("Sitting", #selector(setSitting))
    add("Standing", #selector(setStanding))
    menu.addItem(.separator())
    add("", #selector(toggleTracking))
    add("Open app", #selector(openFromMenuBar))
    add("Quit updownup", #selector(quitApp))
    updateStatusMenu(menu)
    return menu
  }

  private func updateStatusMenu(_ menu: NSMenu) {
    if let title = menu.items.first {
      let text = model.menuState + (model.displayedElapsed.map { "  ·  " + clockText($0, padMinutes: true) } ?? "")
      if title.title != text { title.title = text }
      if title.isEnabled { title.isEnabled = false }
    }
    for position in [Position.sitting, .standing] {
      let item = menu.item(withTitle: position.rawValue)
      if item?.isEnabled != model.canSetPosition { item?.isEnabled = model.canSetPosition }
      let check: NSControl.StateValue = model.state.stable == position ? .on : .off
      if item?.state != check { item?.state = check }
    }
    let pause = menu.items.first { $0.action == #selector(toggleTracking) }
    let label = model.trackingPaused ? "Resume tracking" : "Pause tracking"
    if pause?.title != label { pause?.title = label }
  }
  @objc private func setSitting() { setMenuPosition(.sitting) }
  @objc private func setStanding() { setMenuPosition(.standing) }
  private func setMenuPosition(_ position: Position) {
    if model.canSetPosition && model.state.stable != position { model.correct(position) }
  }
  @objc private func toggleTracking() { model.toggleTracking() }
  @objc private func quitApp() { NSApp.terminate(nil) }
  @objc private func openFromMenuBar() {
    show(model.panel == .setup ? .setup : .today)
  }
  func show(_ panel: Panel) {
    quickControls.performClose(nil)
    model.panel = panel
    if window == nil {
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 700, height: 635),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
        defer: false)
      w.title = "updownup"
      w.titleVisibility = .hidden
      w.titlebarAppearsTransparent = true
      w.titlebarSeparatorStyle = .none
      w.toolbarStyle = .unifiedCompact
      w.toolbar = NSToolbar(identifier: "DeskTrace.windowHeader")
      w.collectionBehavior.insert(.fullScreenPrimary)
      w.appearance = NSAppearance(named: .aqua)
      w.backgroundColor = NSColor(Studio.lilac)
      w.minSize = NSSize(width: 560, height: 530)
      w.center()
      w.isReleasedWhenClosed = false
      w.delegate = self
      window = w
    }
    if let window, !(window.contentView is NSHostingView<Console>) {
      window.contentView = NSHostingView(rootView: Console(m: model))
    }
    model.displaySignals = true
    // A visible console is a normal macOS app window, including when minimized.
    if NSApp.activationPolicy() != .regular {
      NSApp.setActivationPolicy(.regular)
    }
    if window?.isMiniaturized == true { window?.deminiaturize(nil) }
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func windowWillClose(_ notification: Notification) {
    model.displaySignals = false
    window?.contentView = nil
    NSApp.setActivationPolicy(.accessory)
  }
  private func reopenWindow() {
    guard let model else { requestedWindow = true; return }
    requestedWindow = false
    show(window == nil && model.needsSetup ? .setup : model.panel)
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    reopenWindow()
    return false
  }
  private func snapshot(_ view: NSView, to file: URL) throws {
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
      throw Failure("Window has no backing bitmap")
    }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
      throw Failure("PNG encoding failed")
    }
    try png.write(to: file)
  }
  private func capture(_ directory: URL) {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try snapshot(window!.contentView!, to: directory.appendingPathComponent("diagnostics.png"))
      guard let button = item.button else { throw Failure("Menu bar unavailable") }
      try snapshot(button, to: directory.appendingPathComponent("status-item.png"))
      button.performClick(nil)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
        do {
          guard self.quickControls.isShown, let panel = self.quickControls.contentViewController?.view else {
            throw Failure("Quick controls did not open")
          }
          try self.snapshot(
            panel,
            to: directory.appendingPathComponent("menu.png"))
          print(
            "Captured \(self.model.sourceTitle) · \(self.model.status) · \(self.model.rate) Hz · \(self.model.events.count) events"
          )
        } catch { fputs(error.localizedDescription + "\n", stderr) }
        NSApp.terminate(nil)
      }
    } catch {
      fputs(error.localizedDescription + "\n", stderr)
      NSApp.terminate(nil)
    }
  }
  func applicationWillTerminate(_ notification: Notification) {
    model?.stop()
    if lockFD >= 0 { Darwin.close(lockFD) }
  }
}
