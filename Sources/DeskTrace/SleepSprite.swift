import AppKit
import QuartzCore
import SwiftUI

enum SleepSprite {
  static let key = "sleepBreathing"
  // The palette is fixed. Render each pixel frame once for both surfaces.
  private static let frames = (0..<8).map { Meerkat.sleepImage(frame: $0).layerContents(forContentsScale: 1) }

  static func install(on layer: CALayer, animated: Bool) {
    layer.magnificationFilter = .nearest
    layer.contentsGravity = .resizeAspect
    layer.contents = frames[0]
    guard animated else {
      layer.removeAnimation(forKey: key)
      return
    }
    let cycle = CAKeyframeAnimation(keyPath: "contents")
    cycle.values = frames
    cycle.calculationMode = .discrete
    cycle.keyTimes = frames.indices.map { NSNumber(value: Double($0) / Double(frames.count)) }
    cycle.duration = 6.4
    cycle.repeatCount = .infinity
    cycle.preferredFrameRateRange = CAFrameRateRange(minimum: 1, maximum: 5, preferred: 2)
    layer.add(cycle, forKey: key)
  }
}

struct SleepingMeerkatView: NSViewRepresentable {
  let animated: Bool
  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    view.layer = CALayer()
    view.wantsLayer = true
    return view
  }
  func updateNSView(_ view: NSView, context: Context) {
    guard let layer = view.layer else { return }
    if layer.contents == nil || (layer.animation(forKey: SleepSprite.key) != nil) != animated {
      SleepSprite.install(on: layer, animated: animated)
    }
  }
}
