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
    private let dotSize = NSSize(width: 52, height: 52)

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
        isMovableByWindowBackground = true
        minSize = NSSize(width: 280, height: 300)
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
        let screens = NSScreen.screens
        let mouse = NSEvent.mouseLocation
        guard let screen = screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        if !hasPlacedPanel {
            placeOnRight(in: screen.visibleFrame, size: NSSize(width: frame.width, height: screen.visibleFrame.height))
            hasPlacedPanel = true
        } else if !screens.contains(where: { $0.visibleFrame.contains(frame) }) {
            placeOnRight(in: screen.visibleFrame, size: frame.size)
        }
    }

    private func placeOnRight(in available: NSRect, size: NSSize) {
        let width = min(size.width, available.width)
        let height = min(size.height, available.height)
        setFrame(NSRect(x: available.maxX - width, y: available.maxY - height,
                        width: width, height: height), display: true)
    }

    private func setCollapsed(_ collapsed: Bool) {
        if collapsed {
            state.editor.finishDictation()
            expandedFrame = frame
            let target = NSRect(x: frame.maxX - dotSize.width - 8,
                                y: frame.maxY - dotSize.height - 8,
                                width: dotSize.width,
                                height: dotSize.height)
            minSize = dotSize
            styleMask = [.nonactivatingPanel, .borderless]
            isMovableByWindowBackground = true
            animate(to: target)
        } else {
            let target = expandedFrame.flatMap { saved in
                NSScreen.screens.contains(where: { $0.visibleFrame.contains(saved) }) ? saved : nil
            } ?? expandedFrameOnCurrentScreen()
            styleMask = Self.expandedStyle
            minSize = NSSize(width: 280, height: 300)
            isMovableByWindowBackground = true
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

    private func animate(to target: NSRect) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.26
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().setFrame(target, display: true)
        }
    }
}
