import AppKit
import SwiftUI

// Provisional travel uses sensor onset mapped onto system uptime. Confirmation settles the remaining distance.
struct DeskFlight {
  let rising: Bool
  let began: TimeInterval
  var expected: Double?
  var startHeight: Double?
  static let duration = 1.6
  var span: Double { expected ?? (startHeight == nil ? Self.duration : 0.42) }

  func pose(at time: TimeInterval) -> FlightPose {
    let t = max(0, (time - began) / span)
    let from = startHeight ?? (rising ? 0.0 : 1.0)
    let to = rising ? 1.0 : 0.0
    // A duration estimate never claims arrival before the stopping pulse.
    let fraction = expected == nil ? min(1, t) : min(0.94, t)
    return FlightPose(height: from + (to - from) * fraction, preparing: true,
                      tilt: (rising ? -3 : 3) * sin(.pi * fraction), dancingUp: rising)
  }
}

struct WakePose: Hashable {
  let index: Int
  let standing: Bool
  var interruptedSettle: SettlingPose? = nil
  // Eyes open, forepaws reach, hips lift, then weight settles back onto the paws.
  private static let reaches = [0.0, 0, 0.12, 0.48, 0.85, 1, 1, 0.82, 0.5, 0.2, 0, 0]
  private static let heights = [0.0, 0, 0, 0, 0, 0, 0, 0.08, 0.28, 0.57, 0.85, 1]
  static let step = 0.20
  static let duration = Double(reaches.count) * step
  static func frame(elapsed: Double) -> Int? {
    guard elapsed >= 0, elapsed < duration else { return nil }
    return min(reaches.count - 1, Int(elapsed / step))
  }
  var reach: Double { Self.reaches[index] }
  var height: Double {
    let initial = (interruptedSettle?.height ?? 0) * max(0, 1 - Double(index) / 4)
    return initial + (standing ? Self.heights[index] : 0)
  }
}

struct SettlingPose: Hashable {
  let index: Int
  let standing: Bool
  static let frames = 12
  static func frame(elapsed: Double) -> Int? {
    guard elapsed >= 0, elapsed < Double(frames) * WakePose.step else { return nil }
    return Int(elapsed / WakePose.step)
  }
  var height: Double {
    guard standing else { return 0 }
    return [1, 0.94, 0.78, 0.56, 0.32, 0.13, 0.03, 0, 0, 0, 0, 0][index]
  }
  var crouch: Double {
    [0, 0.04, 0.10, 0.18, 0.30, 0.45, 0.62, 0.78, 0.92, 1, 1, 1][index]
  }
}

struct FlightPose {
  let height: Double
  var preparing = false
  var posture: Meerkat.Posture {
    if preparing || (0.22...0.76).contains(height) { return .braced }
    return height < 0.5 ? .walking : .scanning
  }
  var tilt = 0.0
  var dancingUp: Bool?

  static func current(standing: Bool, flight: DeskFlight?, time: Double, reduced: Bool,
                      upwardPreview: Bool? = nil) -> Self {
    if let up = upwardPreview {
      if !reduced, let flight, flight.expected != nil, flight.rising == up { return flight.pose(at: time) }
      return Self(height: 0.5, preparing: true, dancingUp: reduced ? nil : up)
    }
    guard !reduced, let flight, flight.expected == nil, flight.rising == standing,
          time >= flight.began, time < flight.began + flight.span else {
      return Self(height: standing ? 1 : 0)
    }
    return flight.pose(at: time)
  }
}

func rgb(_ hex: Int) -> CGColor {
  CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
          blue: CGFloat(hex & 255) / 255, alpha: 1)
}

struct DeskSky: Equatable {
  let isNight: Bool
  let daylight: Double
  let center: CGPoint

  init(at date: Date, calendar: Calendar = .autoupdatingCurrent) {
    let clock = calendar.dateComponents([.hour, .minute], from: date)
    let hour = Double(clock.hour ?? 0) + Double(clock.minute ?? 0) / 60
    let sinceDawn = (hour + 18).truncatingRemainder(dividingBy: 24)
    isNight = sinceDawn >= 12
    let progress = sinceDawn.truncatingRemainder(dividingBy: 12) / 12
    let altitude = sin(Double.pi * progress)
    daylight = min(1, max(0, 0.5 + (isNight ? -1 : 1) * altitude * 2))
    center = CGPoint(x: -17 + 290 * progress, y: 89 - 72 * altitude)
  }
}

/// The ground stays under the paws while the meerkat changes posture.
enum DeskLandscape {
  private static func mix(_ a: Int, _ b: Int, _ t: Double) -> CGColor {
    func part(_ shift: Int) -> CGFloat {
      let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
      return (x + (y - x) * t) / 255
    }
    return CGColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
  }

  static func placement(at tick: Int) -> (center: Double, left: Bool) {
    let pace = (tick + 12) % 48
    let travel = Double((pace < 24 ? pace : 48 - pace) - 12)
    return ((128 + travel * 1.5).rounded(), pace >= 24)
  }

  static let canvasSize = CGSize(width: 256, height: 156)

  static func drawBackground(in c: CGContext, height h: Double, sky: DeskSky) {
    func rect(_ x: Double, _ y: Double, _ w: Double, _ height: Double, _ color: CGColor) {
      c.setFillColor(color); c.fill(CGRect(x: x, y: y, width: w, height: height))
    }
    func cloud(_ x: Double, _ y: Double, _ scale: Double) {
      c.saveGState(); c.translateBy(x: x, y: y); c.scaleBy(x: scale, y: scale)
      let white = rgb(0xfff6df)
      rect(0, 7, 34, 4, white); rect(4, 4, 25, 4, white); rect(10, 1, 11, 5, white)
      c.restoreGState()
    }
    func gradient(_ top: CGColor, _ bottom: CGColor) {
      let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                colors: [top, bottom] as CFArray, locations: [0, 1])!
      c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 145), options: [])
    }
    gradient(mix(0xb9b4f4, 0x85d6e7, h), mix(0xffd3c2, 0xffdf96, h))
    c.saveGState()
    c.setAlpha(1 - sky.daylight)
    gradient(rgb(0x252a54), rgb(0xa985aa))
    for (x, y) in [(20, 26), (48, 9), (82, 31), (106, 15), (151, 22), (177, 10), (213, 33), (237, 17)] {
      rect(Double(x), Double(y), 2, 2, rgb(0xffecd5))
    }
    c.restoreGState()
    c.setShouldAntialias(false)
    // Two-pixel rows give the sun and crescent the same edges as the sprite.
    let widths = [5, 9, 11, 13, 14, 15, 15, 15, 15, 14, 13, 11, 9, 5]
    let disc = sky.isNight ? rgb(0xffedc9) : rgb(0xffefae)
    for (i, width) in widths.enumerated() {
      let x = sky.center.x.rounded() - Double(width)
      let y = sky.center.y.rounded() + Double(2*i - 14)
      let lit = sky.isNight && i < 11 ? max(2, width - widths[min(13, i+2)] + 9) : width*2
      rect(x, y, Double(lit), 2, disc)
    }
    c.saveGState()
    c.setAlpha(0.17 + 0.70 * sky.daylight)
    cloud(22, 31, 0.8); cloud(182, 24, 1); cloud(219, 55, 0.55)
    c.restoreGState()

    // Build the dunes on a coarse pixel grid. The horizon stays low behind the face.
    func dune(_ heights: [Int], _ color: CGColor) {
      let width = 256 / (heights.count - 1)
      for x in stride(from: 0, to: 256, by: 4) {
        let i = x / width
        let t = Double(x % width) / Double(width)
        let y = (Double(heights[i]) + Double(heights[i+1]-heights[i])*t).rounded()
        rect(Double(x), y, 4, 156-y, color)
      }
    }
    let far = mix(0x746189, 0xe8b395, sky.daylight)
    let mesaShade = mix(0x685877, 0xd39b86, sky.daylight)
    rect(12, 76, 42, 27, far); rect(18, 72, 30, 6, far)
    rect(41, 77, 8, 22, mesaShade); rect(48, 84, 11, 15, mesaShade)
    rect(64, 83, 12, 16, far); rect(68, 79, 6, 6, far)
    let ledge = mix(0x897599, 0xefc3a1, sky.daylight)
    rect(18, 73, 24, 2, ledge); rect(13, 81, 15, 2, ledge)
    rect(30, 87, 13, 2, mesaShade); rect(69, 80, 4, 1, ledge)
    dune([99, 95, 96, 102, 108, 101, 92, 87, 92], far)
    dune([102, 96, 99, 109, 113, 109, 100, 96, 98], mix(0x635578, 0xd99b82, sky.daylight))
    dune([121, 116, 110, 107, 106, 109, 116, 120, 119], mix(0x99859c, 0xffdaaa, sky.daylight))
    dune([135, 131, 125, 120, 119, 121, 128, 136, 137], mix(0x90798d, 0xf4c48f, sky.daylight))
    let grain = mix(0x77687d, 0xd9a478, sky.daylight)
    let light = mix(0xb69ca9, 0xffe5b7, sky.daylight)
    for (x, y) in [(11,127),(26,140),(52,121),(69,134),(89,144),(156,139),(187,128),(232,136)] {
      rect(Double(x), Double(y), 4, 1, grain)
      rect(Double(x+4), Double(y-1), 3, 1, light)
    }
    func flower(_ x: Double, _ y: Double) {
      let leaf = mix(0x68647d, 0x688977, sky.daylight)
      rect(x, y-7, 2, 7, leaf); rect(x-3, y-4, 3, 2, leaf); rect(x+2, y-5, 3, 2, leaf)
      rect(x-2, y-9, 6, 2, rgb(0xf89183)); rect(x, y-11, 2, 5, rgb(0xffcc76))
    }
    flower(30, 129); flower(217, 121)
  }

  static func draw(in c: CGContext, size: CGSize, pose: FlightPose, tick: Int, sky: DeskSky, sleeping: Bool = false, wake: WakePose? = nil, settling: SettlingPose? = nil, restTick: Int? = nil, lookout: StandingLeg.Frame = .init(), background: CGImage? = nil) {
    let h = pose.height
    c.saveGState()
    defer { c.restoreGState() }
    c.clip(to: CGRect(origin: .zero, size: size))
    c.scaleBy(x: size.width / canvasSize.width, y: size.height / canvasSize.height)
    if let background {
      c.draw(background, in: CGRect(origin: .zero, size: canvasSize))
    } else {
      drawBackground(in: c, height: h, sky: sky)
    }
    c.setShouldAntialias(false)
    let ground = 117.0
    let placement = placement(at: restTick ?? tick)
    let walking = restTick != nil || (!sleeping && wake == nil && settling == nil && pose.posture == .walking)
    let upright = settling?.height ?? wake?.height ?? (sleeping ? 0 : h)
    let center = (walking ? placement.center : 128) + (44 * lookout.offset * upright).rounded()
    let facingLeft = walking && placement.left
    let shadow = mix(0x735e76, 0xd8a279, sky.daylight)
    let halfShadow = settling.map { (42 - 23 * $0.height - 8 * $0.crouch).rounded() } ?? (sleeping ? 34 : (42 - 23*h).rounded())
    c.setFillColor(shadow)
    c.fill(CGRect(x: center-halfShadow, y: ground, width: halfShadow*2, height: 2))
    c.fill(CGRect(x: center-halfShadow+6, y: ground+2, width: halfShadow*2-12, height: 1))
    c.translateBy(x: center, y: ground)
    let scale = 2.4
    c.scaleBy(x: facingLeft ? -scale : scale, y: scale)
    if let settling { Meerkat.drawSettling(in: c, pose: settling); return }
    if sleeping { return }
    if let wake { Meerkat.drawWaking(in: c, pose: wake); return }
    let scanning = pose.posture == .scanning
    Meerkat.draw(in: c, height: h, movement: scanning ? lookout.movement : Meerkat.Movement(pose: pose, tick: tick),
                 facing: scanning ? lookout.look : .right, tilt: pose.tilt)
  }
}

/// One raster per visible scene. Flights draw directly while the sky color is changing.
final class LandscapeBackground {
  private var entry: (sky: DeskSky, height: Double, pixels: CGSize, image: CGImage)?

  func image(sky: DeskSky, height: Double, size: CGSize, scale: CGFloat) -> CGImage? {
    guard size.width > 0, size.height > 0, scale > 0 else { return nil }
    let factor = min(scale, 768 / size.width, 468 / size.height)
    let pixels = CGSize(width: ceil(size.width * factor), height: ceil(size.height * factor))
    if let entry, entry.sky == sky, entry.height == height, entry.pixels == pixels { return entry.image }
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let bitmap = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height),
                                 bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    bitmap.scaleBy(x: pixels.width / DeskLandscape.canvasSize.width, y: pixels.height / DeskLandscape.canvasSize.height)
    DeskLandscape.drawBackground(in: bitmap, height: height, sky: sky)
    guard let image = bitmap.makeImage() else { return nil }
    entry = (sky, height, pixels, image)
    return image
  }
}

struct MeerkatScene: View {
  @State private var background = LandscapeBackground()
  @Environment(\.displayScale) private var displayScale
  let standing: Bool
  var flight: DeskFlight?
  var standingLeg: StandingLeg?
  var standingStop = 0.0
  var active = true
  var sleeping = false
  var settling: SettlingPose?
  var restTick: Int?
  var wakeFrame: Int?
  var interruptedSettle: SettlingPose?
  var wakeBegan: Double?
  var upwardPreview: Bool?
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    let inFlight = flight.map { $0.expected != nil || ProcessInfo.processInfo.systemUptime - $0.began < $0.span } ?? false
    TimelineView(.everyMinute) { clock in
      let sky = DeskSky(at: clock.date)
      TimelineView(.animation(minimumInterval: inFlight ? 1/24 : 1/5, paused: sleeping || reduced || (!active && !inFlight))) { _ in
        let time = ProcessInfo.processInfo.systemUptime
        let pose = FlightPose.current(standing: standing, flight: flight, time: time, reduced: reduced, upwardPreview: upwardPreview)
        let still = reduced || (!active && pose.dancingUp == nil)
        Canvas { context, size in
          context.withCGContext { c in
            let wake = reduced ? nil : wakeFrame.map { WakePose(index: $0, standing: standing, interruptedSettle: interruptedSettle) }
            let gaitTick = wakeBegan.map { (restTick ?? 0) + Int(max(0, time - $0 - WakePose.duration) * 5) } ?? Int(time * 5)
            let lookout = standingLeg?.frame(at: time) ?? StandingLeg.Frame(offset: standingStop)
            let backdrop = inFlight ? nil : background.image(sky: sky, height: pose.height, size: size, scale: displayScale)
            DeskLandscape.draw(in: c, size: size, pose: pose, tick: still ? 0 : gaitTick,
                               sky: sky, sleeping: sleeping, wake: wake, settling: reduced ? nil : settling,
                               restTick: !reduced && (sleeping || wake != nil) ? restTick : nil,
                               lookout: reduced ? .init() : lookout, background: backdrop)
          }
        }
      }
    }.overlay {
      if sleeping && (settling == nil || reduced) {
        GeometryReader { geo in
          let x = geo.size.width / 256, y = geo.size.height / 156
          let placement = DeskLandscape.placement(at: reduced ? 0 : restTick ?? 0)
          SleepingMeerkatView(animated: !reduced)
            .frame(width: 62 * 2.4 * x, height: 27 * 2.4 * y)
            .scaleEffect(x: placement.left ? -1 : 1, y: 1)
            .position(x: placement.center * x, y: (117 - 12.5 * 2.4) * y)
        }.allowsHitTesting(false)
      }
    }.aspectRatio(256.0/156.0, contentMode: .fit).accessibilityHidden(true)
  }
}

struct SkyWash: View {
  let standing: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced

  private func wash(_ top: Color, _ bottom: Color) -> LinearGradient {
    LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
  }
  var body: some View {
    ZStack {
      wash(Studio.lilac, Studio.peach)
      wash(Studio.mint, Studio.butter)
        .opacity(standing ? 1 : 0)
    }.animation(reduced ? nil : .easeInOut(duration: DeskFlight.duration), value: standing)
      .ignoresSafeArea().accessibilityHidden(true).allowsHitTesting(false)
  }
}
