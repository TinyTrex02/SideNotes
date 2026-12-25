import Foundation
import AppKit

struct Note: Identifiable, Codable {
    var id = UUID()
    var title = "Untitled"
    var rtfd: Data? = nil          // rich text + images
    var imageWidths: [Double] = [] // display width of each image, in order
    var plain = ""                 // plain text copy, used for search and email
    var updatedAt = Date()

    init() {}

    enum CodingKeys: String, CodingKey { case id, title, rtfd, imageWidths, plain, updatedAt, body }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        rtfd = try c.decodeIfPresent(Data.self, forKey: .rtfd)
        imageWidths = try c.decodeIfPresent([Double].self, forKey: .imageWidths) ?? []
        if let p = try c.decodeIfPresent(String.self, forKey: .plain) {
            plain = p
        } else {
            // notes saved by the first version only had a plain `body`
            plain = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        }
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(rtfd, forKey: .rtfd)
        try c.encode(imageWidths, forKey: .imageWidths)
        try c.encode(plain, forKey: .plain)
        try c.encode(updatedAt, forKey: .updatedAt)
    }
}

struct DeletedNote: Identifiable, Codable {
    var note: Note
    var deletedAt = Date()

    var id: UUID { note.id }
}

enum AppearanceMode: String, CaseIterable {
    case grey
    case dark

    var title: String { self == .grey ? "Grey mode" : "Dark mode" }
    // The button shows the mode it will switch to.
    var icon: String { self == .grey ? "moon.fill" : "sun.max.fill" }
}

final class AppState: ObservableObject {
    @Published var notes: [Note] = []
    @Published var deletedNotes: [DeletedNote] = []
    @Published var selectedID: UUID? {
        didSet { UserDefaults.standard.set(selectedID?.uuidString, forKey: "selectedNote") }
    }
    /// true = stays on top even when you click elsewhere
    @Published var pinned: Bool { didSet { UserDefaults.standard.set(pinned, forKey: "pinned") } }
    @Published var opacity: Double { didSet { UserDefaults.standard.set(opacity, forKey: "opacity") } }
    @Published var query = ""
    @Published var selectedImageWidth: Double? = nil
    @Published var maxImageWidth: Double = 340
    @Published var dictation: DictationPhase = .idle
    @Published var status: String? = nil
    @Published var activeFormats = Set<Format>()
    @Published var linkTarget: LinkTarget?      // set while the link form is open
    @Published var activeTextSize: TextSize = .medium
    @Published var isCollapsed: Bool { didSet { UserDefaults.standard.set(isCollapsed, forKey: "isCollapsed") } }
    @Published var autoSync: Bool {
        didSet {
            UserDefaults.standard.set(autoSync, forKey: "autoSync")
            if autoSync { appleNotes.schedule(after: 1) }
        }
    }
    @Published var appearanceMode: AppearanceMode {
        didSet { UserDefaults.standard.set(appearanceMode.rawValue, forKey: "appearanceMode") }
    }

    var hide: () -> Void = {}          // set by AppDelegate
    let editor = EditorController()

    private var live: [UUID: NSAttributedString] = [:]
    private var dirty = Set<UUID>()             // body changed, needs encoding
    private var unsaved = Set<UUID>()           // needs writing
    private var removed = Set<UUID>()           // file no longer needed
    private var deletedChanged = false
    private let storage: NoteStorage
    private(set) lazy var appleNotes = AppleNotesSync(state: self)
    private var saveWork: DispatchWorkItem?
    private var statusWork: DispatchWorkItem?

    let dir: URL
    var backupsDir: URL { dir.appendingPathComponent("Backups", isDirectory: true) }

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: ["pinned": true, "opacity": 1.0])
        appearanceMode = AppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "") ?? .grey
        pinned = defaults.bool(forKey: "pinned")
        opacity = min(1, max(0.3, defaults.double(forKey: "opacity")))
        isCollapsed = defaults.bool(forKey: "isCollapsed")
        autoSync = defaults.bool(forKey: "autoSync")

        // SIDENOTES_DATA_DIR lets a development build run without touching real notes
        if let custom = ProcessInfo.processInfo.environment["SIDENOTES_DATA_DIR"], !custom.isEmpty {
            dir = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SideNotes", isDirectory: true)
        }
        storage = NoteStorage(dir: dir)

        let saved = storage.load()
        notes = saved.notes
        deletedNotes = saved.deleted
        if saved.needsMigration { unsaved = Set(notes.map(\.id)) }
        if notes.isEmpty { insertBlankNote() }
        let last = defaults.string(forKey: "selectedNote").flatMap(UUID.init(uuidString:))
        selectedID = notes.first { $0.id == last }?.id ?? notes.first?.id
        editor.state = self
        if saved.needsMigration { saveNow() }
        if saved.unreadable > 0 { flash("Some notes couldn’t be read. Their files were kept.") }
    }

    private func insertBlankNote() {
        let n = Note()
        notes.insert(n, at: 0)
        unsaved.insert(n.id)
    }

    var index: Int? { notes.firstIndex { $0.id == selectedID } }

    var currentCounts: (words: Int, characters: Int) {
        guard let i = index else { return (0, 0) }
        let text = notes[i].plain
        var words = 0
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { _, _, _, _ in
            words += 1
        }
        return (words, text.count)
    }

    // MARK: Documents

    func document(for id: UUID) -> NSAttributedString {
        if let d = live[id] { return d }
        guard let n = notes.first(where: { $0.id == id }) else { return NSAttributedString() }
        let d = NoteCodec.decode(n)
        live[id] = d
        return d
    }

    func bodyChanged(_ id: UUID, _ doc: NSAttributedString) {
        live[id] = doc
        dirty.insert(id)
        if let i = notes.firstIndex(where: { $0.id == id }) {
            notes[i].plain = doc.string.replacingOccurrences(of: "\u{FFFC}", with: "")
            notes[i].updatedAt = Date()
        }
        scheduleSave()
    }

    func rename(_ title: String) {
        // The title field also reports unchanged text, for example when it gets focus
        guard let i = index, notes[i].title != title else { return }
        notes[i].title = title
        notes[i].updatedAt = Date()
        unsaved.insert(notes[i].id)
        scheduleSave()
    }

    func newNote() {
        insertBlankNote()
        selectedID = notes[0].id
        scheduleSave()
        DispatchQueue.main.async { self.editor.focus() }
    }

    func deleteCurrent() {
        editor.finishDictation()
        guard let i = index else { return }
        let id = notes[i].id
        if let doc = live[id] {
            let (data, widths) = NoteCodec.encode(doc)
            notes[i].rtfd = data
            notes[i].imageWidths = widths
            dirty.remove(id)
        }
        deletedNotes.insert(DeletedNote(note: notes[i]), at: 0)
        notes.remove(at: i)
        live[id] = nil
        dirty.remove(id)
        unsaved.remove(id)
        removed.insert(id)
        deletedChanged = true
        appleNotes.setDeleted(id, true)
        if notes.isEmpty { insertBlankNote() }
        selectedID = notes.first?.id
        scheduleSave()
    }

    func restoreDeleted(_ id: UUID) {
        guard let i = deletedNotes.firstIndex(where: { $0.id == id }) else { return }
        let restored = deletedNotes.remove(at: i).note
        notes.insert(restored, at: 0)
        removed.remove(id)
        unsaved.insert(id)
        deletedChanged = true
        appleNotes.setDeleted(id, false)
        selectedID = restored.id
        scheduleSave()
        DispatchQueue.main.async { self.editor.focus() }
    }

    func permanentlyDelete(_ id: UUID) {
        deletedNotes.removeAll { $0.id == id }
        deletedChanged = true
        scheduleSave()
    }

    // MARK: Saving

    /// Debounced autosave (0.5s after last edit)
    func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        for id in dirty {
            guard let doc = live[id], let i = notes.firstIndex(where: { $0.id == id }) else { continue }
            let (data, widths) = NoteCodec.encode(doc)
            notes[i].rtfd = data
            notes[i].imageWidths = widths
            unsaved.insert(id)
        }
        dirty.removeAll()

        let written = unsaved, gone = removed, deletedWritten = deletedChanged
        unsaved = []
        removed = []
        deletedChanged = false
        let changes = NoteStorage.Changes(notes: notes.filter { written.contains($0.id) },
                                          order: notes.map(\.id),
                                          deleted: deletedWritten ? deletedNotes : nil,
                                          removed: gone)
        storage.write(changes) { [weak self] error in
            guard let self, error != nil else { return }
            // Keep everything marked as unsaved so the next save tries again
            let current = Set(self.notes.map(\.id))
            self.unsaved.formUnion(written.intersection(current))
            self.removed.formUnion(gone.subtracting(current))
            self.deletedChanged = self.deletedChanged || deletedWritten
            self.flash("Couldn’t save. Check your free disk space.")
        }
        if autoSync { appleNotes.schedule() }
        autoBackupIfDue()
    }

    /// Saves and waits for the files to be written
    func saveAndWait() {
        saveNow()
        storage.flush()
    }

    // MARK: Search

    var searchResults: [Note] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return notes.filter { $0.title.localizedStandardContains(q) || $0.plain.localizedStandardContains(q) }
    }

    func openFromSearch(_ id: UUID) {
        let q = query.trimmingCharacters(in: .whitespaces)
        query = ""
        selectedID = id
        DispatchQueue.main.async {
            self.editor.show(id)
            self.editor.highlight(q)
        }
    }

    // MARK: Status line

    func flash(_ message: String) {
        status = message
        statusWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.status = nil }
        statusWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
    }
}
