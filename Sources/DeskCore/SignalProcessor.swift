import Foundation
import simd

package struct FeatureFrame {
  package let sample: Sample
  package let vertical: Double
  package let vibration: Double
  package let angle: Double
  package let interval: Double
}
package struct SignalProcessor {
  private var gravity = Vector.zero
  private var smooth = Vector.zero
  private var energy = 0.0
  private var last: Double?
  package init() {}
  package mutating func process(_ s: Sample) -> FeatureFrame? {
    guard s.valid else {
      self = Self()
      return nil
    }
    let dt = s.time - (last ?? s.time)
    if dt <= 0 || dt > 0.20 || last == nil {
      self = Self()
      gravity = s.accel
      smooth = s.accel
      last = s.time
      return nil
    }
    last = s.time
    let length = simd_length(gravity)
    guard length > 0.3 else {
      gravity = s.accel
      return nil
    }
    let normal = gravity / length
    let vertical = simd_dot(s.accel - gravity, normal)
    smooth += (s.accel - smooth) * (1 - exp(-dt / 0.035))
    // Estimate tilt from the low-pass acceleration. A lateral jolt can tilt a single raw sample.
    let cosine = simd_dot(normal, smooth) / max(0.001, simd_length(smooth))
    let angle = acos(min(1, max(-1, cosine))) * 180 / .pi
    energy += (simd_length_squared(s.accel - smooth) - energy) * (1 - exp(-dt / 0.065))
    gravity += (s.accel - gravity) * (1 - exp(-dt / 3))
    return FeatureFrame(
      sample: s, vertical: vertical, vibration: sqrt(max(0, energy)), angle: angle, interval: dt)
  }
}
