import AppKit
import SwiftUI
import Combine
import QuartzCore

final class SidePanel: NSPanel {
    private let state: AppState
    private var bag = Set<AnyCancellable>()
    private var hasPlacedPanel = false
    private static let expandedStyle: NSWindow.StyleMask = [.nonactivatingPanel, .resizable]
    private var expandedFrame: NSRect?
    private var dotMoved = false            // moved since the panel was collapsed
    private let dotSize = NSSize(width: 52, height: 52)
    private static let smallestPanel = NSSize(width: 300, height: 300)    // leaves room to grab the toolbar
    private static let panelKey = "panelFrame"
    private static let dotKey = "dotOrigin"

    init(state: AppState) {
        self.state = state
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 700),
            styleMask: Self.expandedStyle,
            backing: .buffered,
            defer: false
        )
        // Appear on every Space and over full-screen apps
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false     // WindowDragArea and DotHandle do the dragging
        minSize = Self.smallestPanel
        contentView = NSHostingView(rootView: ContentView().environmentObject(state))

        state.$pinned.sink { [weak self] p in
            guard let self else { return }
            self.level = p ? .floating : .normal
            if p && self.isVisible { self.orderFrontRegardless() }
        }.store(in: &bag)
        state.$opacity
            .combineLatest(state.$appearanceMode)
            .sink { [weak self] opacity, mode in
                self?.alphaValue = mode == .dark ? 1 : CGFloat(opacity)
                self?.appearance = mode == .dark ? NSAppearance(named: .darkAqua) : nil
            }
            .store(in: &bag)
        state.$isCollapsed
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] collapsed in self?.setCollapsed(collapsed) }
            .store(in: &bag)
    }

    override var canBecomeKey: Bool { true }

    // MARK: Remembering positions

    /// First appearance after launch: same place and same shape as last time
    func restore() {
        var saved = UserDefaults.standard.string(forKey: Self.panelKey).map(NSRectFromString) ?? .zero
        saved.size.width = max(saved.width, minSize.width)
        saved.size.height = max(saved.height, minSize.height)
        if UserDefaults.standard.object(forKey: Self.panelKey) != nil, Self.isReachable(saved) {
            setFrame(saved, display: true)
            hasPlacedPanel = true
        } else {
            placePanelIfNeeded()
        }
        if state.isCollapsed { setCollapsed(true, animated: false) }
        orderFrontRegardless()
    }

    func saveFrame() {
        guard hasPlacedPanel else { return }
        let panel = state.isCollapsed ? expandedFrame : frame
        if let panel { UserDefaults.standard.set(NSStringFromRect(panel), forKey: Self.panelKey) }
    }

    private static func isOnScreen(_ rect: NSRect) -> Bool {
        NSScreen.screens.contains { $0.visibleFrame.insetBy(dx: -1, dy: -1).contains(rect) }
    }

    /// The panel may hang off the screen, as long as enough of its top stays visible to grab
    private static func isReachable(_ rect: NSRect) -> Bool {
        let bar = NSRect(x: rect.minX, y: rect.maxY - 54, width: rect.width, height: 54)
        return NSScreen.screens.contains {
            let visible = $0.visibleFrame.intersection(bar)
            return visible.width >= 100 && visible.height >= 30
        }
    }

    // MARK: Dot

    /// Slides the dot to the closest screen edge and remembers the spot
    func dropDot() {
        dotMoved = true
        let origin = DotPlacement.snapped(frame, in: visibleFrame(around: frame))
        UserDefaults.standard.set(NSStringFromPoint(origin), forKey: Self.dotKey)
        animate(to: NSRect(origin: origin, size: dotSize), duration: 0.18)
    }

    private func visibleFrame(around rect: NSRect) -> NSRect {
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? self.screen ?? NSScreen.main
        return screen?.visibleFrame ?? rect
    }

    func showOnRight(focusEditor: Bool = true) {
        if state.isCollapsed {
            state.isCollapsed = false
        } else {
            repositionIfNeeded()
        }
        orderFrontRegardless()
        if focusEditor {
            makeKey()
            makeFirstResponder(state.editor.textView)
        }
    }

    func repositionIfNeeded() {
        if state.isCollapsed {
            if !Self.isOnScreen(frame) {
                let origin = DotPlacement.snapped(frame, in: visibleFrame(around: frame))
                setFrameOrigin(origin)
            }
        } else {
            placePanelIfNeeded()
        }
    }

    private func placePanelIfNeeded() {
        let screens = NSScreen.screens
        let mouse = NSEvent.mouseLocation
        guard let screen = screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        if !hasPlacedPanel {
            placeOnRight(in: screen.visibleFrame, size: NSSize(width: frame.width, height: screen.visibleFrame.height))
            hasPlacedPanel = true
        } else if !Self.isReachable(frame) {
            placeOnRight(in: screen.visibleFrame, size: frame.size)
        }
    }

    private func placeOnRight(in available: NSRect, size: NSSize) {
        let width = min(size.width, available.width)
        let height = min(size.height, available.height)
        setFrame(NSRect(x: available.maxX - width, y: available.maxY - height,
                        width: width, height: height), display: true)
    }

    private func setCollapsed(_ collapsed: Bool, animated: Bool = true) {
        if collapsed {
            state.editor.finishDictation()
            expandedFrame = frame
            dotMoved = false
            saveFrame()
            var target = NSRect(x: frame.maxX - dotSize.width - 8,
                                y: frame.maxY - dotSize.height - 8,
                                width: dotSize.width,
                                height: dotSize.height)
            if let saved = UserDefaults.standard.string(forKey: Self.dotKey) {
                let spot = NSRect(origin: NSPointFromString(saved), size: dotSize)
                target.origin = Self.isOnScreen(spot) ? spot.origin
                    : DotPlacement.snapped(spot, in: visibleFrame(around: spot))
            }
            minSize = dotSize
            styleMask = [.nonactivatingPanel, .borderless]
            if animated { animate(to: target) } else { setFrame(target, display: true) }
        } else {
            var target = expandedFrame ?? expandedFrameOnCurrentScreen()
            if dotMoved {
                target = DotPlacement.panel(size: target.size, near: frame, in: visibleFrame(around: frame))
            } else if !Self.isReachable(target) {
                target = expandedFrameOnCurrentScreen()
            }
            styleMask = Self.expandedStyle
            minSize = Self.smallestPanel
            animate(to: target)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.makeFirstResponder(self.state.editor.textView)
                self.state.editor.resizeDividers()
            }
        }
    }

    private func expandedFrameOnCurrentScreen() -> NSRect {
        let screen = self.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return NSRect(x: 0, y: 0, width: 380, height: 700) }
        return NSRect(x: visible.maxX - 380, y: visible.minY, width: 380, height: visible.height)
    }

    private func animate(to target: NSRect, duration: TimeInterval = 0.26) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().setFrame(target, display: true)
        } completionHandler: { [weak self] in
            self?.invalidateShadow()        // follow the new outline
        }
    }
}
