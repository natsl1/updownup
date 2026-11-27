import AppKit
import QuartzCore

/// Keep the button's native title, click target and accessibility behavior.
/// Repeating pixel art plays on its own layer at the original five beats per second.
final class MenuSpriteView: NSView {
  private enum Display: Equatable {
    case walk, lookout(Meerkat.MenuFrame), sleep(animated: Bool), frame(Meerkat.MenuFrame)
  }
  private let sprite = CALayer()
  private var display: Display?
  private var lookoutImages: [Meerkat.MenuFrame: Any] = [:]
  private var offset = 0.0

  init(button: NSStatusBarButton) {
    super.init(frame: button.bounds)
    autoresizingMask = [.width, .height]
    setAccessibilityElement(false)
    layer = CALayer()
    wantsLayer = true
    sprite.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "transform": NSNull()]
    sprite.contentsGravity = .resizeAspect
    layer?.addSublayer(sprite)
    button.image = NSImage(size: Meerkat.MenuFrame.size)
    button.addSubview(self)
  }

  required init?(coder: NSCoder) { nil }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    guard let button = superview as? NSStatusBarButton, let cell = button.cell else { return }
    let slot = convert(cell.imageRect(forBounds: button.bounds), from: button)
    sprite.bounds = CGRect(origin: .zero, size: slot.size)
    sprite.position = CGPoint(x: slot.midX, y: slot.midY)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    display = nil
    lookoutImages.removeAll()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    display = nil
    lookoutImages.removeAll()
  }

  func update(pose: FlightPose, still: Bool, time: Double, sleeping: Bool = false, reducedMotion: Bool = false, wake: WakePose? = nil, settling: SettlingPose? = nil, lookout: StandingLeg.Frame = .init()) {
    let next: Display
    if let settling, !reducedMotion {
      next = .frame(Meerkat.MenuFrame(pose: FlightPose(height: settling.height), tick: 0, settling: settling))
    } else if sleeping {
      next = .sleep(animated: !reducedMotion)
    } else if let wake, !reducedMotion {
      next = .frame(Meerkat.MenuFrame(pose: FlightPose(height: wake.height), tick: 0, wake: wake))
    } else if !still && !pose.preparing && pose.dancingUp == nil && pose.height == 0 {
      next = .walk
    } else if !still && !pose.preparing && pose.dancingUp == nil && pose.height == 1 {
      next = .lookout(Meerkat.MenuFrame(pose: pose, tick: 0, lookout: lookout))
    } else {
      next = .frame(Meerkat.MenuFrame(pose: pose, tick: still ? 0 : Int(time * 5)))
    }
    let upright = settling?.height ?? wake?.height ?? (sleeping ? 0 : pose.height)
    let x = reducedMotion ? 0 : (9 * lookout.offset * upright).rounded()
    if x != offset {
      offset = x
      sprite.setAffineTransform(CGAffineTransform(translationX: x, y: 0))
    }
    guard display != next else { return }
    display = next
    sprite.contentsScale = window?.backingScaleFactor ?? 2
    effectiveAppearance.performAsCurrentDrawingAppearance {
      sprite.removeAnimation(forKey: "gait")
      sprite.removeAnimation(forKey: SleepSprite.key)
      switch next {
      case .sleep(let animated):
        SleepSprite.install(on: sprite, animated: animated)
      case .frame(let frame):
        sprite.contents = frame.image().layerContents(forContentsScale: sprite.contentsScale)
      case .lookout(let frame):
        if lookoutImages[frame] == nil {
          lookoutImages[frame] = frame.image().layerContents(forContentsScale: sprite.contentsScale)
        }
        sprite.contents = lookoutImages[frame]
      case .walk:
        let period = 6
        var images: [Any] = [], times: [NSNumber] = []
        var previous: Meerkat.MenuFrame?
        for tick in 0..<period {
          let frame = Meerkat.MenuFrame(pose: pose, tick: tick)
          guard frame != previous else { continue }
          images.append(frame.image().layerContents(forContentsScale: sprite.contentsScale))
          times.append(NSNumber(value: Double(tick) / Double(period)))
          previous = frame
        }
        let loop = CAKeyframeAnimation(keyPath: "contents")
        loop.calculationMode = .discrete
        loop.values = images
        loop.keyTimes = times
        loop.duration = Double(period) / 5
        loop.repeatCount = .infinity
        sprite.contents = images.first
        sprite.add(loop, forKey: "gait")
      }
    }
  }
}
