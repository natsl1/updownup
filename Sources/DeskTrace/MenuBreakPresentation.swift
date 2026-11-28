import AppKit
import QuartzCore

/// Both the scheduled reminder and Settings preview use the reminder's monotonic start time.
struct MenuBreakCue {
  static let bubbleDuration = 5.0
  let invitesSitting: Bool
  let start: Double
  let age: Double

  init?(_ reminder: Tracker.MenuBreak?, at time: Double) {
    guard let reminder, reminder.position.confirmed, time >= reminder.started, time < reminder.expires else { return nil }
    invitesSitting = reminder.position == .standing
    start = reminder.started
    age = time - start
  }

  var showsBubble: Bool { age < Self.bubbleDuration }

  var stretch: Int {
    guard !invitesSitting else { return 0 }
    let frames = [0, 1, 3, 5, 6, 6, 5, 3, 1]
    let index = Int(age / 0.2)
    return frames.indices.contains(index) ? frames[index] : 0
  }

  func fade(_ layer: CALayer, duration: Double) {
    let fade = CAKeyframeAnimation(keyPath: "opacity")
    fade.values = [0, 1, 1, 0]
    fade.keyTimes = [0, NSNumber(value: 0.45 / duration), NSNumber(value: 1 - 0.65 / duration), 1]
    fade.duration = duration
    fade.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - age
    fade.fillMode = .forwards
    fade.isRemovedOnCompletion = false
    layer.add(fade, forKey: "breakFade")
  }
}

enum MenuBreakColors {
  private static func adaptive(light: UInt32, dark: UInt32) -> NSColor {
    NSColor(name: nil) { appearance in
      let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
      return NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                     blue: CGFloat(value & 255) / 255, alpha: 1)
    }
  }

  static let badge = adaptive(light: 0x214c40, dark: 0xbfe7d3)
  static let badgeText = adaptive(light: 0xf5fff8, dark: 0x18392f)
  static let surface = adaptive(light: 0xfffcf5, dark: 0x263331)
  static let text = adaptive(light: 0x223831, dark: 0xfff7e8)
  static let accent = adaptive(light: 0x306655, dark: 0xa3ddc0)
  static let edge = adaptive(light: 0x798f82, dark: 0x839e93)
}

private final class CueLabel: NSTextField {
  override var allowsVibrancy: Bool { false }

  override func draw(_ dirtyRect: NSRect) {
    MenuBreakColors.badge.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    super.draw(dirtyRect)
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class CuePanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

private final class CueBubble: NSView {
  var tip: CGFloat = 0
  override func draw(_ dirtyRect: NSRect) {
    let body = bounds.insetBy(dx: 1, dy: 1).divided(atDistance: 6, from: .maxYEdge).remainder
    let path = NSBezierPath()
    let radius: CGFloat = 14
    path.move(to: .init(x: tip - 6, y: body.maxY))
    path.line(to: .init(x: tip, y: bounds.maxY - 1))
    path.line(to: .init(x: tip + 6, y: body.maxY))
    for (corner, next) in [
      (NSPoint(x: body.maxX, y: body.maxY), NSPoint(x: body.maxX, y: body.minY)),
      (NSPoint(x: body.maxX, y: body.minY), NSPoint(x: body.minX, y: body.minY)),
      (NSPoint(x: body.minX, y: body.minY), NSPoint(x: body.minX, y: body.maxY)),
      (NSPoint(x: body.minX, y: body.maxY), NSPoint(x: tip - 6, y: body.maxY))
    ] {
      path.appendArc(from: corner, to: next, radius: radius)
    }
    path.close()
    MenuBreakColors.surface.setFill()
    path.fill()
    MenuBreakColors.edge.setStroke()
    path.lineWidth = 1
    path.stroke()
  }
}

final class MenuBreakPresentation {
  private let label = CueLabel(labelWithString: "")
  private var panel: NSPanel?
  private var start: Double?
  private var reducedMotion = false

  init(button: NSStatusBarButton) {
    label.setAccessibilityElement(false)
    label.wantsLayer = true
    label.isHidden = true
    button.addSubview(label)
  }

  func update(_ cue: MenuBreakCue?, button: NSStatusBarButton, reduced: Bool, controlsOpen: Bool) {
    guard let cue else {
      if start != nil {
        label.isHidden = true
        label.layer?.removeAnimation(forKey: "breakFade")
        dismissBubble()
        start = nil
      }
      return
    }
    if start != cue.start || reducedMotion != reduced || label.stringValue != button.title.trimmingCharacters(in: .whitespaces) {
      start = cue.start
      reducedMotion = reduced
      label.font = button.attributedTitle.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
      label.stringValue = button.title.trimmingCharacters(in: .whitespaces)
      label.textColor = MenuBreakColors.badgeText
      label.alignment = .center
      label.isHidden = false
      label.layer?.removeAnimation(forKey: "breakFade")
      if !reduced, let layer = label.layer { cue.fade(layer, duration: Tracker.MenuBreak.duration) }
      dismissBubble()
      if cue.showsBubble && !controlsOpen { showBubble(cue, button: button, reduced: reduced) }
    }
    if let rect = button.cell?.titleRect(forBounds: button.bounds) {
      let size = label.intrinsicContentSize
      let height = size.height + 2
      let width = min(size.width + 10, button.bounds.width - rect.minX)
      label.frame = NSRect(x: rect.minX, y: (button.bounds.midY - height / 2).rounded(), width: width, height: height)
    }
    if !cue.showsBubble { dismissBubble() }
  }

  func dismissBubble() {
    panel?.orderOut(nil)
    panel = nil
  }

  private func showBubble(_ cue: MenuBreakCue, button: NSStatusBarButton, reduced: Bool) {
    guard let window = button.window, let screen = window.screen else { return }
    let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
    guard anchor.intersects(screen.frame) else { return }
    let text = NSTextField(labelWithString: cue.invitesSitting ? "Take a seat when you’re ready" : "Time to stand and stretch")
    text.font = .systemFont(ofSize: 13, weight: .medium)
    text.textColor = MenuBreakColors.text
    text.sizeToFit()
    let width = text.frame.width + 52, height: CGFloat = 44
    let x = min(max(anchor.midX - width / 2, screen.frame.minX + 6), screen.frame.maxX - width - 6).rounded()
    let frame = NSRect(x: x, y: anchor.minY - height - 2, width: width, height: height)
    let panel = CuePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.level = .statusBar
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
    let bubble = CueBubble(frame: NSRect(origin: .zero, size: frame.size))
    bubble.tip = min(max(anchor.midX - x, 22), width - 22)
    bubble.wantsLayer = true
    let symbol = NSImageView(frame: NSRect(x: 13, y: (height - 6 - 16) / 2, width: 16, height: 16))
    symbol.image = NSImage(systemSymbolName: cue.invitesSitting ? "arrow.down.circle.fill" : "arrow.up.circle.fill", accessibilityDescription: nil)
    symbol.contentTintColor = MenuBreakColors.accent
    symbol.setAccessibilityElement(false)
    bubble.addSubview(symbol)
    text.setFrameOrigin(NSPoint(x: 35, y: ((height - 6 - text.frame.height) / 2).rounded()))
    bubble.addSubview(text)
    panel.contentView = bubble
    panel.setFrame(frame, display: true)
    self.panel = panel
    if !reduced, let layer = bubble.layer {
      cue.fade(layer, duration: MenuBreakCue.bubbleDuration)
      let drop = CABasicAnimation(keyPath: "transform.translation.y")
      drop.fromValue = 3
      drop.toValue = 0
      drop.duration = 0.45
      drop.timingFunction = CAMediaTimingFunction(name: .easeOut)
      drop.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - cue.age
      layer.add(drop, forKey: "descend")
    }
    panel.orderFrontRegardless()
  }
}
