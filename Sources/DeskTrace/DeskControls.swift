import DeskCore
import SwiftUI

extension View {
  func deskPaper(_ color: Color = Studio.paper.opacity(0.90), radius: CGFloat = 17) -> some View {
    background(color, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.65)).allowsHitTesting(false))
  }
}

struct DeskPill: ButtonStyle {
  enum Kind { case primary, secondary, quiet }
  var kind: Kind = .secondary

  func makeBody(configuration: Configuration) -> some View {
    Surface(configuration: configuration, kind: kind)
  }

  private struct Surface: View {
    let configuration: ButtonStyle.Configuration
    let kind: Kind
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @State private var hovered = false

    var body: some View {
      let primary = kind == .primary
      let active = enabled && hovered
      let shape = Capsule()
      configuration.label
        .font(.system(primary ? .body : .subheadline, design: .rounded, weight: .semibold))
        .padding(.horizontal, primary ? 19 : 12)
        .frame(minHeight: primary ? 40 : 30)
        .foregroundStyle(primary ? .white : Studio.violet)
        .background {
          if primary {
            shape.fill(LinearGradient(colors: [Studio.violet, Studio.plum],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
              .shadow(color: Studio.violet.opacity(active ? 0.30 : 0.18), radius: active ? 5 : 3, y: 2)
          } else {
            shape.fill(Studio.violet.opacity(active ? 0.14 : kind == .quiet ? 0 : 0.075))
          }
        }
        .overlay(shape.strokeBorder(focused ? Studio.teal : Studio.violet.opacity(kind == .secondary ? 0.18 : 0),
                                    lineWidth: focused ? 2 : 1))
        .contentShape(shape)
        .scaleEffect(configuration.isPressed && !reduced ? 0.97 : 1)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hovered = $0 }
        .animation(reduced ? nil : .easeOut(duration: 0.13), value: active)
        .animation(reduced ? nil : .easeOut(duration: 0.11), value: configuration.isPressed)
    }
  }
}

struct DeskSwitch: ToggleStyle {
  @Environment(\.accessibilityReduceMotion) private var reduced

  func makeBody(configuration: Configuration) -> some View {
    Button { configuration.isOn.toggle() } label: {
      HStack(spacing: 12) {
        configuration.label.font(.subheadline.weight(.medium))
        Spacer(minLength: 12)
        Capsule().fill(configuration.isOn ? Studio.teal : Studio.ink.opacity(0.24))
          .frame(width: 38, height: 23)
          .overlay(alignment: configuration.isOn ? .trailing : .leading) {
            Circle().fill(.white).frame(width: 17, height: 17)
              .overlay {
                if configuration.isOn {
                  Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Studio.teal)
                }
              }.padding(3)
          }.accessibilityHidden(true)
      }.frame(minHeight: 32).contentShape(Rectangle())
    }.buttonStyle(.plain)
      .animation(reduced ? nil : .easeOut(duration: 0.16), value: configuration.isOn)
      .accessibilityRepresentation {
        Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
      }
  }
}

struct DeskMenuItem {
  let title: String
  var icon: String?
  var selected = false
  let action: () -> Void
}

struct DeskMenu<Caption: View>: View {
  let title: String
  let items: [DeskMenuItem]
  @ViewBuilder let caption: () -> Caption
  @State private var open = false
  @State private var hovered: String?
  @FocusState private var focused: String?

  private func activate(_ item: DeskMenuItem) {
    open = false
    item.action()
  }

  var body: some View {
    Button { open.toggle() } label: { caption() }
      .buttonStyle(DeskPill()).accessibilityLabel(title)
      .popover(isPresented: $open) {
        VStack(spacing: 3) {
          ForEach(items, id: \.title) { item in
            let highlighted = hovered == item.title || focused == item.title
            Button { activate(item) } label: {
              HStack(spacing: 10) {
                if let icon = item.icon {
                  Image(systemName: icon).frame(width: 15).accessibilityHidden(true)
                }
                Text(item.title)
                Spacer()
                if item.selected { Image(systemName: "checkmark").accessibilityHidden(true) }
              }.font(.system(.subheadline, design: .rounded, weight: item.selected ? .semibold : .medium))
                .foregroundStyle(item.selected ? Studio.violet : Studio.ink)
                .padding(.horizontal, 10).frame(minHeight: 32)
                .background(Studio.violet.opacity(highlighted ? 0.13 : item.selected ? 0.07 : 0),
                            in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).focused($focused, equals: item.title)
              .onHover { inside in
                if inside { hovered = item.title } else if hovered == item.title { hovered = nil }
              }
              .accessibilityAddTraits(item.selected ? .isSelected : [])
          }
        }.padding(7).frame(minWidth: 190)
          .background(Studio.paper)
          .onAppear { focused = items.first(where: \.selected)?.title ?? items.first?.title }
          .onDisappear { hovered = nil }
          .onMoveCommand { direction in
            guard !items.isEmpty, direction == .up || direction == .down else { return }
            let index = items.firstIndex { $0.title == focused } ?? 0
            focused = items[(index + (direction == .up ? -1 : 1) + items.count) % items.count].title
          }
          .onKeyPress(.return) {
            guard let item = items.first(where: { $0.title == focused }) else { return .ignored }
            activate(item)
            return .handled
          }
          .onExitCommand { open = false }
      }
  }
}

struct DeskNavigation: View {
  @Binding var panel: Panel
  @Namespace private var selection
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var current: Panel { [.today, .history].contains(panel) ? panel : .settings }
  var body: some View {
    HStack(spacing: 2) {
      ForEach([Panel.today, .history, .settings], id: \.self) { item in
        let chosen = current == item
        Button {
          withAnimation(reduced ? nil : .easeInOut(duration: 0.22)) { panel = item }
        } label: {
          Label(item.rawValue, systemImage: item == .today ? "sun.max" : item == .history ? "clock" : "slider.horizontal.3")
            .font(.subheadline.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 7)
            .foregroundStyle(chosen ? Color.white : Studio.ink)
            .background {
              if chosen { Capsule().fill(Studio.ink).matchedGeometryEffect(id: "selection", in: selection) }
            }.contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
      }
    }.padding(3).deskPaper(.white.opacity(0.63), radius: 24)
  }
}

/// Drag anywhere on the scale to preview. Commit one preference write when the drag ends.
struct MinuteControl: View {
  let title: String, icon: String, tint: Color
  @Binding var value: Int
  let range: ClosedRange<Int>
  @GestureState private var preview: Int?
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var shown: Int { preview ?? value }
  private func change(_ delta: Int) {
    let next = min(range.upperBound, max(range.lowerBound, value + delta))
    withAnimation(reduced ? nil : .easeOut(duration: 0.15)) { value = next }
  }
  private func nudge(_ delta: Int) -> some View {
    Button { change(delta) } label: {
      Image(systemName: delta < 0 ? "minus" : "plus").font(.system(size: 11, weight: .bold))
        .frame(width: 25, height: 25).background(.white.opacity(0.83), in: Circle())
    }.buttonStyle(.plain).disabled(!range.contains(value + delta))
      .accessibilityLabel("\(delta < 0 ? "Decrease" : "Increase") \(title.lowercased()) by one minute")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
      HStack(alignment: .center, spacing: 4) {
        Text("\(shown)").font(.system(size: 29, weight: .semibold, design: .rounded)).monospacedDigit()
          .contentTransition(reduced ? .identity : .numericText(value: Double(shown)))
        Text("min").font(.caption.weight(.medium)).foregroundStyle(Studio.muted)
        Spacer(minLength: 6)
        nudge(-1)
        nudge(1)
      }
      DeskScale(value: $value, range: range, preview: $preview, tint: tint,
                label: "\(title) interval", format: { "\($0) minutes" })
    }.padding(14).deskPaper(tint.opacity(0.09)).foregroundStyle(Studio.ink)
  }
}

struct DayMetrics: View {
  let day: DaySummary
  private func tile(_ title: String, _ icon: String, _ value: String, _ tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Label(title, systemImage: icon).font(.subheadline.weight(.medium)).foregroundStyle(tint)
      Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).deskPaper()
  }
  var body: some View {
    HStack(spacing: 9) {
      tile("Sitting", "chair.fill", clockText(day.sitting), Studio.violet)
      tile("Standing", "figure.stand", clockText(day.standing), Studio.teal)
      tile("Transitions", "arrow.up.arrow.down", "\(day.transitions)", Studio.apricot)
    }
  }
}

/// Integer steps keep both minutes and fractional sensitivity settings exactly on their scale.
struct DeskScale: View {
  @Binding var value: Int
  let range: ClosedRange<Int>
  let preview: GestureState<Int?>
  let tint: Color
  let label: String
  let format: (Int) -> String
  var unitsPerValue: Double = 1
  @FocusState private var focused: Bool

  private func step(at x: CGFloat, width: CGFloat) -> Int {
    let fraction = min(1, max(0, (x - 9) / max(1, width - 18)))
    return range.lowerBound + Int((fraction * Double(range.upperBound - range.lowerBound)).rounded())
  }

  var body: some View {
    let shown = min(range.upperBound, max(range.lowerBound, preview.wrappedValue ?? value))
    let fraction = Double(shown - range.lowerBound) / Double(range.upperBound - range.lowerBound)
    GeometryReader { geo in
      let x = 9 + max(0, geo.size.width - 18) * fraction
      ZStack(alignment: .leading) {
        Capsule().fill(tint.opacity(0.14)).frame(height: 5)
        Capsule().fill(tint).frame(width: x, height: 5)
        HStack(spacing: 0) {
          ForEach(0..<9) { i in
            Rectangle().fill(tint.opacity(0.35)).frame(width: 1, height: i.isMultiple(of: 4) ? 6 : 3)
            if i < 8 { Spacer(minLength: 0) }
          }
        }.padding(.horizontal, 9).offset(y: 9)
        Circle().fill(.white).overlay(Circle().strokeBorder(tint, lineWidth: 3))
          .frame(width: 17, height: 17).offset(x: x - 8.5)
      }.frame(maxHeight: .infinity).contentShape(Rectangle())
        .overlay { if focused { RoundedRectangle(cornerRadius: 6).strokeBorder(tint, lineWidth: 2).allowsHitTesting(false) } }
        .gesture(DragGesture(minimumDistance: 0)
          .updating(preview) { drag, draft, _ in draft = step(at: drag.location.x, width: geo.size.width) }
          .onEnded { drag in value = step(at: drag.location.x, width: geo.size.width) })
        .focusable().focused($focused).focusEffectDisabled()
        .onMoveCommand { direction in
          if direction == .left || direction == .down { value = max(range.lowerBound, value - 1) }
          if direction == .right || direction == .up { value = min(range.upperBound, value + 1) }
        }
        .accessibilityRepresentation {
          Slider(value: Binding(get: { Double(value) / unitsPerValue },
                                set: { value = Int(($0 * unitsPerValue).rounded()) }),
                 in: (Double(range.lowerBound) / unitsPerValue)...(Double(range.upperBound) / unitsPerValue),
                 step: 1 / unitsPerValue) { Text(label) }
            .accessibilityValue(format(shown))
        }
    }.frame(height: 29)
  }
}

struct DeskChoice: View {
  let title: String, icon: String, tint: Color, selected: Bool
  var height: CGFloat = 42
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label(title, systemImage: icon)
        .font(.system(size: height > 50 ? 17 : 13, weight: .semibold, design: .rounded))
        .frame(maxWidth: .infinity).frame(height: height)
        .overlay(alignment: .trailing) {
          Image(systemName: "checkmark").font(.caption.bold()).padding(.trailing, 9)
            .opacity(selected ? 1 : 0).accessibilityHidden(true)
        }
        .foregroundStyle(selected ? Color.white : Studio.ink)
        .background(selected ? tint : tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
  }
}
