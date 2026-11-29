import AppKit

/// 7.28 (DeepSeek roadmap-16 §2.4, SideNotes): notes that live at the edge
/// of the screen. Plain text with a colour, kept in Application Support and
/// saved a moment after each change. Quick Entry sends text elsewhere; this
/// is where text stays.
@MainActor
final class ScratchpadStore: ObservableObject {
    static let shared = ScratchpadStore()

    struct Note: Codable, Identifiable, Equatable {
        var id: UUID
        var text: String
        var color: String
        var pinned: Bool
        var modified: Date

        /// The first non-empty line, or "Empty note".
        var title: String {
            text.split(whereSeparator: \.isNewline).lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
                .map { String($0.prefix(60)) } ?? "Empty note"
        }
    }

    static let colors = ["yellow", "blue", "green", "pink", "gray"]

    @Published private(set) var notes: [Note] = []
    @Published var selection: UUID?

    private let fileURL: URL
    private var saveWork: DispatchWorkItem?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AllOfMacOS/Scratchpad/notes.json")
        load()
        selection = notes.first?.id
    }

    /// Pinned first, then the newest change.
    static func ordered(_ notes: [Note]) -> [Note] {
        notes.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.modified > rhs.modified
        }
    }

    var ordered: [Note] { Self.ordered(notes) }

    @discardableResult
    func add(_ text: String = "") -> Note {
        let note = Note(id: UUID(), text: text, color: Self.colors[0], pinned: false, modified: Date())
        notes.append(note)
        selection = note.id
        scheduleSave()
        return note
    }

    /// A note from what's on the clipboard (text only).
    @discardableResult
    func addFromClipboard(_ pasteboard: NSPasteboard = .general) -> Note? {
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return nil }
        return add(text)
    }

    func update(_ id: UUID, text: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].text != text else { return }
        notes[index].text = text
        notes[index].modified = Date()
        scheduleSave()
    }

    func setColor(_ id: UUID, _ color: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].color = color
        scheduleSave()
    }

    func togglePin(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].pinned.toggle()
        scheduleSave()
    }

    func remove(_ id: UUID) {
        notes.removeAll { $0.id == id }
        if selection == id { selection = ordered.first?.id }
        scheduleSave()
    }

    /// A Markdown copy of the note in a temporary folder, for dragging to Finder.
    func exportFile(_ note: Note) -> URL? {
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
    static func fileName(for title: String) -> String {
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
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.saveNow() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    /// Writes pending changes now (on hide and quit); nothing when none are pending.
    func saveNow() {
        guard let pending = saveWork else { return }
        pending.cancel(); saveWork = nil
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(notes) else { return }
        try? AOMAtomicFileStore.write(data, to: fileURL)
    }
}

/// Lines that end in "=" get their answer from AOM's calculator.
enum ScratchpadMath {
    struct Answer: Equatable {
        let line: Int
        let expression: String
        let answer: String
    }

    static func answers(in text: String) -> [Answer] {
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
