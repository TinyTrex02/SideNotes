import Foundation

/// Keeps each note in its own file, so an edit rewrites one note and not the whole library.
///
///     SideNotes/index.json              note order
///     SideNotes/notes/<uuid>.json       one note
///     SideNotes/recently-deleted.json   deleted notes
final class NoteStorage {
    struct Changes {
        var notes: [Note] = []
        var order: [UUID] = []
        var deleted: [DeletedNote]?     // nil = unchanged
        var removed: Set<UUID> = []     // files to delete once everything else is safe
    }

    struct Contents {
        var notes: [Note] = []
        var deleted: [DeletedNote] = []
        var needsMigration = false
        var unreadable = 0
    }

    let dir: URL
    private let notesDir: URL
    private let indexURL: URL
    private let deletedURL: URL
    private let legacyURL: URL
    private let queue = DispatchQueue(label: "SideNotes.storage", qos: .utility)

    init(dir: URL) {
        self.dir = dir
        notesDir = dir.appendingPathComponent("notes", isDirectory: true)
        indexURL = dir.appendingPathComponent("index.json")
        deletedURL = dir.appendingPathComponent("recently-deleted.json")
        legacyURL = dir.appendingPathComponent("notes.json")
        try? FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
    }

    private func file(_ id: UUID) -> URL { notesDir.appendingPathComponent("\(id.uuidString).json") }

    // MARK: Loading

    func load() -> Contents {
        let fm = FileManager.default
        var out = Contents()
        if fm.fileExists(atPath: deletedURL.path) {
            if let data = try? Data(contentsOf: deletedURL),
               let saved = try? JSONDecoder().decode([DeletedNote].self, from: data) {
                out.deleted = saved
            } else {
                preserve(deletedURL)
                out.unreadable += 1
            }
        }

        // The index is written last, so without one any migration is unfinished and starts over.
        if !fm.fileExists(atPath: indexURL.path), fm.fileExists(atPath: legacyURL.path) {
            if let data = try? Data(contentsOf: legacyURL),
               let saved = try? JSONDecoder().decode([Note].self, from: data) {
                out.notes = saved
                out.needsMigration = true
            } else {
                preserve(legacyURL)
                out.unreadable += 1
            }
            return out
        }

        let order = (try? Data(contentsOf: indexURL))
            .flatMap { try? JSONDecoder().decode([UUID].self, from: $0) } ?? []
        let deletedIDs = Set(out.deleted.map(\.id))
        var found: [UUID: Note] = [:]
        let files = (try? fm.contentsOfDirectory(at: notesDir, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url), let note = try? JSONDecoder().decode(Note.self, from: data) {
                if !deletedIDs.contains(note.id) { found[note.id] = note }
            } else {
                out.unreadable += 1     // left in place, never overwritten
            }
        }
        for id in order { if let note = found.removeValue(forKey: id) { out.notes.append(note) } }
        // Files missing from the index come from a save that was interrupted. Keep them.
        out.notes.insert(contentsOf: found.values.sorted { $0.updatedAt > $1.updatedAt }, at: 0)
        return out
    }

    /// Never silently overwrite a file we couldn't read
    private func preserve(_ url: URL) {
        let name = url.deletingPathExtension().lastPathComponent
        let copy = dir.appendingPathComponent("\(name)-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.copyItem(at: url, to: copy)
    }

    // MARK: Saving

    /// Writes in the background. The completion runs on the main queue.
    func write(_ changes: Changes, completion: @escaping (Error?) -> Void) {
        queue.async { [self] in
            var failure: Error?
            do { try apply(changes) } catch { failure = error }
            DispatchQueue.main.async { completion(failure) }
        }
    }

    /// Waits for queued writes, for use when quitting
    func flush() { queue.sync {} }

    /// The order matters: a crash at any point must leave every note in at least one file.
    private func apply(_ c: Changes) throws {
        let encoder = JSONEncoder()
        for note in c.notes { try encoder.encode(note).write(to: file(note.id), options: .atomic) }
        if let deleted = c.deleted { try encoder.encode(deleted).write(to: deletedURL, options: .atomic) }
        try encoder.encode(c.order).write(to: indexURL, options: .atomic)
        for id in c.removed { try? FileManager.default.removeItem(at: file(id)) }
        retireLegacyFile()
    }

    private func retireLegacyFile() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacyURL.path) else { return }
        let kept = dir.appendingPathComponent("notes-before-split.json")
        if !fm.fileExists(atPath: kept.path) { try? fm.moveItem(at: legacyURL, to: kept) }
    }
}
