import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let focusSearch = Notification.Name("SideNotesFocusSearch")
}

extension NSAttributedString.Key {
    /// Marks images that have already been sized/compressed
    static let snImageDone = NSAttributedString.Key("SideNotesImageDone")
}

enum Format: Hashable { case bold, italic, underline, strike }

enum TextSize: CGFloat, CaseIterable, Identifiable {
    case normal = 12
    case medium = 14
    case large = 18

    var id: Self { self }

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    static func closest(to points: CGFloat) -> TextSize {
        allCases.min { abs($0.rawValue - points) < abs($1.rawValue - points) } ?? .medium
    }
}

// MARK: - Text style

enum TextStyle {
    static let baseSize = TextSize.medium.rawValue
    static var baseFont: NSFont { .systemFont(ofSize: baseSize) }
    static var defaultAttributes: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: NSColor.textColor]
    }

    static func font(_ f: NSFont, _ trait: NSFontDescriptor.SymbolicTraits, _ on: Bool) -> NSFont {
        var t = f.fontDescriptor.symbolicTraits
        if on { t.insert(trait) } else { t.remove(trait) }
        return NSFont(descriptor: f.fontDescriptor.withSymbolicTraits(t), size: f.pointSize) ?? f
    }

    static func has(_ f: Format, _ attrs: [NSAttributedString.Key: Any]) -> Bool {
        switch f {
        case .bold: return (attrs[.font] as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) ?? false
        case .italic: return (attrs[.font] as? NSFont)?.fontDescriptor.symbolicTraits.contains(.italic) ?? false
        case .underline: return ((attrs[.underlineStyle] as? Int) ?? 0) != 0
        case .strike: return ((attrs[.strikethroughStyle] as? Int) ?? 0) != 0
        }
    }

    /// Keeps only what SideNotes supports: bold, italic, underline, strikethrough, links, images.
    /// Everything else (fonts, sizes, colours from web pages) is reset to the note style.
    static func sanitize(_ s: NSAttributedString) -> NSMutableAttributedString {
        let out = NSMutableAttributedString(string: s.string, attributes: defaultAttributes)
        s.enumerateAttributes(in: NSRange(location: 0, length: s.length)) { attrs, r, _ in
            if let f = attrs[.font] as? NSFont {
                let t = f.fontDescriptor.symbolicTraits
                var nf = NSFont.systemFont(ofSize: TextSize.closest(to: f.pointSize).rawValue)
                if t.contains(.bold) { nf = font(nf, .bold, true) }
                if t.contains(.italic) { nf = font(nf, .italic, true) }
                out.addAttribute(.font, value: nf, range: r)
            }
            if has(.underline, attrs) { out.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r) }
            if has(.strike, attrs) { out.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r) }
            if let l = attrs[.link], !SmartLink.isAccidental(l) { out.addAttribute(.link, value: l, range: r) }
            if let a = attrs[.attachment] { out.addAttribute(.attachment, value: a, range: r) }
        }
        return out
    }
}

// MARK: - Dividers and smart links

enum DividerUtil {
    private static let filename = "sidenotes-horizontal-divider.sndivider"

    static func isDivider(_ attachment: NSTextAttachment) -> Bool {
        let name = attachment.fileWrapper?.preferredFilename ?? attachment.fileWrapper?.filename
        return name == filename
    }

    static func make(width: CGFloat) -> NSTextAttachment {
        let wrapper = FileWrapper(regularFileWithContents: Data("SideNotes divider".utf8))
        wrapper.preferredFilename = filename
        let attachment = NSTextAttachment(fileWrapper: wrapper)
        configure(attachment, width: width)
        return attachment
    }

    static func configure(_ attachment: NSTextAttachment, width: CGFloat) {
        let w = max(40, width.rounded())
        let height: CGFloat = 13
        let image = NSImage(size: NSSize(width: w, height: height), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: rect.midY.rounded(), width: rect.width, height: 2),
                         xRadius: 0.5, yRadius: 0.5).fill()
            return true
        }
        attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
        attachment.bounds = NSRect(x: 0, y: -3, width: w, height: height)
    }
}

enum SmartLink {
    /// Only text that is clearly a web address: "https://…" or "www.…".
    /// A dot alone is not enough, or every sentence would end in a link.
    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: { $0.isWhitespace }) else { return nil }
        let lower = trimmed.lowercased()
        let hasScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        guard hasScheme || lower.hasPrefix("www."),
              let url = URL(string: hasScheme ? trimmed : "https://\(trimmed)"), isWebsite(url) else { return nil }
        return url
    }

    /// An address the user typed as a link on purpose, so "example.com" is fine
    static func manualURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isWhitespace }) else { return nil }
        if trimmed.lowercased().hasPrefix("mailto:") { return URL(string: trimmed) }
        if trimmed.contains("://") {
            guard let url = URL(string: trimmed), isWebsite(url) else { return nil }
            return url
        }
        let isEmail = trimmed.contains("@") && !trimmed.contains("/")
        guard let web = URL(string: "https://\(trimmed)"), isWebsite(web) else { return nil }
        return isEmail ? URL(string: "mailto:\(trimmed)") : web
    }

    private static func isWebsite(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host else { return false }
        if host == "localhost" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count > 1 && parts.allSatisfy { !$0.isEmpty }
    }

    /// Links the app used to make by mistake from the last word of a sentence, such as "https://done."
    static func isAccidental(_ link: Any) -> Bool {
        guard let url = (link as? URL) ?? URL(string: "\(link)"), let host = url.host else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased() ?? "") && host.hasSuffix(".")
    }

    static func title(for url: URL) -> String {
        let host = (url.host ?? url.absoluteString).replacingOccurrences(of: "www.", with: "")
        let parts = url.path.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return host }
        let tail = parts.suffix(2).joined(separator: "/").removingPercentEncoding ?? parts.last!
        let compact = tail.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return String("\(host) › \(compact)".prefix(52))
    }
}

/// The text a link will be put on, or an empty range to insert a new one
struct LinkTarget: Identifiable {
    let id = UUID()
    let range: NSRange
    let text: String
    let url: URL?
}

// MARK: - Images

enum ImageUtil {
    static let defaultMax: CGFloat = 340
    private static let cache = NSMapTable<NSTextAttachment, NSImage>.weakToStrongObjects()

    static func image(of a: NSTextAttachment) -> NSImage? {
        if let c = cache.object(forKey: a) { return c }
        var img: NSImage?
        if let fw = a.fileWrapper {
            if fw.isRegularFile, let d = fw.regularFileContents { img = NSImage(data: d) }
        } else if let i = a.image {
            img = i
        } else if let cell = a.attachmentCell as? NSCell {
            img = cell.image
        }
        if let img { cache.setObject(img, forKey: a) }
        return img
    }

    static func width(_ a: NSTextAttachment) -> CGFloat {
        a.attachmentCell?.cellSize().width ?? a.bounds.width
    }

    static func setWidth(_ a: NSTextAttachment, _ w: CGFloat, base: NSImage) {
        guard base.size.width > 0 else { return }
        let width = max(24, w.rounded())
        let size = NSSize(width: width, height: (width * base.size.height / base.size.width).rounded())
        let img = (base.copy() as? NSImage) ?? base
        img.size = size
        a.attachmentCell = NSTextAttachmentCell(imageCell: img)
        a.bounds = NSRect(origin: .zero, size: size)
    }

    static func pixelSize(_ img: NSImage) -> NSSize {
        let px = img.representations
            .map { NSSize(width: $0.pixelsWide, height: $0.pixelsHigh) }
            .filter { $0.width > 0 && $0.height > 0 }
            .max { $0.width < $1.width }
        return px ?? NSSize(width: img.size.width * 2, height: img.size.height * 2)
    }

    static func bitmap(_ img: NSImage, maxPixels: CGFloat) -> NSBitmapImageRep? {
        let px = pixelSize(img)
        guard px.width > 0, px.height > 0 else { return nil }
        let scale = min(1, maxPixels / max(px.width, px.height))
        let tw = max(1, Int(px.width * scale)), th = max(1, Int(px.height * scale))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: tw, pixelsHigh: th,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: tw, height: th)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: tw, height: th), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private static func ext(_ fw: FileWrapper) -> String {
        ((fw.preferredFilename ?? fw.filename ?? "") as NSString).pathExtension.lowercased()
    }

    /// Returns a compact PNG/JPEG file for the image, or nil if the current file is already fine.
    static func storableWrapper(for a: NSTextAttachment, image: NSImage) -> FileWrapper? {
        if let fw = a.fileWrapper, fw.isRegularFile, let d = fw.regularFileContents,
           ["png", "jpg", "jpeg", "gif"].contains(ext(fw)), d.count <= 3_000_000 {
            return nil
        }
        guard let rep = bitmap(image, maxPixels: 2400) else { return nil }
        var data = rep.representation(using: .png, properties: [:])
        var e = "png"
        if data == nil || data!.count > 1_500_000,
           let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) {
            data = jpg
            e = "jpg"
        }
        guard let out = data else { return nil }
        let fw = FileWrapper(regularFileWithContents: out)
        fw.preferredFilename = "image-\(UUID().uuidString.prefix(8)).\(e)"
        return fw
    }

    /// Image bytes + MIME type for HTML export
    static func htmlData(_ a: NSTextAttachment) -> (Data, String)? {
        if let fw = a.fileWrapper, fw.isRegularFile, let d = fw.regularFileContents {
            switch ext(fw) {
            case "png": return (d, "image/png")
            case "jpg", "jpeg": return (d, "image/jpeg")
            case "gif": return (d, "image/gif")
            default: break
            }
        }
        guard let img = image(of: a), let rep = bitmap(img, maxPixels: 2400),
              let d = rep.representation(using: .png, properties: [:]) else { return nil }
        return (d, "image/png")
    }
}

// MARK: - Saving / loading rich text

enum NoteCodec {
    static func attachments(in s: NSAttributedString) -> [(NSTextAttachment, NSRange)] {
        var out: [(NSTextAttachment, NSRange)] = []
        s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length)) { v, r, _ in
            if let a = v as? NSTextAttachment { out.append((a, r)) }
        }
        return out
    }

    static func encode(_ s: NSAttributedString) -> (Data?, [Double]) {
        let widths = attachments(in: s)
            .filter { !DividerUtil.isDivider($0.0) }
            .map { Double(ImageUtil.width($0.0)) }
        let data = s.rtfd(from: NSRange(location: 0, length: s.length),
                          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        return (data, widths)
    }

    static func decode(_ n: Note) -> NSAttributedString {
        var raw = NSAttributedString(string: n.plain)
        if let d = n.rtfd, let s = NSAttributedString(rtfd: d, documentAttributes: nil) { raw = s }
        let s = TextStyle.sanitize(raw)
        var imageIndex = 0
        for item in attachments(in: s) {
            let (a, r) = item
            if DividerUtil.isDivider(a) {
                DividerUtil.configure(a, width: ImageUtil.defaultMax)
            } else if let img = ImageUtil.image(of: a) {
                let saved = imageIndex < n.imageWidths.count ? n.imageWidths[imageIndex] : 0
                let w = saved > 0 ? CGFloat(saved) : min(img.size.width, ImageUtil.defaultMax)
                ImageUtil.setWidth(a, w, base: img)
                imageIndex += 1
            }
            s.addAttribute(.snImageDone, value: true, range: r)
        }
        return s
    }
}

// MARK: - Text view

final class NoteTextView: NSTextView {
    var onFormat: ((Format) -> Void)?
    var onCompactURL: (() -> Bool)?
    var onWidthChange: (() -> Void)?
    var onEditLink: (() -> Void)?
    var dictation: (isActive: () -> Bool, stop: () -> Void, cancel: () -> Void, finish: () -> Void)?

    /// While dictating, Return stops, Escape cancels, and typing keeps the text and carries on
    override func keyDown(with event: NSEvent) {
        if let dictation, dictation.isActive() {
            switch event.keyCode {
            case 53: dictation.cancel(); return
            case 36, 76: dictation.stop(); return
            default: dictation.finish()
            }
        }
        super.keyDown(with: event)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(frame.width - newSize.width) > 1
        super.setFrameSize(newSize)
        if changed { DispatchQueue.main.async { [weak self] in self?.onWidthChange?() } }
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        if let text = insertString as? String,
           text.first.map({ $0.isWhitespace }) == true,
           onCompactURL?() == true {
            super.insertText(insertString, replacementRange: selectedRange())
            return
        }
        super.insertText(insertString, replacementRange: replacementRange)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option),
              let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        let shift = flags.contains(.shift)
        if key != "c", let dictation, dictation.isActive() { dictation.finish() }
        switch key {
        case "b": onFormat?(.bold); return true
        case "i": onFormat?(.italic); return true
        case "u": onFormat?(.underline); return true
        case "x" where shift: onFormat?(.strike); return true
        case "k": onEditLink?(); return true
        case "x": cut(nil); return true
        case "c": copy(nil); return true
        case "v": paste(nil); return true
        case "a": selectAll(nil); return true
        case "z":
            if shift { undoManager?.redo() } else { undoManager?.undo() }
            return true
        case "f":
            NotificationCenter.default.post(name: .focusSearch, object: nil)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    /// Paste keeps bold/italic/underline/strike, links and images, but drops foreign fonts and colours.
    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let types = pb.types ?? []
        let hasString = types.contains(.string)
        let hasImage = types.contains(.tiff) || types.contains(.png)
        let hasRich = types.contains(.rtfd) || types.contains(.rtf) || types.contains(.html)
            || types.contains(NSPasteboard.PasteboardType("com.apple.flat-rtfd"))

        if hasImage && !hasString { super.paste(sender); return }
        if !hasRich, let raw = pb.string(forType: .string),
           let url = SmartLink.url(from: raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
            var attrs = typingAttributes
            attrs[.link] = url
            insertText(NSAttributedString(string: SmartLink.title(for: url), attributes: attrs),
                       replacementRange: selectedRange())
            return
        }
        if hasRich,
           let attr = pb.readObjects(forClasses: [NSAttributedString.self], options: nil)?.first as? NSAttributedString,
           attr.length > 0 {
            insertText(TextStyle.sanitize(attr), replacementRange: selectedRange())
            return
        }
        super.paste(sender)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1, toggleCheckbox(at: event.locationInWindow) { return }
        super.mouseDown(with: event)
    }

    private func toggleCheckbox(at windowPoint: NSPoint) -> Bool {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return false }
        var point = convert(windowPoint, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        guard glyph < layoutManager.numberOfGlyphs else { return false }
        let character = layoutManager.characterIndexForGlyph(at: glyph)
        guard character < storage.length else { return false }
        let range = NSRange(location: character, length: 1)
        let value = (storage.string as NSString).substring(with: range)
        guard value == "☐" || value == "☑" else { return false }
        let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard glyphRect.insetBy(dx: -4, dy: -3).contains(point),
              shouldChangeText(in: range, replacementString: value == "☐" ? "☑" : "☐") else { return false }
        storage.replaceCharacters(in: range, with: value == "☐" ? "☑" : "☐")
        didChangeText()
        return true
    }
}

// MARK: - Editor controller

final class EditorController: NSObject, NSTextViewDelegate {
    weak var state: AppState?
    let textView: NoteTextView
    let scrollView: NSScrollView
    private(set) var noteID: UUID?
    let dictation = Dictation()
    private var dictated: NSRange?          // where the live transcript sits in the note
    private var dictatedPrefix = ""
    private var dictatedSuffix = ""
    private var caretPlaced = false         // the user has put the cursor somewhere in this note
    private var isWritingDictation = false

    override init() {
        // Explicit TextKit 1 stack so image sizing behaves predictably
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(containerSize: NSSize(width: 380, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let tv = NoteTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 600), textContainer: container)
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.isRichText = true
        tv.importsGraphics = true
        tv.allowsUndo = true
        tv.isAutomaticLinkDetectionEnabled = false     // SmartLink decides
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 8, height: 6)
        tv.typingAttributes = TextStyle.defaultAttributes
        textView = tv

        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: 600))
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        sv.drawsBackground = false
        sv.documentView = tv
        scrollView = sv

        super.init()
        tv.delegate = self
        tv.onFormat = { [weak self] f in self?.apply(f) }
        tv.onCompactURL = { [weak self] in self?.compactURLBeforeCursor() ?? false }
        tv.onEditLink = { [weak self] in self?.editLink() }
        tv.onWidthChange = { [weak self] in self?.resizeDividers() }
        tv.dictation = (isActive: { [weak self] in self?.dictation.isActive ?? false },
                        stop: { [weak self] in self?.dictation.stop() },
                        cancel: { [weak self] in self?.dictation.cancel() },
                        finish: { [weak self] in self?.dictation.finish() })
        dictation.onPhase = { [weak self] in self?.state?.dictation = $0 }
        dictation.onText = { [weak self] in self?.showDictation($0) }
        dictation.onEnd = { [weak self] text, message in self?.endDictation(text, message) }
    }

    private var storage: NSTextStorage { textView.textStorage! }

    var maxImageWidth: CGFloat {
        let w = textView.textContainer?.containerSize.width ?? 0
        let pad = (textView.textContainer?.lineFragmentPadding ?? 5) * 2
        return w > 100 ? w - pad - 4 : ImageUtil.defaultMax
    }

    func focus() { textView.window?.makeFirstResponder(textView) }

    // MARK: Dictation

    func toggleDictation() {
        if dictation.isActive { dictation.stop(); return }
        guard noteID != nil else { return }
        state?.query = ""
        focus()
        markDictationStart()
        dictation.start()
    }

    /// Dictation goes in at the cursor, or on a new line at the end of a note that was only just opened
    func markDictationStart() {
        let ns = storage.string as NSString
        let at = caretPlaced ? NSMaxRange(textView.selectedRange()) : ns.length
        func touchesText(_ i: Int) -> Bool {
            guard i >= 0, i < ns.length else { return false }
            return UnicodeScalar(ns.character(at: i)).map(CharacterSet.whitespacesAndNewlines.contains) != true
        }
        let endsLine = at == 0 || ns.character(at: at - 1) == 10
        dictatedPrefix = caretPlaced ? (touchesText(at - 1) ? " " : "") : (endsLine ? "" : "\n")
        dictatedSuffix = touchesText(at) ? " " : ""
        dictated = NSRange(location: at, length: 0)
    }

    func finishDictation() { dictation.finish() }

    /// Shows the words in the note as they are recognized. Kept out of the undo history, because
    /// each update replaces the last one.
    private func showDictation(_ text: String) {
        guard let range = dictated else { return }
        let output = text.isEmpty ? "" : dictatedPrefix + text + dictatedSuffix
        guard (storage.string as NSString).substring(with: range) != output else { return }
        textView.undoManager?.disableUndoRegistration()
        dictated = NSRange(location: range.location, length: writeDictation(output, over: range))
        textView.undoManager?.enableUndoRegistration()
    }

    /// Swaps the live text for the final text as one normal edit, so a single undo removes it
    private func endDictation(_ text: String, _ message: String?) {
        showDictation("")
        if let range = dictated, !text.isEmpty {
            textView.breakUndoCoalescing()
            writeDictation(dictatedPrefix + text + dictatedSuffix, over: range)
            textView.breakUndoCoalescing()
        }
        dictated = nil
        if let message { state?.flash(message) }
    }

    @discardableResult
    private func writeDictation(_ text: String, over range: NSRange) -> Int {
        isWritingDictation = true
        defer { isWritingDictation = false }
        guard textView.shouldChangeText(in: range, replacementString: text) else { return range.length }
        var attrs = textView.typingAttributes
        attrs.removeValue(forKey: .link)
        storage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: attrs))
        textView.didChangeText()
        let end = NSRange(location: range.location + (text as NSString).length, length: 0)
        textView.setSelectedRange(end)
        textView.scrollRangeToVisible(end)
        return (text as NSString).length
    }

    /// Other edits would move the live transcript, so they wait until dictation has ended
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        dictated == nil || isWritingDictation
    }

    func show(_ id: UUID?) {
        guard id != noteID else { return }
        finishDictation()
        noteID = id
        let doc = id.flatMap { state?.document(for: $0) } ?? NSAttributedString()
        storage.setAttributedString(doc)
        textView.typingAttributes = TextStyle.defaultAttributes
        textView.undoManager?.removeAllActions()
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        caretPlaced = false
        resizeDividers()
        refreshImageSelection()
        refreshFormattingState()
    }

    // MARK: Delegate

    func textDidChange(_ notification: Notification) {
        normalizeNewImages()
        push()
        refreshFormattingState()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        caretPlaced = true
        refreshImageSelection()
        refreshFormattingState()
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        let url = (link as? URL) ?? URL(string: "\(link)")
        guard let url else { return false }
        NSWorkspace.shared.open(url)
        return true
    }

    private func push() {
        guard let id = noteID else { return }
        state?.bodyChanged(id, NSAttributedString(attributedString: storage))
    }

    /// New images (pasted, dropped, inserted) get compressed and fitted to the panel width
    private func normalizeNewImages() {
        let pending = NoteCodec.attachments(in: storage).filter {
            storage.attribute(.snImageDone, at: $0.1.location, effectiveRange: nil) == nil
        }
        guard !pending.isEmpty else { return }
        storage.beginEditing()
        for (a, r) in pending {
            if DividerUtil.isDivider(a) {
                DividerUtil.configure(a, width: maxImageWidth)
                storage.addAttribute(.attachment, value: a, range: r)
            } else if let img = ImageUtil.image(of: a) {
                if let fw = ImageUtil.storableWrapper(for: a, image: img) { a.fileWrapper = fw }
                ImageUtil.setWidth(a, min(img.size.width, maxImageWidth), base: img)
                storage.addAttribute(.attachment, value: a, range: r)
            }
            storage.addAttribute(.snImageDone, value: true, range: r)
        }
        storage.endEditing()
    }

    // MARK: Formatting

    func apply(_ f: Format) {
        finishDictation()
        let r = textView.selectedRange()
        if r.length == 0 {
            var attrs = textView.typingAttributes
            switch f {
            case .bold, .italic:
                let trait: NSFontDescriptor.SymbolicTraits = f == .bold ? .bold : .italic
                let font = (attrs[.font] as? NSFont) ?? TextStyle.baseFont
                attrs[.font] = TextStyle.font(font, trait, !font.fontDescriptor.symbolicTraits.contains(trait))
            case .underline, .strike:
                let key: NSAttributedString.Key = f == .underline ? .underlineStyle : .strikethroughStyle
                if TextStyle.has(f, attrs) { attrs.removeValue(forKey: key) }
                else { attrs[key] = NSUnderlineStyle.single.rawValue }
            }
            textView.typingAttributes = attrs
            refreshFormattingState()
            return
        }

        let storage = self.storage
        var allOn = true
        storage.enumerateAttributes(in: r) { attrs, _, stop in
            if !TextStyle.has(f, attrs) { allOn = false; stop.pointee = true }
        }
        guard textView.shouldChangeText(in: r, replacementString: nil) else { return }
        storage.beginEditing()
        switch f {
        case .bold, .italic:
            let trait: NSFontDescriptor.SymbolicTraits = f == .bold ? .bold : .italic
            storage.enumerateAttribute(.font, in: r) { v, sub, _ in
                let font = (v as? NSFont) ?? TextStyle.baseFont
                storage.addAttribute(.font, value: TextStyle.font(font, trait, !allOn), range: sub)
            }
        case .underline, .strike:
            let key: NSAttributedString.Key = f == .underline ? .underlineStyle : .strikethroughStyle
            if allOn { storage.removeAttribute(key, range: r) }
            else { storage.addAttribute(key, value: NSUnderlineStyle.single.rawValue, range: r) }
        }
        storage.endEditing()
        textView.didChangeText()
        refreshFormattingState()
    }

    func applySize(_ size: TextSize) {
        finishDictation()
        let range = textView.selectedRange()
        if range.length == 0 {
            var attrs = textView.typingAttributes
            let font = (attrs[.font] as? NSFont) ?? TextStyle.baseFont
            attrs[.font] = NSFont(descriptor: font.fontDescriptor, size: size.rawValue)
                ?? NSFont.systemFont(ofSize: size.rawValue)
            textView.typingAttributes = attrs
            refreshFormattingState()
            return
        }

        guard textView.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = (value as? NSFont) ?? TextStyle.baseFont
            let resized = NSFont(descriptor: font.fontDescriptor, size: size.rawValue)
                ?? NSFont.systemFont(ofSize: size.rawValue)
            storage.addAttribute(.font, value: resized, range: subrange)
        }
        storage.endEditing()
        textView.didChangeText()
        refreshFormattingState()
    }

    private func refreshFormattingState() {
        let selection = textView.selectedRange()
        var formats = Set<Format>()
        var size = TextSize.medium

        if selection.length == 0 {
            let attrs = textView.typingAttributes
            for format in [Format.bold, .italic, .underline, .strike] where TextStyle.has(format, attrs) {
                formats.insert(format)
            }
            if let font = attrs[.font] as? NSFont { size = .closest(to: font.pointSize) }
        } else if selection.location + selection.length <= storage.length {
            for format in [Format.bold, .italic, .underline, .strike] {
                var allOn = true
                storage.enumerateAttributes(in: selection) { attrs, _, stop in
                    if !TextStyle.has(format, attrs) { allOn = false; stop.pointee = true }
                }
                if allOn { formats.insert(format) }
            }
            if let font = storage.attribute(.font, at: selection.location, effectiveRange: nil) as? NSFont {
                size = .closest(to: font.pointSize)
            }
        }

        DispatchQueue.main.async { [weak self] in
            self?.state?.activeFormats = formats
            self?.state?.activeTextSize = size
        }
    }

    // MARK: Images

    func insertImagesFromDisk() {
        finishDictation()
        guard let window = textView.window else { return }
        let op = NSOpenPanel()
        op.allowedContentTypes = [.image]
        op.allowsMultipleSelection = true
        op.canChooseDirectories = false
        op.message = "Choose images to add to this note"
        op.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let self else { return }
            let out = NSMutableAttributedString()
            for url in op.urls {
                guard let fw = try? FileWrapper(url: url, options: .immediate) else { continue }
                out.append(NSAttributedString(attachment: NSTextAttachment(fileWrapper: fw)))
                out.append(NSAttributedString(string: "\n", attributes: TextStyle.defaultAttributes))
            }
            guard out.length > 0 else { return }
            window.makeFirstResponder(self.textView)
            self.textView.insertText(out, replacementRange: self.textView.selectedRange())
        }
    }

    /// The image(s) selected, or the image right next to the cursor
    func selectedImages() -> [(NSTextAttachment, NSRange, NSImage)] {
        let sel = textView.selectedRange()
        var ranges: [NSRange] = []
        if sel.length > 0 {
            ranges = [sel]
        } else {
            if sel.location > 0 { ranges.append(NSRange(location: sel.location - 1, length: 1)) }
            if sel.location < storage.length { ranges.append(NSRange(location: sel.location, length: 1)) }
        }
        var out: [(NSTextAttachment, NSRange, NSImage)] = []
        for range in ranges where range.location + range.length <= storage.length {
            storage.enumerateAttribute(.attachment, in: range) { v, r, _ in
                if let a = v as? NSTextAttachment, !DividerUtil.isDivider(a), let img = ImageUtil.image(of: a) {
                    out.append((a, r, img))
                }
            }
            if sel.length == 0 && !out.isEmpty { break }
        }
        return out
    }

    func resizeSelectedImages(to w: Double) {
        let items = selectedImages()
        guard !items.isEmpty else { return }
        storage.beginEditing()
        for (a, r, img) in items {
            ImageUtil.setWidth(a, CGFloat(w), base: img)
            storage.addAttribute(.attachment, value: a, range: r)
        }
        storage.endEditing()
        push()
        refreshImageSelection()
    }

    func refreshImageSelection() {
        let w = selectedImages().first.map { Double(ImageUtil.width($0.0)) }
        let m = Double(maxImageWidth)
        DispatchQueue.main.async { [weak self] in
            self?.state?.selectedImageWidth = w
            self?.state?.maxImageWidth = max(m, w ?? 0, 80)
        }
    }

    func resizeDividers() {
        guard storage.length > 0 else { return }
        storage.beginEditing()
        for (attachment, range) in NoteCodec.attachments(in: storage) where DividerUtil.isDivider(attachment) {
            DividerUtil.configure(attachment, width: maxImageWidth)
            storage.addAttribute(.attachment, value: attachment, range: range)
        }
        storage.endEditing()
    }

    // MARK: Links

    /// Text typed right after a link is not part of it
    func textView(_ textView: NSTextView, shouldChangeTypingAttributes old: [String: Any],
                  toAttributes new: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        guard new[.link] != nil else { return new }
        let at = textView.selectedRange().location
        if at < storage.length, storage.attribute(.link, at: at, effectiveRange: nil) != nil { return new }
        var plain = new
        plain[.link] = nil
        return plain
    }

    func editLink() {
        finishDictation()
        let selection = textView.selectedRange()
        guard selection.location != NSNotFound, NSMaxRange(selection) <= storage.length else { return }
        let full = NSRange(location: 0, length: storage.length)
        var range = selection
        var url: URL?
        // Inside a link, or just after it, means that whole link
        for at in [selection.location, selection.location - 1] where at >= 0 && at < storage.length {
            var found = NSRange()
            guard let link = storage.attribute(.link, at: at, longestEffectiveRange: &found, in: full) else { continue }
            guard selection.length == 0 || NSUnionRange(found, selection) == found else { continue }
            range = found
            url = (link as? URL) ?? URL(string: "\(link)")
            break
        }
        let text = (storage.string as NSString).substring(with: range).replacingOccurrences(of: "\u{FFFC}", with: "")
        state?.linkTarget = LinkTarget(range: range, text: text, url: url)
    }

    func setLink(_ url: URL?, on target: LinkTarget) {
        state?.linkTarget = nil
        focus()
        guard NSMaxRange(target.range) <= storage.length else { return }
        if target.range.length == 0 {
            guard let url else { return }
            var attrs = textView.typingAttributes
            attrs[.link] = url
            let title = url.scheme == "mailto" ? String(url.absoluteString.dropFirst(7)) : SmartLink.title(for: url)
            textView.insertText(NSAttributedString(string: title, attributes: attrs), replacementRange: target.range)
        } else {
            guard textView.shouldChangeText(in: target.range, replacementString: nil) else { return }
            if let url { storage.addAttribute(.link, value: url, range: target.range) }
            else { storage.removeAttribute(.link, range: target.range) }
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: NSMaxRange(target.range), length: 0))
        }
    }

    // MARK: Misc

    func highlight(_ q: String) {
        guard !q.isEmpty else { return }
        let r = (storage.string as NSString).range(of: q, options: [.caseInsensitive, .diacriticInsensitive])
        guard r.location != NSNotFound else { return }
        focus()
        textView.setSelectedRange(r)
        textView.scrollRangeToVisible(r)
        textView.showFindIndicator(for: r)
    }

    func insertTimestamp() {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        let sel = textView.selectedRange()
        let ns = storage.string as NSString
        let atLineStart = sel.location == 0 || ns.character(at: sel.location - 1) == 10
        let text = (atLineStart ? "" : "\n") + "[\(f.string(from: Date()))] "
        focus()
        textView.insertText(text, replacementRange: sel)
    }

    func insertDivider() {
        finishDictation()
        focus()
        let selection = textView.selectedRange()
        let ns = storage.string as NSString
        let atLineStart = selection.location == 0 || ns.character(at: selection.location - 1) == 10
        let output = NSMutableAttributedString()
        if !atLineStart { output.append(NSAttributedString(string: "\n", attributes: textView.typingAttributes)) }
        output.append(NSAttributedString(attachment: DividerUtil.make(width: maxImageWidth)))
        output.append(NSAttributedString(string: "\n", attributes: textView.typingAttributes))
        textView.insertText(output, replacementRange: selection)
    }

    func insertCheckbox() {
        finishDictation()
        focus()
        let selection = textView.selectedRange()
        let ns = storage.string as NSString
        let atLineStart = selection.location == 0 || ns.character(at: selection.location - 1) == 10
        let prefix = atLineStart ? "" : "\n"
        textView.insertText(prefix + "☐ ", replacementRange: selection)
    }

    @discardableResult
    private func compactURLBeforeCursor() -> Bool {
        let selection = textView.selectedRange()
        guard selection.length == 0, selection.location > 0 else { return false }
        let ns = storage.string as NSString
        var start = selection.location
        while start > 0 {
            let scalar = UnicodeScalar(ns.character(at: start - 1))
            if scalar.map({ CharacterSet.whitespacesAndNewlines.contains($0) }) == true { break }
            start -= 1
        }
        var end = selection.location
        while end > start, let mark = UnicodeScalar(ns.character(at: end - 1)), ".,;:!?)\"'".unicodeScalars.contains(mark) {
            end -= 1    // punctuation after an address is not part of it
        }
        let range = NSRange(location: start, length: end - start)
        guard range.length > 0, let url = SmartLink.url(from: ns.substring(with: range)) else { return false }
        var attrs = storage.attributes(at: start, effectiveRange: nil)
        attrs[.link] = url
        let replacement = NSAttributedString(string: SmartLink.title(for: url), attributes: attrs)
        guard textView.shouldChangeText(in: range, replacementString: replacement.string) else { return false }
        storage.replaceCharacters(in: range, with: replacement)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: start + replacement.length + selection.location - end, length: 0))
        return true
    }

    func copyCurrentNote() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([NSAttributedString(attributedString: storage)])
    }
}

// MARK: - SwiftUI wrapper

struct RichEditor: NSViewRepresentable {
    let controller: EditorController
    let noteID: UUID?

    func makeNSView(context: Context) -> NSScrollView { controller.scrollView }
    func updateNSView(_ nsView: NSScrollView, context: Context) { controller.show(noteID) }
}
