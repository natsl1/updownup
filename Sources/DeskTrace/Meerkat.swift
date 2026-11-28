import AppKit

/// The origin is between the feet; the stage and icon share the same pixel art.
enum Meerkat {
  static let ink = rgb(0x362437)
  private static let sand = rgb(0xe6a35a)
  private static let gold = rgb(0xffcf79)
  private static let shade = rgb(0xb76c49)
  private static let bib = rgb(0xffe9bb)
  private static let coral = rgb(0xfd7677), turquoise = rgb(0x38bbaa)
  private static let mask = rgb(0x65404a)
  private static let fur: [Character: CGColor] = [
    "#": ink, "s": sand, "g": gold, "v": shade, "c": bib, "m": mask, "r": coral, "t": turquoise, "*": rgb(0xfff6e0)
  ]

  enum Posture { case walking, braced, scanning }
  enum Look { case forward, right, left }

  /// Hold each look long enough to read, and pass through the front view when turning.
  static func look(at tick: Int) -> Look {
    switch tick % 48 {
    case 6..<18: return .right
    case 26..<41: return .left
    default: return .forward
    }
  }

  private struct Pixels {
    let runs: [(CGRect, Character)]
    init(_ rows: [String]) {
      var result: [(CGRect, Character)] = []
      for (y, row) in rows.enumerated() {
        let pixels = Array(row)
        var x = 0
        while x < pixels.count {
          let start = x, color = pixels[x]
          x += 1
          while x < pixels.count && pixels[x] == color { x += 1 }
          if color != " " { result.append((CGRect(x: start, y: y, width: x-start, height: 1), color)) }
        }
      }
      runs = result
    }
    func paint(_ c: CGContext, x: Int, y: Int, rowOffsets: [Double] = []) {
      for (rect, key) in runs {
        c.setFillColor(Meerkat.fur[key]!)
        let r = rect.offsetBy(dx: CGFloat(x), dy: CGFloat(y))
        guard !rowOffsets.isEmpty else { c.fill(r); continue }
        // Adjacent rows share their bent edge so the thin outline stays connected.
        let row = Int(rect.minY)
        let top = rowOffsets[row], bottom = rowOffsets[row+1]
        c.beginPath()
        c.move(to: CGPoint(x: r.minX + top, y: r.minY))
        c.addLine(to: CGPoint(x: r.maxX + top, y: r.minY))
        c.addLine(to: CGPoint(x: r.maxX + bottom, y: r.maxY))
        c.addLine(to: CGPoint(x: r.minX + bottom, y: r.maxY))
        c.closePath()
        c.fillPath()
      }
    }
  }

  // Back to the left, belly to the right. Rotate this long torso around the hindquarters.
  private static let torso = Pixels([
    "    #####",
    "   #sgccg#",
    "  #ssggccc#",
    " #vssggcccc#",
    " #mvssggccc#",
    " #mvssgcccc#",
    " #vssggcccc#",
    " #ssgggcccc#",
    " #mvssggccc#",
    " #mvssggccc#",
    " #vssgggccc#",
    " #sssgggcc#",
    "  #vvssggc#",
    "  #vvssgg#",
    "   #vvss#",
    "    ####",
  ])
  private static let front = Pixels([
    "  ###       ###",
    " #vsv#######vsv#",
    " #msvsgggggsvsm#",
    "  #vsggcccggsv#",
    "  #sgcccccccgs#",
    " #sgmmmccgmmmgs#",
    " #sm*##ccg*##ms#",
    " #sm###ccg###ms#",
    "  #smmgcccgmms#",
    "  #rrccc#cccrr#",
    "   #gccc##ccg#",
    "    #gcccccg#",
    "     ##ggg##",
    "       ###",
  ])
  // A three-quarter face keeps both eye patches readable on the walking sprite.
  private static let profile = Pixels([
    "     #######",
    "  ###sgggggs##",
    " #mrvsggggssms#",
    " #mmvsgggcggs#",
    "  #sggccccccgs#",
    " #ssgmmmmccmmg#",
    " #ssm*###cc*#mg#",
    " #ssm####gc##mc##",
    "  #gsmmmgcccccc####",
    "  #grrrgccccccgg###",
    "   #ggccccggmmm##",
    "    #sgcccccc#",
    "     ##ggcc##",
    "       ####",
  ])
  enum Movement: Hashable {
    case still, walk(Int), uprightStep(Int, left: Bool), dance(beat: Int, rising: Bool)

    init(pose: FlightPose, tick: Int) {
      if let rising = pose.dancingUp {
        self = .dance(beat: tick % 8, rising: rising)
      } else if pose.posture == .walking {
        self = .walk(tick % 6)
      } else {
        self = .still
      }
    }
  }

  // The contact half of the stride sweeps back along the desk. On the return
  // half the knee bends and the toes clear the ground.
  private static let steps: [(reach: Double, lift: Double)] = [
    (4, 0), (1, 0), (-2, 0), (-4, 0), (-2, 3), (2, 3)
  ]

  // Distance runs from the neck (0) through the hips (1) to the tail tip.
  private struct WalkWave {
    let phase: Double

    init?(_ movement: Movement) {
      guard case let .walk(frame) = movement else { return nil }
      phase = Double(frame) / Double(steps.count)
    }

    func offset(at distance: Double) -> Double {
      // A shallow flex through the back, with most of the swing past the hips.
      let amplitude = 0.55 * min(distance, 1) + 1.6 * max(0, distance - 1)
      return amplitude * sin(2 * .pi * (0.25 * distance - phase))
    }
  }

  static func draw(in c: CGContext, height h: Double, movement: Movement, facing: Look, tilt: Double = 0, stretch: Double = 0, crouch: Double = 0, drowsy: Bool = false) {
    c.saveGState()
    defer { c.restoreGState() }
    c.setShouldAntialias(false)
    var sway = 0.0, bounce = 0.0, armSwing = 0.0
    var danceDirection: Bool?
    if case let .dance(beat, rising) = movement {
      let rhythm = Double(beat) * .pi / 4
      sway = sin(rhythm)
      bounce = abs(sway) * (rising ? -2 : 3)
      armSwing = sway * (rising ? 1 : -1)
      danceDirection = rising
    }
    let ripple = WalkWave(movement)
    let hipX = -14 + 12*h + sway*2, restingHipY = -8 + 2*h + bounce - 4*stretch + 4*crouch
    let hipY = restingHipY + (ripple?.offset(at: 1) ?? 0)
    let angle = 1.48 * (1-h) + tilt * .pi/180 + sway*0.12 + 0.28*stretch + 0.07*crouch
    let length = 31 - 17*h
    let neckX = hipX + length*sin(angle), neckY = restingHipY - length*cos(angle) + (ripple?.offset(at: 0) ?? 0)

    func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ height: CGFloat, _ color: CGColor) {
      c.setFillColor(color)
      c.fill(CGRect(x: x.rounded(), y: y.rounded(), width: w, height: height))
    }
    func limb(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat, _ width: CGFloat, _ color: CGColor) {
      let steps = max(1, Int(ceil(max(abs(endX - x), abs(endY - y)))))
      for i in 0...steps {
        let t = Double(i) / Double(steps)
        block(x + (endX - x)*t, y + (endY - y)*t, width, width, color)
      }
    }
    func foot(front: Bool, far: Bool) {
      let side = far ? -1.0 : 1.0
      let rootX = front ? neckX - 4 : hipX
      let x = rootX + side*2
      let y = front ? neckY + 3 : hipY
      var pawX = x, pawY = -1.0
      var elbowOut = 0.0
      if case let .walk(frame) = movement {
        // Diagonal partners alternate support. A near paw always overlaps the floor.
        let step = steps[(frame + (front == far ? 3 : 0)) % steps.count]
        pawX += step.reach + (front ? 8 * stretch : 0)
        pawY -= step.lift
      } else if front {
        pawY += (y + 4)*h
        pawX += 0.8*h + 10*stretch + 3*crouch
        if let rising = danceDirection {
          let accent = side * armSwing
          elbowOut = side*3
          pawX += side*(8 + 3*accent)
          pawY = y + (rising ? -2 : 2) - (rising ? 7 : 4)*accent
        }
      } else if danceDirection != nil {
        let lift = max(0, side*sway)
        pawX += side*(1 + 4*lift) - sway*2
        pawY -= 4*lift
      }
      if case let .uprightStep(beat, left) = movement {
        let step = steps[(beat + (far ? 3 : 0)) % steps.count]
        let sign = left ? -1.0 : 1.0
        if front {
          pawX -= sign * step.reach * 0.35
        } else {
          pawX += sign * step.reach * 0.75
          pawY -= step.lift * 0.65
        }
      }
      let kneeX = (x + pawX)/2 + (front ? -1 : 2) + elbowOut
      let kneeY = (y + pawY)/2 - 1
      let color = far ? mask : shade
      limb(x, y, kneeX, kneeY, 2, color)
      limb(kneeX, kneeY, pawX, pawY-1, 2, color)
      block(pawX, pawY, far ? 3 : 4, 1, ink)
    }

    let tipX = hipX - 17 + 6*h
    let tipY = -4 + 2*h + sway*3 - 4*stretch
    if let ripple {
      // Carry the spine's curve past the hips and taper into a dark tail tip.
      var x = hipX, y = hipY
      for segment in 1...6 {
        let t = Double(segment)/6
        let endX = hipX + (tipX - hipX)*t
        let endY = restingHipY + (tipY - 2 - restingHipY)*t
          + ripple.offset(at: 1 + (hipX - endX)/length)
        let width = segment < 5 ? 3.0 : 2.0
        limb(x, y, endX, endY, width, ink)
        if segment < 5 { limb(x, y, endX, endY, width-1, shade) }
        x = endX
        y = endY
      }
    } else {
      limb(hipX - 1, hipY, tipX + 6, tipY, 3, ink)
      limb(hipX - 1, hipY, tipX + 6, tipY, 2, shade)
      limb(tipX + 6, tipY, tipX, tipY-1, 2, ink)
    }
    foot(front: false, far: true)
    foot(front: true, far: true)

    c.saveGState()
    c.translateBy(x: hipX, y: restingHipY)
    c.rotate(by: angle)
    c.scaleBy(x: 1.0, y: length / 15)
    let bends = ripple.map { wave in
      (0...16).map { row in wave.offset(at: Double(row)/15) }
    } ?? []
    torso.paint(c, x: -5, y: -15, rowOffsets: bends)
    c.restoreGState()
    foot(front: false, far: false)
    foot(front: true, far: false)
    // Broad colour bands stay legible at menu size. Only the loose end flutters.
    let ribbonPhase: Double
    switch movement {
    case let .walk(frame), let .uprightStep(frame, _): ribbonPhase = Double(frame)/6
    case let .dance(beat, _): ribbonPhase = Double(beat)/8
    case .still: ribbonPhase = 0
    }
    let ribbonColors = [coral, gold, turquoise]
    let ribbonLength = Int((11 + 16*(1-h)).rounded())
    for pixel in 0..<ribbonLength {
      let t = Double(pixel) / Double(ribbonLength)
      let flutter = sin((ribbonPhase - t)*2 * .pi)*t
      let y = neckY - 1 - 6*t + flutter
      let bandHeight = pixel >= ribbonLength-6 ? 1 : 2
      for (band, color) in ribbonColors.enumerated() where pixel < ribbonLength - band {
        block(neckX-3-Double(pixel), y+Double(band*bandHeight), 1, Double(bandHeight), color)
      }
    }
    block(neckX-5, neckY, 8, 3, coral)
    block(neckX-4, neckY+2, 4, 2, turquoise)
    c.translateBy(x: neckX, y: neckY)
    if facing == .left { c.scaleBy(x: -1, y: 1) }
    (facing == .forward ? front : profile).paint(c, x: -8, y: -12)
    if drowsy {
      block(-3, -6, 4, 1, mask)
      block(3, -6, 2, 1, mask)
    }
  }

  // One silhouette keeps the hip, shoulder, resting cheek and forelegs connected.
  private static let resting = Pixels([
    "                        #######     ###   ######",
    "                    #####ssgggg#####mms####sssss#",
    "                  ###ssssggssggggg#mvvmgggggggss#",
    "                 ##sggssggssgggsgg#mmvmmggggggggs#",
    "                ##sgggsgggsrrgsggr#smmmgggsvvggggs#",
    "               ##sggggggggggrrrrrr##ssgggmsvvvsggg#",
    "              ##ssgggvvvgggggtttttt#sscccv#mm##scgg",
    "              #ssgggvvvggggggggtttt#ssccccm##vvcccgg",
    "              #ssggvvvggggggggccccc##ssccccccccccccgg#",
    "              #ssgvvvggggggggccccccc###sscccccccccccc###",
    " m             vvvvvvggggggggccccccccc####ssccccccccc##",
    " mmmm     mmmms#vvvvvvssssssscccccvvvvccc####ssccc##",
    "  mmsssmmmmsssss##vvvvvvvvvvvsssvvcccccccccm####ggggm",
    "   mmssssssssmmmmm#####ssvvvvvsssvvccccccccccmsmmssmms",
    "      mmmmmm           ########### vvvvvvvvvvvvv",
  ])
  private static let littleZ = Pixels(["ggg","  g"," g ","ggg"])
  private static let bigZ = Pixels(["tttt","  t "," t  ","tttt"])

  static func drawSettling(in c: CGContext, pose: SettlingPose) {
    if pose.index >= 10 {
      drawWaking(in: c, pose: WakePose(index: pose.index == 10 ? 1 : 0, standing: false))
    } else {
      draw(in: c, height: pose.height, movement: .still,
           facing: pose.height > 0.8 ? .forward : .right, crouch: pose.crouch,
           drowsy: pose.index >= 8)
    }
  }

  static func drawWaking(in c: CGContext, pose: WakePose) {
    if let start = pose.interruptedSettle, pose.index < 4 {
      draw(in: c, height: pose.height, movement: .still, facing: pose.height > 0.8 ? .forward : .right,
           stretch: pose.reach, crouch: start.crouch * (1 - Double(pose.index) / 4))
      return
    }
    if pose.index < 2 {
      resting.paint(c, x: -31, y: -15)
      if pose.index == 1 {
        c.setFillColor(bib)
        c.fill(CGRect(x: 13, y: -9, width: 2, height: 1))
      }
      return
    }
    draw(in: c, height: pose.height, movement: .still,
         facing: pose.height > 0.8 ? .forward : .right,
         stretch: pose.reach, crouch: pose.index == 2 ? 0.9 : 0)
  }

  static func sleepImage(frame: Int) -> NSImage {
    NSImage(size: NSSize(width: 62, height: 27), flipped: true) { _ in
      guard let c = NSGraphicsContext.current?.cgContext else { return false }
      c.saveGState()
      defer { c.restoreGState() }
      c.setShouldAntialias(false)
      resting.paint(c, x: 0, y: 10)
      // A warm shadow changes only inside the chest, under the scarf.
      c.setFillColor(sand.copy(alpha: [0.15, 0.28, 0.48, 0.65, 0.55, 0.38, 0.22, 0.14][frame])!)
      c.fill(CGRect(x: 31, y: 20, width: 4, height: 1))
      c.fill(CGRect(x: 34, y: 19, width: 2, height: 1))
      let rise = frame / 2
      c.setAlpha([0.45, 0.7, 0.85, 0.9, 0.9, 0.8, 0.55, 0.28][frame])
      littleZ.paint(c, x: 50 + rise/2, y: 10 - rise)
      bigZ.paint(c, x: 55 + rise/2, y: 5 - rise)
      return true
    }
  }

  struct MenuFrame: Hashable {
    static let size = NSSize(width: 54, height: 22)
    let posture: Posture, look: Look
    let movement: Movement
    let settling: SettlingPose?
    let wake: WakePose?
    let tilt, level, stretch: Int

    init(pose: FlightPose, tick: Int, wake: WakePose? = nil, settling: SettlingPose? = nil, lookout: StandingLeg.Frame? = nil, stretch: Int = 0) {
      self.stretch = stretch
      self.settling = settling
      self.wake = wake
      posture = pose.posture
      look = lookout?.look ?? (posture == .scanning ? Meerkat.look(at: tick) : .right)
      movement = lookout?.movement ?? Movement(pose: pose, tick: tick)
      level = Int(((settling?.height ?? wake?.height ?? pose.height) * 32).rounded())
      tilt = Int((pose.tilt / 2).rounded())
    }

    func image(darkMenu: Bool = false) -> NSImage {
      NSImage(size: Self.size, flipped: true) { _ in
        guard let c = NSGraphicsContext.current?.cgContext else { return false }
        let h = Double(level) / 32
        c.saveGState()
        defer { c.restoreGState() }
        // A fixed strip directly under the planted paws anchors the gait at menu size.
        c.setFillColor(NSColor.labelColor.withAlphaComponent(0.30).cgColor)
        c.fill(CGRect(x: 13 + 7*h, y: 20, width: 34 - 22*h, height: 1))
        // A crisp warm edge separates the dark tail and paws from a dark menu bar.
        if darkMenu {
          c.setShadow(offset: CGSize(width: 0, height: 0.7), blur: 0, color: bib.copy(alpha: 0.8))
          c.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer { if darkMenu { c.endTransparencyLayer() } }
        c.translateBy(x: 29-3*h, y: 20)
        var scale = 0.82 - 0.23*h
        if case .dance = movement {
          // Leave headroom through every beat, including an overhead paw at mid-travel.
          let steepest = max(0, 1.48*(1-h) - 0.18)
          let reach = 8 - 2*h + 2 + (31 - 17*h)*cos(steepest) + 12
          scale = min(scale, 19 / reach)
        }
        c.scaleBy(x: scale, y: scale)
        if let settling { Meerkat.drawSettling(in: c, pose: settling); return true }
        if let wake { Meerkat.drawWaking(in: c, pose: wake); return true }
        Meerkat.draw(in: c, height: h, movement: movement, facing: look, tilt: Double(tilt*2), stretch: Double(stretch) / 8)
        return true
      }
    }
  }
}
