import AOMCore
import AppKit
import Combine

/// 7.0: past conversations for AI Chat's sidebar, newest first, at most 60,
/// in Application Support (never answers with errors only).
@MainActor
final class AOMAIChatHistory: ObservableObject {
    static let shared = AOMAIChatHistory()

    struct Record: Codable, Identifiable, Equatable {
        struct Turn: Codable, Equatable {
            let role: String
            let text: String
            var model: String?
            var receipt: AOMAIReceipt? = nil
            /// An `AOMAIProvider`, as text: one this version doesn't know is no reason to lose the chats.
            var provider: String? = nil
        }
        let id: UUID
        var title: String
        var date: Date
        var model: String?
        var messages: [Turn]
    }

    @Published private(set) var records: [Record] = []
    let writer: AOMLatestWriter?

    static var defaultURL: URL? {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return nil }
        return AOMSupportDirectory.file("AI/chats.json")
    }

    convenience init() { self.init(url: Self.defaultURL) }

    /// `url` nil keeps the history in memory (tests, previews).
    /// 7.3: chats.json couldn't be read; see `AOMCheckedFile`.
    @Published private(set) var problem: FocusDataProblem?
    private var blocksSaving = false

    init(url: URL?) {
        writer = url.map { AOMLatestWriter(url: $0) }
        writer?.onFailure = { error in
            GestureHUD.shared.show(title: "Chats Not Saved", detail: error.localizedDescription, kind: .failure)
        }
        guard let url else { return }
        let loaded = AOMCheckedFile.load(url, owner: "Ask AI") { try JSONDecoder().decode([Record].self, from: $0) }
        records = loaded.value ?? []
        problem = loaded.problem("Your AI chats")
        blocksSaving = problem?.blocksSaving == true
    }

    func save(_ chat: PaletteAIChat) {
        let turns = chat.messages.filter { $0.role != .error && !$0.text.isEmpty }
            .map { Record.Turn(role: $0.role == .user ? "user" : "assistant", text: $0.sentText, model: $0.model, receipt: $0.receipt,
                               provider: $0.provider?.rawValue) }
        guard turns.contains(where: { $0.role == "assistant" }) else { return }
        // One that was opened again keeps its title: what went with its first
        // question is in the saved text, and got into the title (9.3.1).
        let known = records.first { $0.id == chat.chatID && $0.messages.first?.text == turns.first?.text }
        save(Record(id: chat.chatID, title: known?.title ?? chat.title, date: Date(), model: chat.model.key, messages: turns))
    }

    /// Chats deleted this session: a later save of the open chat (New Chat,
    /// closing the launcher) doesn't bring one back (7.3 review, Codex probe).
    private var deleted: Set<UUID> = []

    /// The newest chats kept; the list says so before the first one goes (9.16).
    static let limit = 60

    func save(_ record: Record) {
        guard !deleted.contains(record.id) else { return }
        // 9.3.1: nothing was said since. Each chat that was only looked at was
        // saved when the next was opened: it went to the top with today's date,
        // under the pointer, and all sixty were written again.
        if let index = records.firstIndex(where: { $0.id == record.id }), records[index].messages == record.messages {
            guard records[index].model != record.model else { return }
            records[index].model = record.model
            write()
            return
        }
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
        if records.count > Self.limit { records.removeLast(records.count - Self.limit) }
        write()
    }

    func delete(_ id: UUID) {
        deleted.insert(id)
        records.removeAll { $0.id == id }
        write()
    }

    /// 7.2.3 (audit B09): each save and delete wrote the whole list from the
    /// concurrent global queue, so a big save asked for first could finish
    /// last and bring back a chat deleted after it. Writes now go through
    /// one serial writer, and one superseded before it starts is dropped.
    private func write() {
        guard let writer, !blocksSaving else { return }
        let snapshot = records
        writer.write {
            // A line for each message (9.3.1): Ask AI's search reads lines, and
            // the sixty chats were one, so it found one place in all of them.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            return try encoder.encode(snapshot)
        }
    }

    /// Waits for pending writes (tests).
    func flush() { writer?.flush() }
}
