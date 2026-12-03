import Foundation

/// How often the app asks GitHub for a newer release.
package enum UpdateFrequency: String, CaseIterable, Codable, Identifiable {
  case launch, weekly, monthly, quarterly, yearly, never

  package var id: String { rawValue }
  package var title: String {
    switch self {
    case .launch: return "Every time updownup opens"
    case .weekly: return "Every week"
    case .monthly: return "Every month"
    case .quarterly: return "Every 3 months"
    case .yearly: return "Every year"
    case .never: return "Only when I check"
    }
  }
  /// Days between automatic checks. Launch-only and manual checks have none.
  package var days: Int? {
    switch self {
    case .launch, .never: return nil
    case .weekly: return 7
    case .monthly: return 30
    case .quarterly: return 91
    case .yearly: return 365
    }
  }
  /// Launch-only checks run once per launch. Interval checks run at launch or while the app is
  /// open, once the interval has passed since the last successful check.
  package func isDue(now: Date, lastCheck: Date?, atLaunch: Bool) -> Bool {
    switch self {
    case .never: return false
    case .launch: return atLaunch
    default:
      guard let lastCheck, let days else { return true }
      return now.timeIntervalSince(lastCheck) >= Double(days) * 86_400 || now < lastCheck
    }
  }
}

package enum UpdateVersion {
  /// "v1.2.10" → [1, 2, 10]. Anything after a non-numeric part is ignored.
  package static func parts(_ version: String) -> [Int] {
    let trimmed = version.hasPrefix("v") || version.hasPrefix("V") ? String(version.dropFirst()) : version
    var result: [Int] = []
    for part in trimmed.split(separator: ".") {
      guard let number = Int(part.prefix { $0.isNumber }) else { break }
      result.append(number)
      if part.contains(where: { !$0.isNumber }) { break }
    }
    return result
  }
  package static func isNewer(_ candidate: String, than current: String) -> Bool {
    let a = parts(candidate), b = parts(current)
    guard !a.isEmpty, !b.isEmpty else { return false }
    for i in 0..<max(a.count, b.count) {
      let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
      if x != y { return x > y }
    }
    return false
  }
}
