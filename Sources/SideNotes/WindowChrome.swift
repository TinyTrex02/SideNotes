import AppKit
import SwiftUI

/// Empty space that moves the window. The system does the dragging, so it is as smooth as a title bar.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragView { WindowDragView() }
    func updateNSView(_ view: WindowDragView, context: Context) {}
}

final class WindowDragView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }     // handled below, so it never happens twice
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

/// Red closes, yellow shrinks to the dot
struct WindowButtons: View {
    let close: () -> Void
    let collapse: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            button(Color(red: 1, green: 0.37, blue: 0.34), "xmark", "Close SideNotes", close)
            button(Color(red: 1, green: 0.74, blue: 0.18), "minus", "Shrink to the dot", collapse)
        }
        .onHover { hovering = $0 }
    }

    private func button(_ color: Color, _ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .overlay(Circle().stroke(.black.opacity(0.12), lineWidth: 0.5))
                .overlay {
                    Image(systemName: icon)
                        .font(.system(size: 7, weight: .heavy))
                        .foregroundStyle(.black.opacity(hovering ? 0.6 : 0))
                }
                .frame(width: 13, height: 13)
                .padding(3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Rounded group of controls, like the ones in the Notes toolbar
struct ControlGroupBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 6)
            .frame(height: 30)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .overlay(Capsule().stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
    }
}

extension View {
    func controlGroup() -> some View { modifier(ControlGroupBackground()) }
}
