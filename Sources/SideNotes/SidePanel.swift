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

    // Esc hides the panel
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }

    func showOnRight(focusEditor: Bool = true) {
        if !hasPlacedPanel {
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                let width = min(frame.width, visible.width)
                setFrame(NSRect(x: visible.maxX - width, y: visible.minY,
                                width: width, height: visible.height), display: true)
                hasPlacedPanel = true
            }
        }

        orderFrontRegardless()
        if focusEditor {
            makeKey()
            if !state.isCollapsed { makeFirstResponder(state.editor.textView) }
        }
    }

    private func setCollapsed(_ collapsed: Bool) {
        if collapsed {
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
            let target = expandedFrame ?? expandedFrameOnCurrentScreen()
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
