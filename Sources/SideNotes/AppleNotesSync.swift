import AppKit
import CryptoKit

/// Copies notes into a "SideNotes" folder in Apple Notes.
///
/// One-way, and careful about it: only notes that changed are sent, nothing outside the folder is
/// touched, and a note that was edited in Apple Notes is never overwritten or deleted.
final class AppleNotesSync {
    struct Item {
        let id: UUID
        let text: String        // title + plain body
        let html: String
        let updatedAt: Date
    }

    struct Link: Codable {
        var remoteID: String
        var updatedAt: Date?            // version last sent
        var signatures: [String]        // what the Apple Notes copy looks like when nobody edited it
        var deleted = false
    }

    struct Summary: Equatable {
        var sent = 0
        var keptEdits = 0
    }

    struct Failure: Error { let message: String }

    private weak var state: AppState?
    private let mapURL: URL
    private let lock = NSLock()
    private var links: [UUID: Link]
    private let queue = DispatchQueue(label: "SideNotes.appleNotes", qos: .utility)
    private var timer: DispatchWorkItem?
    private var running = false
    private var paused = false      // after a failure, wait for a manual sync

    init(state: AppState) {
        self.state = state
        mapURL = state.dir.appendingPathComponent("apple-notes-sync.json")
        links = Self.loadLinks(mapURL)
    }

    // MARK: Scheduling

    func schedule(after delay: TimeInterval = 20) {
        guard !paused else { return }
        timer?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sync(manual: false) }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func setDeleted(_ id: UUID, _ deleted: Bool) {
        update { $0[id]?.deleted = deleted }
    }

    func sync(manual: Bool) {
        guard let state else { return }
        guard !running else {
            if manual { state.flash("Already syncing…") } else { schedule() }
            return
        }
        timer?.cancel()
        if manual {
            paused = false
            state.saveNow()
        }
        let known = snapshot()
        let items = state.notes.filter { note in
            if let sent = known[note.id]?.updatedAt { return sent != note.updatedAt }
            return !note.isBlank
        }.map { note -> Item in
            let title = note.title.isEmpty ? "Untitled" : note.title
            let html = "<h1>\(Exporter.escape(title))</h1>" + Exporter.bodyHTML(state.document(for: note.id))
            return Item(id: note.id, text: title + note.plain, html: Exporter.asciiHTML(html), updatedAt: note.updatedAt)
        }
        guard !items.isEmpty || known.values.contains(where: \.deleted) else {
            if manual { finish(.success(Summary()), manual: true) }
            return
        }

        running = true
        if manual { state.flash("Syncing to Apple Notes…") }
        Self.openNotesQuietly()
        queue.async { [self] in
            let result = Result { try perform(items, run: Self.runScript) }
            DispatchQueue.main.async {
                self.running = false
                self.finish(result, manual: manual)
            }
        }
    }

    private func finish(_ result: Result<Summary, Error>, manual: Bool) {
        guard let state else { return }
        switch result {
        case .success(let summary):
            if manual && !state.autoSync && UserDefaults.standard.object(forKey: "autoSync") == nil {
                state.autoSync = true
            }
            if summary.keptEdits > 0 {
                state.flash("Kept your Apple Notes edits. The new version is a separate note.")
            } else if manual {
                state.flash(summary.sent == 0 ? "Apple Notes is up to date"
                            : "Sent \(summary.sent) note\(summary.sent == 1 ? "" : "s") to Apple Notes")
            }
        case .failure(let error):
            paused = true
            let message = (error as? Failure)?.message ?? error.localizedDescription
            state.flash(message.contains("-1743")
                        ? "Allow SideNotes under Privacy & Security › Automation"
                        : "Apple Notes sync stopped: \(message.prefix(80))")
        }
    }

    // MARK: Syncing

    /// Runs off the main thread. `run` executes the AppleScript and is replaced in tests.
    func perform(_ items: [Item], run: ([String]) throws -> String) throws -> Summary {
        var summary = Summary()
        var remote: [String: String] = [:]
        for record in try run(["list"]).components(separatedBy: "\u{1E}") {
            let parts = record.components(separatedBy: "\u{1F}")
            guard parts.count == 2 else { continue }
            remote[parts[0].trimmingCharacters(in: .whitespacesAndNewlines)] = Self.signature(parts[1])
        }

        for item in items {
            let link = snapshot()[item.id]
            var target = ""
            if let link, let current = remote[link.remoteID] {
                if link.signatures.contains(current) { target = link.remoteID } else { summary.keptEdits += 1 }
            } else if link == nil {
                // Sent by an older version of SideNotes: reuse an identical copy instead of duplicating it
                let taken = Set(snapshot().values.map(\.remoteID))
                let wanted = Self.signature(item.text)
                target = remote.first { $0.value == wanted && !taken.contains($0.key) }?.key ?? ""
            }

            let file = FileManager.default.temporaryDirectory.appendingPathComponent("sidenotes-\(UUID().uuidString).html")
            defer { try? FileManager.default.removeItem(at: file) }
            try item.html.write(to: file, atomically: true, encoding: .ascii)
            let reply = try run(["write", target, file.path]).components(separatedBy: "\u{1F}")
            guard reply.count == 2, !reply[0].isEmpty else { throw Failure(message: "Unexpected reply from Apple Notes") }
            // Saved after every note, so an interrupted sync never sends the same note twice
            update {
                $0[item.id] = Link(remoteID: reply[0], updatedAt: item.updatedAt,
                                   signatures: [Self.signature(reply[1]), Self.signature(item.text)],
                                   deleted: $0[item.id]?.deleted ?? false)
            }
            summary.sent += 1
        }

        for (id, link) in snapshot() where link.deleted {
            if let current = remote[link.remoteID], link.signatures.contains(current) {
                _ = try run(["delete", link.remoteID])
            }
            update { if $0[id]?.deleted == true { $0[id] = nil } }
        }
        return summary
    }

    /// Ignores whitespace and attachment markers, which Apple Notes changes on its own
    static func signature(_ text: String) -> String {
        let kept = text.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && $0 != "\u{FFFC}"
        }
        var s = String.UnicodeScalarView()
        s.append(contentsOf: kept)
        return SHA256.hash(data: Data(String(s).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Links

    private static func loadLinks(_ url: URL) -> [UUID: Link] {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([String: Link].self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: saved.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
    }

    private func snapshot() -> [UUID: Link] {
        lock.lock()
        defer { lock.unlock() }
        return links
    }

    private func update(_ change: (inout [UUID: Link]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        change(&links)
        let out = Dictionary(uniqueKeysWithValues: links.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(out) { try? data.write(to: mapURL, options: .atomic) }
    }

    // MARK: AppleScript

    /// Starts Notes hidden, so an automatic sync doesn't put a window in the way
    private static func openNotesQuietly() {
        let id = "com.apple.Notes"
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    /// Note content is passed as arguments and files, never pasted into the script.
    static let script = """
    on run argv
        set action to item 1 of argv
        set unitMark to character id 31
        set recordMark to character id 30
        if action is "write" then set theBody to read (POSIX file (item 3 of argv))
        tell application "Notes"
            set acc to default account
            if not (exists folder "SideNotes" of acc) then make new folder at acc with properties {name:"SideNotes"}
            set f to folder "SideNotes" of acc
            if action is "list" then
                set out to ""
                repeat with n in (get notes of f)
                    set out to out & (id of n) & unitMark & (plaintext of n) & recordMark
                end repeat
                return out
            else if action is "write" then
                set noteID to item 2 of argv
                if noteID is "" then
                    set n to make new note at f with properties {body:theBody}
                else
                    set n to note id noteID
                    set body of n to theBody
                end if
                return (id of n) & unitMark & (plaintext of n)
            else if action is "delete" then
                delete note id (item 2 of argv)
                return "ok"
            end if
        end tell
    end run
    """

    private static func runScript(_ arguments: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script] + arguments
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        // Drain both pipes together so a long error can't block the output
        var errData = Data()
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) { errData = err.fileHandleForReading.readDataToEndOfFile() }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let message = String(data: errData, encoding: .utf8) ?? ""
            throw Failure(message: message.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return String(data: outData, encoding: .utf8) ?? ""
    }
}

extension Note {
    var isBlank: Bool {
        rtfd == nil && plain.isEmpty && (title.isEmpty || title == "Untitled")
    }
}
