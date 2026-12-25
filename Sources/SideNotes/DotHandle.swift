import AppKit
import SwiftUI

enum DotPlacement {
    static let margin: CGFloat = 8

    /// Moves the dot to whichever edge of the screen is closest
    static func snapped(_ dot: NSRect, in area: NSRect) -> NSPoint {
        let minX = area.minX + margin, maxX = area.maxX - dot.width - margin
        let minY = area.minY + margin, maxY = area.maxY - dot.height - margin
        let x = min(max(dot.minX, minX), maxX), y = min(max(dot.minY, minY), maxY)
        let options = [(x - minX, NSPoint(x: minX, y: y)), (maxX - x, NSPoint(x: maxX, y: y)),
                       (y - minY, NSPoint(x: x, y: minY)), (maxY - y, NSPoint(x: x, y: maxY))]
        return options.min { $0.0 < $1.0 }!.1
    }

    /// Opens the panel on the dot's side of the screen, level with the dot where it fits
    static func panel(size: NSSize, near dot: NSRect, in area: NSRect) -> NSRect {
        let width = min(size.width, area.width), height = min(size.height, area.height)
        let x = dot.midX < area.midX ? dot.minX - margin : dot.maxX + margin - width
        let y = dot.maxY + margin - height
        return NSRect(x: min(max(x, area.minX), area.maxX - width),
                      y: min(max(y, area.minY), area.maxY - height),
                      width: width, height: height)
    }
}

/// Click opens the notes. Long-press, or just drag, moves the dot.
struct DotHandle: NSViewRepresentable {
    @Binding var hovering: Bool
    @Binding var lifted: Bool
    let open: () -> Void

    func makeNSView(context: Context) -> DotHandleView {
        let view = DotHandleView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: DotHandleView, context: Context) {
        view.onHover = { hovering = $0 }
        view.onLift = { lifted = $0 }
        view.onOpen = open
    }
}

final class DotHandleView: NSView {
    var onHover: (Bool) -> Void = { _ in }
    var onLift: (Bool) -> Void = { _ in }
    var onOpen: () -> Void = {}
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }      // replaced in tests

    private var grab: NSPoint?          // pointer position inside the window
    private var start = NSPoint.zero
    private var timer: Timer?
    private var lifted = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        toolTip = "Click to open SideNotes. Hold and drag to move."
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Open SideNotes")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onOpen(); return true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }

    override func mouseDown(with event: NSEvent) {
        grab = event.locationInWindow
        start = pointer()
        lifted = false
        let t = Timer(timeInterval: 0.3, repeats: false) { [weak self] _ in self?.lift() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grab, let window else { return }
        let mouse = pointer()
        if !lifted {
            guard hypot(mouse.x - start.x, mouse.y - start.y) > 4 else { return }
            lift()
        }
        window.setFrameOrigin(NSPoint(x: mouse.x - grab.x, y: mouse.y - grab.y))
    }

    override func mouseUp(with event: NSEvent) {
        guard grab != nil else { return }
        grab = nil
        timer?.invalidate()
        guard lifted else { onOpen(); return }
        lifted = false
        onLift(false)
        let mouse = pointer()
        if hypot(mouse.x - start.x, mouse.y - start.y) > 4 { (window as? SidePanel)?.dropDot() }
    }

    private func lift() {
        guard grab != nil, !lifted else { return }
        timer?.invalidate()
        lifted = true
        onLift(true)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
