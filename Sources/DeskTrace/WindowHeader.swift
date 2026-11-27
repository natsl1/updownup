import AppKit
import SwiftUI

struct WindowHeader<Trailing: View>: View {
  @ViewBuilder let trailing: () -> Trailing

  var body: some View {
    HStack(spacing: 10) {
      HeaderDragArea().frame(maxWidth: .infinity).frame(height: 36).accessibilityHidden(true)
      trailing()
    }
    // AppKit owns the leading traffic lights, including their hover and full-screen behavior.
    .padding(.leading, 86).padding(.trailing, 18)
    .frame(height: 40)
  }
}

private struct HeaderDragArea: NSViewRepresentable {
  final class Handle: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
      guard let window else { return }
      if event.clickCount == 2 { window.performZoom(nil) }
      else { window.performDrag(with: event) }
    }
  }
  func makeNSView(context: Context) -> Handle { Handle() }
  func updateNSView(_ view: Handle, context: Context) {}
}
