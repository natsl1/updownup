import Foundation

/// One stop to look around, followed by a short upright walk. Both displays sample
/// the same leg on the existing five-beat clock. Randomness is sampled only at stops.
struct StandingLeg {
  struct Frame {
    var offset = 0.0   // Fraction of the available horizontal travel on each surface.
    var look = Meerkat.Look.forward
    var movement = Meerkat.Movement.still
  }

  let began: Double
  let from, to: Double
  let pauseTicks, walkTicks: Int
  let firstLook: Meerkat.Look
  var end: Double { began + Double(pauseTicks + walkTicks) / 5 }

  init(from: Double, at time: Double, using random: inout some RandomNumberGenerator) {
    self.from = from
    began = time
    // Interior stops allow successive walks in the same direction as well as turns.
    let candidates = (-8...8).map { Double($0) / 8 }.filter { (0.35...1.25).contains(abs($0 - from)) }
    to = candidates.randomElement(using: &random)!
    pauseTicks = Int.random(in: 20...46, using: &random)
    walkTicks = max(7, Int((abs(to - from) * Double.random(in: 11...16, using: &random)).rounded()))
    firstLook = Bool.random(using: &random) ? .right : .left
  }

  func frame(at time: Double) -> Frame {
    let tick = max(0, Int(((time - began) * 5).rounded(.down)))
    let direction: Meerkat.Look = to > from ? .right : .left
    if tick < pauseTicks {
      let look: Meerkat.Look
      switch tick {
      case 0..<(pauseTicks / 4): look = .forward
      case (pauseTicks / 4)..<(pauseTicks * 3 / 5): look = firstLook
      case (pauseTicks * 3 / 5)..<(pauseTicks - 4): look = .forward
      default: look = direction
      }
      return Frame(offset: from, look: look)
    }
    let step = tick - pauseTicks
    guard step < walkTicks else { return Frame(offset: to, look: direction) }
    let progress = Double(step) / Double(walkTicks)
    let eased = progress * progress * (3 - 2 * progress)
    return Frame(offset: from + (to - from) * eased, look: direction,
                 movement: .uprightStep(step % 6, left: to < from))
  }
}
