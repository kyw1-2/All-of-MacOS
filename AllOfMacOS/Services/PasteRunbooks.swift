import AOMCore
import Foundation
import SwiftUI

/// 8.16 (feature spec N06): a Paste Stack saved under a name — the same
/// fields pasted in the same order, again and again ("Receipt intake",
/// "New hire"). Paste's and PastePal's queues, Pastebot's filters and
/// Pasteward's named stacks keep a list; a runbook adds a label and a hint
/// to each step so the stack panel can say which field comes next.
struct PasteRunbook: Codable, Identifiable, Equatable {
    struct Step: Codable, Identifiable, Equatable {
        var id = UUID()
        /// What this step fills in ("Invoice number"). Shown large in the
        /// stack panel while it is next.
        var label: String
        /// The text pasted at this step: a copy kept with the runbook, so a
        /// history limit cannot take it away. `nil` for a picture or files.
        var text: String?
        /// A picture or file step points at its history item instead.
        var entryID: UUID?
        /// A short reminder under the label ("Tab twice after pasting").
        var hint: String = ""

        var isText: Bool { text != nil }
    }

    var id = UUID()
    var name: String
    var note: String = ""
    var steps: [Step]
    var created = Date()

    /// Seen in menus: "Receipt intake · 5 steps".
    var summary: String {
        "\(name)\(AOMMeta.separator)\(steps.count == 1 ? "1 step" : "\(steps.count) steps")"
    }

    static let maximumSteps = 40
    static let labelLength = 40

    /// A first label from the item itself: its first line, shortened.
    static func defaultLabel(text: String?, kind: String, position: Int) -> String {
        let line = text?.split(whereSeparator: \.isNewline).first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard !line.isEmpty else { return "Step \(position + 1) · \(kind)" }
        return line.count > labelLength ? String(line.prefix(labelLength - 1)) + "…" : line
    }

    /// A name the list does not have yet ("Runbook 2").
    static func freshName(existing: [String]) -> String {
        let taken = Set(existing.map { $0.lowercased() })
        var number = existing.count + 1
        while taken.contains("runbook \(number)") { number += 1 }
        return "Runbook \(number)"
    }
}

/// What a runbook was made from: the Paste Stack's items in paste order.
/// Secrets are left out unless the person asks for them, and the sheet says
/// how many were left out.
struct PasteRunbookDraft: Identifiable, Equatable {
    struct Source: Equatable {
        let entryID: UUID
        let text: String?
        let kind: String
        let isSecret: Bool
    }

    let id = UUID()
    var name: String
    var note = ""
    var steps: [PasteRunbook.Step]
    /// Secret items in the stack that are not steps.
    var leftOutSecrets: Int
    /// Saving over an existing runbook keeps its identity.
    var replacing: UUID?

    static func make(from sources: [Source], name: String, includeSecrets: Bool = false) -> PasteRunbookDraft {
        var steps: [PasteRunbook.Step] = []
        var leftOut = 0
        for source in sources {
            if source.isSecret && !includeSecrets { leftOut += 1; continue }
            guard steps.count < PasteRunbook.maximumSteps else { break }
            steps.append(.init(label: PasteRunbook.defaultLabel(text: source.text, kind: source.kind, position: steps.count),
                               text: source.text, entryID: source.text == nil ? source.entryID : nil))
        }
        return PasteRunbookDraft(name: name, steps: steps, leftOutSecrets: leftOut)
    }

    static func editing(_ runbook: PasteRunbook) -> PasteRunbookDraft {
        PasteRunbookDraft(name: runbook.name, note: runbook.note, steps: runbook.steps, leftOutSecrets: 0,
                          replacing: runbook.id)
    }
}

/// A runbook while it runs: a copy, so editing or deleting the template
/// never changes the stack in front of you. Labels follow each step's
/// history item, so Skip and Put Back keep the right label on screen.
struct PasteRunbookRun: Equatable {
    let runbookID: UUID
    let name: String
    let total: Int
    /// Each item's steps, in order: two steps with the same text share one
    /// history item. 9.2 (re-review 04-31): the second was left out, unsaid.
    let steps: [UUID: [PasteRunbook.Step]]

    /// "Receipt intake · 2 of 5": the step that is next. `total` counts
    /// what was pasted and what is still queued, so a copy collected during
    /// the run is counted too.
    func title(completed: Int, total: Int) -> String {
        guard total > 0 else { return name }
        if completed >= total { return "\(name)\(AOMMeta.separator)Done" }
        return "\(name)\(AOMMeta.separator)\(min(completed + 1, total)) of \(total)"
    }

    /// `left`: how often the item still comes in the stack, this time included.
    func label(for entryID: UUID, left: Int = 1) -> String? { step(entryID, left)?.label }
    func hint(for entryID: UUID, left: Int = 1) -> String? { step(entryID, left).flatMap { $0.hint.isEmpty ? nil : $0.hint } }

    private func step(_ entryID: UUID, _ left: Int) -> PasteRunbook.Step? {
        guard let steps = steps[entryID], let last = steps.indices.last else { return nil }
        return steps[min(max(0, steps.count - left), last)]
    }
}

/// Where each step of a run comes from. Text steps reuse an identical item
/// already in history and otherwise add one; a picture or file step needs
/// its history item, and is reported when that item is gone.
enum PasteRunbookResolution: Equatable {
    case existing(UUID)
    case create(String)
    case missing(label: String)

    static func resolve(_ step: PasteRunbook.Step, matchingText: (String) -> UUID?, exists: (UUID) -> Bool) -> Self {
        if let text = step.text {
            if let id = matchingText(text) { return .existing(id) }
            return .create(text)
        }
        if let id = step.entryID, exists(id) { return .existing(id) }
        return .missing(label: step.label)
    }
}

/// The runbooks, sealed with the clipboard archive's Keychain key in the
/// clipboard folder (`runbooks-v1.encrypted`): their step text is clipboard
/// text and never sits in plain form on disk. Isolated previews and tests
/// keep them in memory only.
@MainActor
final class PasteRunbookStore: ObservableObject {
    static let shared = PasteRunbookStore()

    @Published private(set) var runbooks: [PasteRunbook] = []
    /// A runbook to name and label, asked for from the stack panel (it never
    /// takes the keyboard) and finished on the Clipboard page.
    @Published var pendingDraft: PasteRunbookDraft?
    @Published private(set) var lastError: String?
    /// The Clipboard page's runbook list, asked for from the stack panel.
    @Published var showsManager = false

    private let fileURL: URL?
    private let decrypt: (Data) throws -> Data
    /// Why the file couldn't be read. 9.2: nothing is written over it then;
    /// the next change replaced every runbook in it with the new one alone.
    private var unread: Error?

    convenience init() { self.init(fileURL: Self.defaultURL) }

    init(fileURL: URL?, decrypt: @escaping (Data) throws -> Data = ClipboardArchiveEncryption.decrypt) {
        self.fileURL = fileURL
        self.decrypt = decrypt
        load()
    }

    static var defaultURL: URL? {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return nil }
        return AOMSupportDirectory.folder("Clipboard").appendingPathComponent("runbooks-v1.encrypted")
    }

    func runbook(_ id: UUID) -> PasteRunbook? { runbooks.first { $0.id == id } }

    @discardableResult
    func save(_ draft: PasteRunbookDraft) -> PasteRunbook? {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !draft.steps.isEmpty, mayChange() else { return nil }
        var steps = draft.steps
        for index in steps.indices {
            steps[index].label = steps[index].label.trimmingCharacters(in: .whitespacesAndNewlines)
            if steps[index].label.isEmpty { steps[index].label = "Step \(index + 1)" }
        }
        if let id = draft.replacing, let index = runbooks.firstIndex(where: { $0.id == id }) {
            runbooks[index].name = name
            runbooks[index].note = draft.note
            runbooks[index].steps = steps
            persist()
            return runbooks[index]
        }
        let runbook = PasteRunbook(name: name, note: draft.note, steps: steps)
        runbooks.append(runbook)
        persist()
        return runbook
    }

    /// Removes the template only. History items and a run in progress stay.
    func delete(_ id: UUID) {
        guard mayChange() else { return }
        runbooks.removeAll { $0.id == id }
        persist()
    }

    /// 9.3 (U5): Undo of `delete`.
    func restore(_ runbook: PasteRunbook, at index: Int) {
        guard mayChange(), !runbooks.contains(where: { $0.id == runbook.id }) else { return }
        runbooks.insert(runbook, at: min(max(index, 0), runbooks.count))
        persist()
    }

    func move(_ id: UUID, by offset: Int) {
        guard mayChange(), let index = runbooks.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard runbooks.indices.contains(target) else { return }
        runbooks = AOMReorderPlan.moved(runbooks, from: index, to: target)
        persist()
    }

    /// Replaces this store's list; for tests and previews.
    func replaceAll(_ list: [PasteRunbook]) {
        runbooks = list
        persist()
    }

    private func load() {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try decrypt(try Data(contentsOf: fileURL))
            runbooks = try JSONDecoder().decode([PasteRunbook].self, from: data)
            unread = nil
            lastError = nil
        } catch {
            unread = error
            lastError = "Runbooks could not be opened. \(error.localizedDescription)"
        }
    }

    /// Whether a change may be written. A file that couldn't be read is tried
    /// again first: a locked keychain opens later. While it stays locked the
    /// change is refused; a file that is damaged for good is moved aside.
    private func mayChange() -> Bool {
        guard unread != nil else { return true }
        load()
        guard let error = unread, let fileURL else { return true }
        guard !ClipboardStore.isTransientStorageFailure(error), AOMAtomicFileStore.quarantine(fileURL) != nil else { return false }
        unread = nil
        return true
    }

    /// Reads the file again, or writes it again, whichever failed.
    func retry() {
        if unread != nil { load() } else { persist() }
    }

    private func persist() {
        guard let fileURL else { return }
        do {
            let data = try JSONEncoder().encode(runbooks)
            let sealed = try ClipboardArchiveEncryption.encrypt(data)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try sealed.write(to: fileURL, options: [.atomic, .completeFileProtection])
            lastError = nil
        } catch {
            lastError = "Runbooks could not be saved. \(error.localizedDescription)"
        }
    }
}

// MARK: - Running

extension ClipboardPanelController {
    /// The Paste Stack's items in paste order, as runbook sources.
    func runbookSources() -> [PasteRunbookDraft.Source] {
        state.stackOrder.rows(in: store.entries).map { row in
            let entry = row.entry
            let isText = !entry.hasImageRepresentation && entry.fileURLs.isEmpty
            return .init(entryID: entry.id, text: isText ? entry.text : nil, kind: entry.kind.displayName,
                         isSecret: ClipboardIntelligence.shared.itemClass(entry) == .secret)
        }
    }

    /// Asks the Clipboard page to name and label the stack as a runbook.
    func saveStackAsRunbook() {
        let runbooks = PasteRunbookStore.shared
        let sources = runbookSources()
        guard !sources.isEmpty else { return }
        runbooks.pendingDraft = PasteRunbookDraft.make(
            from: sources, name: PasteRunbook.freshName(existing: runbooks.runbooks.map(\.name)))
        AppDelegate.current?.showMainWindow(on: .clipboard)
    }

    /// Loads a copy of the runbook into the Paste Stack and opens the panel.
    /// Returns the labels of steps whose picture or files are gone.
    @discardableResult
    func run(_ runbook: PasteRunbook) -> [String] {
        var ids: [UUID] = []
        var steps: [UUID: [PasteRunbook.Step]] = [:]
        var missing: [String] = []
        for step in runbook.steps {
            let resolution = PasteRunbookResolution.resolve(step, matchingText: { text in
                store.entries.first { $0.text == text && !$0.hasImageRepresentation && $0.fileURLs.isEmpty && !$0.hasExpired(at: Date()) }?.id
            }, exists: { id in store.entries.contains { $0.id == id && !$0.hasExpired(at: Date()) } })
            let id: UUID?
            switch resolution {
            case .existing(let found): id = found
            case .create(let text): id = store.createTextItem(text)?.id
            case .missing(let label): missing.append(label); id = nil
            }
            guard let id else { continue }
            ids.append(id)
            steps[id, default: []].append(step)
        }
        state.stackMode = false
        state.stack = []
        state.stack = state.stackReversed ? ids.reversed() : ids
        state.stackRunbook = PasteRunbookRun(runbookID: runbook.id, name: runbook.name, total: ids.count, steps: steps)
        state.stackNotice = missing.isEmpty ? "" : "Not in history: \(missing.joined(separator: ", "))"
        showStack(startCollecting: false)
        return missing
    }
}
