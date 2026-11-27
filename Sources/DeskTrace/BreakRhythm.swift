import SwiftUI

private enum BreakPreset: Int, CaseIterable {
  case relaxed = 45, standard = 30, frequent = 20

  var title: String {
    switch self {
    case .relaxed: return "Relaxed"
    case .standard: return "Medical guidance"
    case .frequent: return "Frequent"
    }
  }

  var sitting: Int { rawValue }
  var moving: Int { 5 }
}

struct BreakRhythm: View {
  @Binding var sitting: Int
  @Binding var standing: Int
  let select: (Int, Int) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 6) {
        ForEach(BreakPreset.allCases, id: \.self) { preset in
          let selected = sitting == preset.sitting && standing == preset.moving
          Button {
            withAnimation(reduced ? nil : .easeInOut(duration: 0.18)) {
              select(preset.sitting, preset.moving)
            }
          } label: {
            VStack(spacing: 4) {
              Text(preset.title).font(.subheadline.weight(.semibold))
              Text("\(preset.sitting) / \(preset.moving) min").font(.caption.monospacedDigit())
            }.frame(maxWidth: .infinity).padding(.vertical, 9)
              .foregroundStyle(selected ? Color.white : Studio.ink)
              .background(selected ? Studio.violet : Studio.violet.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
              .contentShape(Rectangle())
          }.buttonStyle(.plain)
            .accessibilityLabel("\(preset.title), sit \(preset.sitting) minutes, stand or move \(preset.moving) minutes")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
      HStack(spacing: 10) {
        MinuteControl(title: "Sitting", icon: "chair.fill", tint: Studio.violet, value: $sitting, range: 1...240)
        MinuteControl(title: "Standing or moving", icon: "figure.walk", tint: Studio.teal, value: $standing, range: 1...120)
      }
      VStack(alignment: .leading, spacing: 4) {
        Text("The American College of Sports Medicine suggests getting up about every 30 minutes to stretch or walk. updownup pairs each interval with an adjustable five-minute break.")
          .font(.caption).foregroundStyle(Studio.muted)
        Link("ACSM · Sit Less. Move More.", destination: URL(string: "https://www.exerciseismedicine.org/wp-content/uploads/2021/04/EIM_Rx-for-Health_Sit-Less-Move-More.pdf")!)
          .font(.caption.weight(.medium)).foregroundStyle(Studio.violet)
      }
    }
  }
}
