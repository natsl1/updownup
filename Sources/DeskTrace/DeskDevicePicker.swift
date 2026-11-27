import DeskCore
import SwiftUI

struct DeskDevicePicker: View {
  let connected: [DeskAccessory]
  @Binding var selected: [DeskAccessory]
  @State private var hoveredID: String?
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    let online = Set(connected.map(\.id))
    let devices = connected + selected.filter { !online.contains($0.id) }
    VStack(alignment: .leading, spacing: 10) {
      Text("Choose devices that stay on your desk. Tracking runs while any selected device is connected.").font(.subheadline)
      VStack(alignment: .leading, spacing: 5) {
        ForEach(devices) { device in
          deviceRow(device, connected: online.contains(device.id))
            .transition(reduced ? .identity : .opacity.combined(with: .move(edge: .top)))
        }
      }.animation(reduced ? nil : .easeInOut(duration: 0.2), value: devices.map(\.id))
      if selected.contains(where: { $0.id.hasPrefix("bluetooth:") }) {
        Text("A wireless keyboard can stay connected after you leave the desk.").font(.caption).foregroundStyle(Studio.muted)
      }
      if devices.isEmpty { Text("Connect a desk display or USB accessory to select it.").font(.callout) }
      Text(selected.isEmpty ? "Tracking anywhere · No devices selected" : "Tracking pauses when all selected devices disconnect.")
        .font(.caption).foregroundStyle(Studio.muted)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func deviceRow(_ device: DeskAccessory, connected: Bool) -> some View {
    let chosen = selected.contains { $0.id == device.id }
    let hovering = hoveredID == device.id
    let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
    return Button {
      if chosen { selected.removeAll { $0.id == device.id } }
      else { selected.append(device) }
    } label: {
      HStack(spacing: 10) {
        Image(systemName: symbol(for: device))
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(chosen ? .white : Studio.violet)
          .frame(width: 32, height: 32)
          .background(chosen ? Studio.teal : Studio.violet.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
        VStack(alignment: .leading, spacing: 2) {
          Text(device.name).font(.subheadline.weight(.semibold)).lineLimit(2)
          if !connected { Text("Disconnected").font(.caption).foregroundStyle(Studio.muted) }
        }
        Spacer(minLength: 2)
        Image(systemName: chosen ? "checkmark.circle.fill" : "plus")
          .font(.system(size: chosen ? 17 : 12, weight: .semibold))
          .foregroundStyle(chosen ? Studio.teal : Studio.ink.opacity(0.5))
          .contentTransition(reduced ? .identity : .symbolEffect(.replace))
          .frame(width: 19).accessibilityHidden(true)
      }
      .padding(.horizontal, 11).padding(.vertical, 5)
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .foregroundStyle(Studio.ink)
      .background(chosen ? Studio.teal.opacity(0.12) : Color.white.opacity(hovering ? 0.98 : 0.65), in: shape)
      .overlay(shape.strokeBorder(chosen ? Studio.teal.opacity(0.75) : Studio.violet.opacity(hovering ? 0.42 : 0.16),
                                  lineWidth: chosen ? 1.5 : 1))
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .onHover { inside in
        if inside { hoveredID = device.id }
        else if hoveredID == device.id { hoveredID = nil }
      }
      .animation(reduced ? nil : .easeOut(duration: 0.16), value: chosen)
      .animation(reduced ? nil : .easeOut(duration: 0.12), value: hovering)
      .accessibilityLabel(connected ? device.name : device.name + ", disconnected")
      .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  private func symbol(for device: DeskAccessory) -> String {
    if device.id.hasPrefix("display:") { return "display" }
    let name = device.name.lowercased()
    if device.id.hasPrefix("bluetooth:") || name.contains("keyboard") { return "keyboard" }
    if name.contains("webcam") || name.contains("camera") { return "video" }
    if name.contains("thunderbolt") { return "bolt.horizontal" }
    if name.contains("card reader") { return "sdcard" }
    return "cable.connector"
  }
}
