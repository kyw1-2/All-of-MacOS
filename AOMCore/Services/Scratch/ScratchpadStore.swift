import AppKit

/// 7.28 (DeepSeek roadmap-16 §2.4, SideNotes): notes that live at the edge
/// of the screen. Plain text with a colour, kept in Application Support and
/// saved a moment after each change. Quick Entry sends text elsewhere; this
/// is where text stays.
@MainActor
public final class ScratchpadStore: ObservableObject {
    public static let shared = ScratchpadStore()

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
    @Published public var selection: UUID?

    private let writer: AOMLatestWriter
    private var fileURL: URL { writer.url }
    private var saveWork: DispatchWorkItem?

    public init(fileURL: URL? = nil) {
        writer = AOMLatestWriter(url: fileURL ?? AOMSupportDirectory.file("Scratchpad/notes.json"))
        load()
        selection = notes.first?.id
    }

    /// Pinned first, then the newest change.
    public static func ordered(_ notes: [Note]) -> [Note] {
        notes.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.modified > rhs.modified
        }
    }

    public var ordered: [Note] { Self.ordered(notes) }

    @discardableResult
    public func add(_ text: String = "") -> Note {
        let note = Note(id: UUID(), text: text, color: Self.colors[0], pinned: false, modified: Date())
        notes.append(note)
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
        scheduleSave()
    }

    public func setColor(_ id: UUID, _ color: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].color = color
        scheduleSave()
    }

    public func togglePin(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].pinned.toggle()
        scheduleSave()
    }

    public func remove(_ id: UUID) {
        notes.removeAll { $0.id == id }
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
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([Note].self, from: data) {
            notes = decoded
        } else {
            AOMAtomicFileStore.quarantine(fileURL)
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    /// Writes pending changes, off the main thread; nothing when none are pending.
    public func save() {
        guard let pending = saveWork else { return }
        pending.cancel(); saveWork = nil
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
        writer.flush()
    }
}

/// Lines that end in "=" get their answer from AOM's calculator.
public enum ScratchpadMath {
    public struct Answer: Equatable {
        public let line: Int
        public let expression: String
        public let answer: String
    }

    public static func answers(in text: String) -> [Answer] {
        guard text.utf8.contains(UInt8(ascii: "=")) else { return [] }
        var result: [Answer] = []
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasSuffix("="), line.count > 1 else { continue }
            let expression = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
            guard let value = AOMCalculator.evaluate(expression) else { continue }
            result.append(Answer(line: index, expression: expression, answer: value.display))
        }
        return result
    }
}
