import AppKit

/// 7.28 (DeepSeek roadmap-16 §2.4, SideNotes): notes that live at the edge
/// of the screen. Plain text with a colour, kept in Application Support and
/// saved a moment after each change. Quick Entry sends text elsewhere; this
/// is where text stays.
@MainActor
public final class ScratchpadStore: ObservableObject {
    // Installing the failure HUD at launch and flushing at quit must not open
    // (or quarantine) notes that were never used in this session.
    @MainActor final class Access {
        private(set) var opened: ScratchpadStore?
        var onFailure: (@MainActor (Error) -> Void)? {
            didSet { opened?.onSaveFailure = onFailure }
        }

        func open(fileURL: URL? = nil) -> ScratchpadStore {
            if let opened { return opened }
            let store = ScratchpadStore(fileURL: fileURL)
            store.onSaveFailure = onFailure
            opened = store
            return store
        }
    }

    private static let access = Access()
    public static var shared: ScratchpadStore { access.open() }
    public static func reportSaveFailures(_ report: @escaping @MainActor (Error) -> Void) { access.onFailure = report }
    public static func saveIfOpened() { access.opened?.saveNow() }

    public struct Note: Codable, Identifiable, Equatable {
        public var id: UUID
        public var text: String
        public var color: String
        public var pinned: Bool
        public var modified: Date

        /// The first non-empty line, or "Empty note". 9.2 (re-review 04-24):
        /// only that line is read, not the whole note.
        public var title: String {
            let line = text.drop(while: \.isWhitespace).prefix(60).prefix { !$0.isNewline }
            return line.isEmpty ? "Empty note" : line.trimmingCharacters(in: .whitespaces)
        }
    }

    public static let colors = ["yellow", "blue", "green", "pink", "gray"]

    @Published public private(set) var notes: [Note] = []
    @Published public var selection: UUID? {
        didSet { if selection != oldValue { sums = .init() } }
    }

    // Keep the *storage* order (including ties) intact. Only this view of
    // the array is sorted. Typing usually changes the already-newest note.
    private var displayOrder: [Int]?
    private var displayNotes: [Note]?
    private var sums = ScratchpadMath.AnswerCache()

    private let writer: AOMLatestWriter
    /// Told on the main thread when the notes couldn't be written.
    public var onSaveFailure: (@MainActor (Error) -> Void)?
    private var fileURL: URL { writer.url }
    private var saveWork: DispatchWorkItem?
    /// When the first change that isn't saved yet was made.
    private var firstUnsaved: TimeInterval?
    /// The notes file is there but can be neither read nor moved aside, so
    /// nothing is written over it.
    private var isBlocked = false

    public init(fileURL: URL? = nil) {
        writer = AOMLatestWriter(url: fileURL ?? AOMSupportDirectory.resolve("Scratchpad", preview: AOMUIPreview.directory)
            .appendingPathComponent("notes.json"))
        load()
        selection = notes.first?.id
        writer.onFailure = { [weak self] error in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.onSaveFailure?(error) } }
        }
    }

    /// Pinned first, then the newest change.
    public static func ordered(_ notes: [Note]) -> [Note] {
        notes.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.modified > rhs.modified
        }
    }

    public var ordered: [Note] {
        if let displayNotes { return displayNotes }
        let indices = notes.indices.sorted { comesBefore($0, $1) }
        let result = indices.map { notes[$0] }
        displayOrder = indices
        displayNotes = result
        return result
    }

    private func comesBefore(_ a: Int, _ b: Int) -> Bool {
        if notes[a].pinned != notes[b].pinned { return notes[a].pinned }
        if notes[a].modified != notes[b].modified { return notes[a].modified > notes[b].modified }
        return a < b
    }

    private func invalidateOrder() { displayOrder = nil; displayNotes = nil }

    private func noteChanged(at index: Int) {
        guard let order = displayOrder, let row = order.firstIndex(of: index) else { return }
        if row > 0 && comesBefore(index, order[row - 1]) ||
            row + 1 < order.count && comesBefore(order[row + 1], index) {
            invalidateOrder()
        } else {
            displayNotes?[row] = notes[index]
        }
    }

    /// Only the visible note's answers live here; changing notes drops them.
    public func answers(for note: Note) -> [ScratchpadMath.Answer] { sums.answers(in: note.text) }

    @discardableResult
    public func add(_ text: String = "") -> Note {
        let note = Note(id: UUID(), text: text, color: Self.colors[0], pinned: false, modified: Date())
        notes.append(note)
        invalidateOrder()
        selection = note.id
        scheduleSave()
        return note
    }

    /// A note from what's on the clipboard (text only).
    @discardableResult
    public func addFromClipboard(_ pasteboard: NSPasteboard = .general) -> Note? {
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return nil }
        return add(text)
    }

    public func update(_ id: UUID, text: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].text != text else { return }
        // One change, told once.
        var note = notes[index]
        note.text = text
        note.modified = Date()
        notes[index] = note
        noteChanged(at: index)
        scheduleSave()
    }

    public func setColor(_ id: UUID, _ color: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].color = color
        noteChanged(at: index)
        scheduleSave()
    }

    public func togglePin(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].pinned.toggle()
        noteChanged(at: index)
        scheduleSave()
    }

    public func remove(_ id: UUID) {
        notes.removeAll { $0.id == id }
        invalidateOrder()
        if selection == id { selection = ordered.first?.id }
        scheduleSave()
    }

    /// A Markdown copy of the note in a temporary folder, for dragging to Finder.
    public func exportFile(_ note: Note) -> URL? {
        // 7.29 (DeepSeek D5): one 0700 folder per note, so two notes with
        // the same first line never overwrite each other's drag file, and
        // the file is 0600 like every other AOM data file.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AOMScratchpad", isDirectory: true)
            .appendingPathComponent(note.id.uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(Self.fileName(for: note.title))
        do { try AOMAtomicFileStore.write(Data(note.text.utf8), to: url); return url } catch { return nil }
    }

    /// "Meeting: notes/2" → "Meeting- notes-2.md": no path separators or colons.
    public static func fileName(for title: String) -> String {
        let cleaned = title.map { "/:\\".contains($0) ? "-" : $0 }
        let base = String(cleaned).trimmingCharacters(in: .whitespaces).prefix(60)
        return (base.isEmpty || base == "Empty note" ? "Note" : String(base)) + ".md"
    }

    // MARK: Persistence

    private func load() {
        let data: Data
        do {
            guard let bytes = try AOMCheckedFile.readIfPresent(fileURL) else { return }
            data = bytes
        } catch {
            // A temporary read error isn't evidence that the notes are corrupt.
            unavailable(kept: nil)
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([Note].self, from: data) {
            notes = decoded
            return
        }
        // 9.3.1: a file that couldn't be read at all counted as no file, and
        // the next note replaced every one in it; a damaged one was set aside
        // without a word. Now neither is written over, and a note says so.
        unavailable(kept: AOMAtomicFileStore.quarantine(fileURL))
    }

    private func unavailable(kept: URL?) {
        isBlocked = kept == nil
        notes = [Note(id: UUID(), text: Self.unreadableText(file: fileURL, kept: kept), color: "pink", pinned: false, modified: Date())]
    }

    /// Pure: what the scratchpad shows in place of notes it couldn't read.
    static func unreadableText(file: URL, kept: URL?) -> String {
        "Your earlier notes couldn't be read\n\n" + (kept.map { "The file is kept as it was:\n\($0.path)" }
            ?? "The file couldn't be moved aside, so notes written now are not saved. Move it away, then reopen AOM:\n\(file.path)")
    }

    /// A change is saved when typing rests. 9.3.1: and every five seconds
    /// while it doesn't; text typed without a pause was only in memory.
    static let settle: TimeInterval = 0.8, longestWait: TimeInterval = 5

    /// Pure: how long the save of a change made now waits.
    static func wait(first: TimeInterval, now: TimeInterval) -> TimeInterval {
        min(settle, max(0, first + longestWait - now))
    }

    private func scheduleSave() {
        let now = ProcessInfo.processInfo.systemUptime
        let first = firstUnsaved ?? now
        firstUnsaved = first
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wait(first: first, now: now), execute: work)
    }

    /// Writes pending changes, off the main thread; nothing when none are pending.
    public func save() {
        guard let pending = saveWork else { return }
        pending.cancel(); saveWork = nil; firstUnsaved = nil
        writeNotes()
    }

    private func writeNotes() {
        guard !isBlocked else { return }
        writer.write { [notes] in
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            return try encoder.encode(notes)
        }
    }

    /// The same, and back only when they are on the disk (at quit).
    public func saveNow() {
        save()
        // The last autosave may have run out of space. No more typing is
        // required to save the current notes if space has since returned.
        if !writer.flush() {
            writeNotes()
            writer.flush()
        }
    }
}

/// Lines that end in "=" get their answer from AOM's calculator.
public enum ScratchpadMath {
    public struct Answer: Equatable {
        public let line: Int
        public let expression: String
        public let answer: String
    }

    /// Keep both valid and invalid expressions, but only those still in the
    /// current text. Line numbers are reconstructed on edits. Changing the
    /// decimal convention invalidates the values, just as retyping would.
    struct AnswerCache {
        private struct Value { let display: String? }
        private var previous: String?
        private var decimal: String?
        private var values: [String: Value] = [:]
        private var latest: [Answer] = []

        mutating func answers(in text: String, locale: Locale = .current,
                              evaluate: (String, Locale) -> String? = { AOMCalculator.evaluate($0, locale: $1)?.display }) -> [Answer] {
            let separator = locale.decimalSeparator
            if decimal == separator, previous == text { return latest }
            let old = decimal == separator ? values : [:]
            var next: [String: Value] = [:]
            let result = ScratchpadMath.answers(in: text) { expression in
                let entry = next[expression] ?? old[expression] ?? Value(display: evaluate(expression, locale))
                next[expression] = entry
                return entry.display
            }
            previous = text
            decimal = separator
            values = next
            latest = result
            return result
        }
    }

    public static func answers(in text: String) -> [Answer] {
        answers(in: text) { AOMCalculator.evaluate($0)?.display }
    }

    private static func answers(in text: String, evaluate: (String) -> String?) -> [Answer] {
        guard text.utf8.contains(UInt8(ascii: "=")) else { return [] }
        var result: [Answer] = []
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasSuffix("="), line.count > 1 else { continue }
            let expression = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
            guard let display = evaluate(expression) else { continue }
            result.append(Answer(line: index, expression: expression, answer: display))
        }
        return result
    }
}
