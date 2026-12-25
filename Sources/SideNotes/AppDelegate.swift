import AppKit
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let state = AppState()
    var panel: SidePanel!
    var statusItem: NSStatusItem!
    private var hotKeys: [HotKey] = []
    private let statusMenu = NSMenu()
    private var autoSyncItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = SidePanel(state: state)
        state.hide = { [weak self] in self?.hidePanel() }

        installEditMenu()

        // Menu bar icon
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "SideNotes")
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked(_:))
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.button?.toolTip = "Open SideNotes (⌥⌘N). Right-click for more actions."
        let menu = statusMenu
        add(menu, "Open Notes", #selector(showPanel))
        let dictate = add(menu, "Dictate a Note", #selector(dictate))
        dictate.keyEquivalent = "n"
        dictate.keyEquivalentModifierMask = [.option, .command, .shift]
        menu.addItem(.separator())
        add(menu, "Sync to Apple Notes Now", #selector(syncNow))
        autoSyncItem = add(menu, "Sync Automatically", #selector(toggleAutoSync))
        menu.delegate = self
        add(menu, "Email All Notes…", #selector(emailNotes))
        add(menu, "Back Up Now", #selector(backup))
        add(menu, "Show Backups in Finder", #selector(showBackups))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit SideNotes", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // Global shortcut: Option + Command + N
        hotKeys.append(HotKey(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(optionKey | cmdKey)) { [weak self] in
            self?.toggle()
        })
        // Add Shift to dictate from anywhere
        hotKeys.append(HotKey(keyCode: UInt32(kVK_ANSI_N),
                              modifiers: UInt32(optionKey | cmdKey | shiftKey)) { [weak self] in
            self?.dictate()
        })

        panel.restore()
        state.autoBackupIfDue()
        if state.autoSync { state.appleNotes.schedule() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPanel()
        return false
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        panel?.repositionIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.editor.finishDictation()
        panel.saveFrame()
        state.saveAndWait()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        autoSyncItem?.state = state.autoSync ? .on : .off
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    /// Menu-bar apps have no Edit menu, so ⌘C / ⌘V / ⌘Z wouldn't work in text fields without this.
    private func installEditMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let find = edit.addItem(withTitle: "Find", action: #selector(focusSearch), keyEquivalent: "f")
        find.target = self
        edit.addItem(.separator())
        add(edit, "Start or Stop Note Dictation", #selector(dictate))
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
        } else {
            showPanel()
        }
    }

    @objc private func showPanel() { panel?.showOnRight() }

    @objc private func dictate() {
        if !state.editor.dictation.isActive { showPanel() }
        state.editor.toggleDictation()
    }

    private func hidePanel() {
        state.editor.finishDictation()
        panel.orderOut(nil)
    }

    @objc func toggle() {
        if panel.isVisible && panel.isOnActiveSpace && panel.occlusionState.contains(.visible) && !state.isCollapsed {
            hidePanel()
        } else {
            showPanel()
        }
    }
    @objc func focusSearch() { NotificationCenter.default.post(name: .focusSearch, object: nil) }
    @objc func syncNow() { showPanel(); state.appleNotes.sync(manual: true) }
    @objc func toggleAutoSync() { state.autoSync.toggle() }
    @objc func emailNotes() { state.emailAllNotes() }
    @objc func backup() { showPanel(); state.backupNow() }
    @objc func showBackups() { state.showBackups() }
}
