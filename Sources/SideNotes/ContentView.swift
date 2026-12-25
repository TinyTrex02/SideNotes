import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @FocusState private var searchFocused: Bool
    @FocusState private var titleFocused: Bool
    @State private var browser: NoteBrowserMode?

    static let cornerRadius: CGFloat = 24

    private var searching: Bool { !state.query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        Group {
            if state.isCollapsed {
                CollapsedDotView()
            } else {
                expandedPanel
            }
        }
        .animation(.snappy(duration: 0.28), value: state.isCollapsed)
        .preferredColorScheme(state.appearanceMode == .dark ? .dark : nil)
        .sheet(item: $browser) { mode in
            NoteBrowserView(mode: mode)
                .environmentObject(state)
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in searchFocused = true }
    }

    private var expandedPanel: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        return VStack(spacing: 0) {
            toolbar
            searchField
            formatBar
            ZStack {
                VStack(spacing: 0) {
                    titleField
                    RichEditor(controller: state.editor, noteID: state.selectedID)
                }
                if searching { results }
            }
            .padding(.horizontal, 10)       // a strip down each side to grab
            footer
        }
        .background(WindowDragArea())
        .background {
            if state.appearanceMode == .dark {
                Color.black
            } else {
                Rectangle().fill(.regularMaterial)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5).allowsHitTesting(false))
    }

    // MARK: Toolbar
    private var toolbar: some View {
        HStack(spacing: 10) {
            WindowButtons(close: { state.hide() }, collapse: { state.isCollapsed = true })
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                notesMenu
                toolbarButton(state.appearanceMode.icon, state.appearanceMode == .grey
                              ? "Switch to matte-black dark mode" : "Switch to translucent grey mode") {
                    state.appearanceMode = state.appearanceMode == .grey ? .dark : .grey
                }
                toolbarButton(state.pinned ? "pin.fill" : "pin.slash",
                              state.pinned ? "Unpin SideNotes" : "Pin SideNotes above other windows") {
                    state.pinned.toggle()
                }
                toolbarButton("circle.dotted.circle", "Shrink to the floating dot") { state.isCollapsed = true }
            }
            .controlGroup()
            toolbarButton("square.and.pencil", "New note") { state.newNote() }
                .controlGroup()
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .frame(height: 54)
    }

    private func toolbarButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
        }
        .buttonStyle(ToolButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    private var notesMenu: some View {
        Menu {
            Button {
                browser = .all
            } label: {
                Label("View All", systemImage: "square.grid.2x2")
            }
            Divider()
            ForEach(state.notes) { n in
                Button(n.title.isEmpty ? "Untitled" : n.title) { state.selectedID = n.id }
            }
            Divider()
            Button {
                browser = .deleted
            } label: {
                Label("Recently Deleted", systemImage: "trash")
            }
        } label: {
            Image(systemName: "list.bullet")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(ToolButtonStyle())
        .fixedSize()
        .help("All notes")
        .accessibilityLabel("All notes")
    }

    private var titleField: some View {
        TextField("Title", text: titleBinding)
            .textFieldStyle(.plain)
            .font(.system(size: 22, weight: .bold))
            .focused($titleFocused)
            .onSubmit { state.editor.focus() }
            .padding(.horizontal, 13)       // lines up with the text below
            .padding(.top, 2)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search all notes (⌘F)", text: $state.query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit {
                    if let first = state.searchResults.first { state.openFromSearch(first.id) }
                }
                .onExitCommand { closeSearch() }
            if !state.query.isEmpty {
                Button { closeSearch() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear search")
            }
        }
        .controlGroup()
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func closeSearch() {
        state.query = ""
        state.editor.focus()
    }

    // MARK: Formatting bar
    private var formatBar: some View {
        VStack(spacing: 5) {
            ViewThatFits(in: .horizontal) {
                formatControls(showSizeTitle: true)
                formatControls(showSizeTitle: false)
            }
            .controlGroup()
            .popover(item: $state.linkTarget, arrowEdge: .bottom) { target in
                LinkEditor(target: target,
                           save: { state.editor.setLink($0, on: target) },
                           remove: { state.editor.setLink(nil, on: target) })
            }
            if let width = state.selectedImageWidth {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.left.and.right")
                        .foregroundStyle(.secondary)
                    Slider(value: Binding(get: { width }, set: { state.editor.resizeSelectedImages(to: $0) }),
                           in: 40...max(80, state.maxImageWidth))
                        .help("Image size")
                    Button("Fit") { state.editor.resizeSelectedImages(to: state.maxImageWidth) }
                        .help("Fit image to panel width")
                }
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    /// One bar as wide as the search field: text size, text style, then things to insert
    private func formatControls(showSizeTitle: Bool) -> some View {
        HStack(spacing: 1) {
            Menu {
                ForEach(TextSize.allCases) { size in
                    Button {
                        state.editor.applySize(size)
                        state.editor.focus()
                    } label: {
                        if state.activeTextSize == size { Image(systemName: "checkmark") }
                        Text(size.title)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(showSizeTitle ? state.activeTextSize.title : "Aa")
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
                }
                .padding(.horizontal, 5)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(ToolButtonStyle())
            .fixedSize()
            .help("Text size: \(state.activeTextSize.title)")
            .accessibilityLabel("Text size")
            .accessibilityValue(state.activeTextSize.title)

            toolbarDivider

            fmt(.bold, "bold", "Bold (⌘B)")
            fmt(.italic, "italic", "Italic (⌘I)")
            fmt(.underline, "underline", "Underline (⌘U)")
            fmt(.strike, "strikethrough", "Strikethrough (⇧⌘X)")

            toolbarDivider

            insertButton("checklist", "Add a checkbox") { state.editor.insertCheckbox() }
            insertButton("link", "Add or edit a link (⌘K)") { state.editor.editLink() }
            insertButton("photo", "Add an image. You can also paste or drag one in.") { state.editor.insertImagesFromDisk() }
            insertButton("minus", "Add a dividing line") { state.editor.insertDivider() }
        }
    }

    private func fmt(_ format: Format, _ icon: String, _ help: String) -> some View {
        let isOn = state.activeFormats.contains(format)
        return Button {
            state.editor.apply(format)
            state.editor.focus()
        } label: {
            Image(systemName: icon).frame(maxWidth: .infinity)
        }
        .buttonStyle(ToolButtonStyle(isOn: isOn, minWidth: 24))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityValue(isOn ? "On" : "Off")
    }

    private func insertButton(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(maxWidth: .infinity) }
            .buttonStyle(ToolButtonStyle(minWidth: 24))
            .help(help)
            .accessibilityLabel(help)
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.14))
            .frame(width: 1, height: 14)
            .padding(.horizontal, 3)
    }

    // MARK: Search results
    private var results: some View {
        let q = state.query.trimmingCharacters(in: .whitespaces)
        let found = state.searchResults
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if found.isEmpty {
                    Text("No notes match “\(q)”")
                        .foregroundStyle(.secondary)
                        .padding(14)
                }
                ForEach(found) { n in
                    Button { state.openFromSearch(n.id) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(n.title.isEmpty ? "Untitled" : n.title)
                                .font(.headline)
                                .lineLimit(1)
                            Text(snippet(n.plain, q))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
        .background(state.appearanceMode == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func snippet(_ text: String, _ q: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        guard let r = flat.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(flat.prefix(100))
        }
        let start = flat.index(r.lowerBound, offsetBy: -40, limitedBy: flat.startIndex) ?? flat.startIndex
        let end = flat.index(r.upperBound, offsetBy: 60, limitedBy: flat.endIndex) ?? flat.endIndex
        let middle = String(flat[start..<end])
        return (start > flat.startIndex ? "…" : "") + middle + (end < flat.endIndex ? "…" : "")
    }

    // MARK: Footer
    private var footer: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let message = state.status {
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if state.dictation != .idle {
                DictationBar(meter: state.editor.dictation.meter, phase: state.dictation,
                             cancel: { state.editor.dictation.cancel() },
                             stop: { state.editor.dictation.stop() })
            } else {
                ViewThatFits(in: .horizontal) {
                    footerRow(showCounts: true, opacityWidth: 70)
                    footerRow(showCounts: false, opacityWidth: 48)
                }
            }
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }

    private func footerRow(showCounts: Bool, opacityWidth: CGFloat) -> some View {
        let counts = state.currentCounts
        return HStack(spacing: 8) {
            Button { state.editor.toggleDictation() } label: { Image(systemName: "mic") }
                .buttonStyle(ToolButtonStyle())
            .accessibilityLabel("Dictate into note")
            .help("Dictate into note (⇧⌥⌘N from anywhere)")

            shareMenu

            Button { state.deleteCurrent() } label: { Image(systemName: "trash") }
                .buttonStyle(ToolButtonStyle())
            .help("Move note to Recently Deleted")

            Spacer(minLength: 6)

            if showCounts {
                Text("\(counts.words) words · \(counts.characters) chars")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }

            if state.appearanceMode == .grey {
                Image(systemName: "circle.lefthalf.filled").foregroundStyle(.secondary)
                Slider(value: $state.opacity, in: 0.3...1.0)
                    .controlSize(.small)
                    .frame(width: opacityWidth)
                    .help("Grey mode opacity")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var shareMenu: some View {
        Menu {
            Button("Copy This Note") {
                state.editor.copyCurrentNote()
                state.flash("Copied")
            }
            Divider()
            Button("Sync to Apple Notes Now") { state.appleNotes.sync(manual: true) }
            Toggle("Sync Automatically", isOn: $state.autoSync)
            Button("Email All Notes…") { state.emailAllNotes() }
            Divider()
            Button("Back Up Now") { state.backupNow() }
            Button("Show Backups in Finder") { state.showBackups() }
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(ToolButtonStyle())
        .fixedSize()
        .help("Share and back up")
        .accessibilityLabel("Share and back up")
    }

    // MARK: Helpers
    private var titleBinding: Binding<String> {
        Binding(
            get: { state.index.map { state.notes[$0].title } ?? "" },
            set: { state.rename($0) }
        )
    }
}

private enum NoteBrowserMode: String, Identifiable {
    case all
    case deleted

    var id: String { rawValue }
}

private struct NoteBrowserView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let mode: NoteBrowserMode

    private let columns = [GridItem(.adaptive(minimum: 155, maximum: 205), spacing: 16)]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(mode == .all ? "All Notes" : "Recently Deleted")
                    .font(.title2.bold())
                Spacer()
                if mode == .deleted && !state.deletedNotes.isEmpty {
                    Text("\(state.deletedNotes.count) item\(state.deletedNotes.count == 1 ? "" : "s")")
                        .foregroundStyle(.secondary)
                }
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .font(.title3)
                    .help("Close")
            }
            .padding(18)

            Divider()

            ScrollView {
                if mode == .deleted && state.deletedNotes.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "trash").font(.system(size: 32))
                        Text("Recently Deleted is empty").font(.headline)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        if mode == .all {
                            ForEach(state.notes) { note in allNoteCard(note) }
                        } else {
                            ForEach(state.deletedNotes) { item in deletedNoteCard(item) }
                        }
                    }
                    .padding(18)
                }
            }
        }
        .frame(minWidth: 560, idealWidth: 700, minHeight: 390, idealHeight: 500)
        .background(state.appearanceMode == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(state.appearanceMode == .dark ? .dark : nil)
    }

    private func allNoteCard(_ note: Note) -> some View {
        Button {
            state.selectedID = note.id
            dismiss()
            DispatchQueue.main.async { state.editor.focus() }
        } label: {
            noteCard(note)
        }
        .buttonStyle(.plain)
        .help("Open \(displayTitle(note))")
    }

    private func deletedNoteCard(_ item: DeletedNote) -> some View {
        VStack(spacing: 8) {
            noteCard(item.note)
            HStack {
                Button("Restore") {
                    state.restoreDeleted(item.id)
                    dismiss()
                }
                Spacer()
                Button(role: .destructive) {
                    state.permanentlyDelete(item.id)
                } label: {
                    Image(systemName: "trash.slash")
                }
                .help("Delete permanently")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 4)
        }
    }

    private func noteCard(_ note: Note) -> some View {
        VStack(spacing: 0) {
            Text(preview(note))
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(12)

            Rectangle().fill(Color.white.opacity(0.3)).frame(height: 1)

            Text(displayTitle(note))
                .font(.headline)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
        }
        .frame(height: 160)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(state.appearanceMode == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.065))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(state.appearanceMode == .dark ? 0.22 : 0.45), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func displayTitle(_ note: Note) -> String {
        note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : note.title
    }

    private func preview(_ note: Note) -> String {
        let text = note.plain.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "No text" : text
    }
}

private struct DictationBar: View {
    @ObservedObject var meter: DictationMeter
    let phase: DictationPhase
    let cancel: () -> Void
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: cancel) {
                Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
            }
            .help("Discard dictation (Esc)")
            .accessibilityLabel("Discard dictation")

            if phase == .listening {
                HStack(spacing: 2) {
                    ForEach(meter.levels.indices, id: \.self) { i in
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(maxWidth: 3)
                            .frame(height: 3 + 17 * CGFloat(meter.levels[i]))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 20)
                .animation(.linear(duration: 0.08), value: meter.levels)
                .accessibilityHidden(true)

                if let start = meter.startedAt {
                    Text(start, style: .timer)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            } else {
                ProgressView().controlSize(.small)
                Text(phase == .finishing ? "Finishing…" : "Getting ready…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button(action: stop) {
                Image(systemName: "stop.circle.fill").font(.title2).foregroundStyle(.red)
            }
            .disabled(phase == .finishing)
            .help("Stop and keep the text (Return)")
            .accessibilityLabel("Stop dictation and keep the text")
        }
        .frame(height: 22)
    }
}

private struct CollapsedDotView: View {
    @EnvironmentObject var state: AppState
    @State private var hovering = false
    @State private var lifted = false

    private var active: Bool { hovering || lifted }

    var body: some View {
        ZStack {
            Group {
                if state.appearanceMode == .dark {
                    Circle().fill(Color.black)
                } else {
                    Circle().fill(.regularMaterial)
                }
            }
            .shadow(color: .black.opacity(lifted ? 0.4 : 0.22), radius: lifted ? 5 : 8, y: 3)
            Circle()
                .stroke(Color.accentColor.opacity(active ? 0.9 : 0.55), lineWidth: 2)
                .padding(4)
            Circle()
                .fill(Color.accentColor)
                .frame(width: active ? 13 : 10, height: active ? 13 : 10)
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Color.accentColor.opacity(0.72))
                    .frame(width: 4, height: 4)
                    .offset(y: -15)
                    .rotationEffect(.degrees(Double(index) * 120 + (active ? 60 : 0)))
            }
        }
        .padding(3)
        .scaleEffect(lifted ? 1.12 : hovering ? 1.06 : 1)
        .animation(.spring(response: 0.28, dampingFraction: 0.68), value: hovering)
        .animation(.spring(response: 0.28, dampingFraction: 0.68), value: lifted)
        .padding(3)
        .overlay(DotHandle(hovering: $hovering, lifted: $lifted) { state.isCollapsed = false })
    }
}
