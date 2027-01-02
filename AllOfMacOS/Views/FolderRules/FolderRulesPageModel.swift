import AOMCore
import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The Folder Rules page's state: what is selected, the rule being edited,
/// its preview, and the page's toasts. Edits to a rule that is off save as
/// you type; edits to a rule that is on wait for Apply Changes, so a half
/// typed condition never moves files.
@MainActor
final class FolderRulesPageModel: ObservableObject {
    enum Selection: Hashable {
        case activity
        case folder(UUID)
        case rule(UUID)
    }

    @Published var selection: Selection? { didSet { if selection != oldValue { selectionChanged() } } }
    /// The rule in the editor.
    @Published var draft: FolderRule? {
        didSet {
            if FolderRulesPreviewFreshness.isStale(previewFor: oldValue, draft: draft) {
                // A result evaluated for different conditions must never
                // appear beside the edited conditions.
                testTicket &+= 1
                testResult = nil
                testing = false
            }
        }
    }
    @Published var editingNewRule: UUID?
    /// The engine's version of `draft` when it was loaded.
    private(set) var draftBase: FolderRule?
    @Published var preview: FolderRulePreview? {
        didSet {
            // Presentation timestamp of the delivered preview, not a claim
            // that every file has stayed unchanged since it was examined.
            previewObservedAt = preview == nil ? nil : Date()
            prunePicked()
        }
    }
    @Published private(set) var previewObservedAt: Date?
    @Published var previewLoading = false
    /// Workbench 2 (D27): the version of the rule the preview was made for,
    /// so an edit not yet applied (a rule that is on) marks it out of date
    /// instead of leaving an old answer looking current.
    @Published private(set) var previewRule: FolderRule?

    /// The preview answers for a different version of the rule.
    var isPreviewStale: Bool {
        preview != nil && (previewConfig != config || FolderRulesPreviewFreshness.isStale(previewFor: previewRule, draft: draft))
    }

    /// 7.2.2 (audit N03): preview items picked for Run Selected, by id.
    @Published var pickedPreviewItems: Set<String> = []
    /// The preview shown in place before a rule is turned on.
    @Published var turnOnPreview: FolderRulePreview?
    /// The preview in the detail, for windows too narrow for the inspector.
    @Published var showsInlinePreview = false
    @Published var testResult: FolderRulePreviewItem?
    @Published var testFile: URL?
    @Published private(set) var testing = false
    /// 6.7 (Codex report A1): the exact rule `turnOnPreview` was made for;
    /// an edit after the preview needs a new one before Turn On.
    private var turnOnPreviewRule: FolderRule?
    private var turnOnConfig: FolderRulesConfig?
    private var turnOnTicket = 0
    private var previewConfig: FolderRulesConfig?
    private var previewTicket = 0
    /// 6.7 (report A2): only the latest test may show its result.
    private var testTicket = 0
    let toast = AOMToastModel()
    let engine: FolderRulesEngine
    let log = FolderRulesActivityLog()

    /// 9.3.1: edits to a rule that is on, waiting for Apply Changes while another
    /// rule is chosen. They went without a word.
    private var parked: [UUID: (draft: FolderRule, base: FolderRule)] = [:]

    private var cancellables: Set<AnyCancellable> = []
    private var commitWork: DispatchWorkItem?
    private var previewTask: Task<Void, Never>?

    init(engine: FolderRulesEngine) {
        self.engine = engine
        engine.$config
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.configChanged() } }
            .store(in: &cancellables)
        engine.$message
            // 9.3.1: not the one of before the page was opened, hours ago.
            .dropFirst()
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in MainActor.assumeIsolated { self?.toast.show(message.text, tone: message.tone.aomTone) } }
            .store(in: &cancellables)
    }

    // MARK: Lookups

    var config: FolderRulesConfig {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if FolderRulesPageSamples.enabled { return FolderRulesPageSamples.config }
#endif
        return engine.config
    }

    func rules(in folder: UUID) -> [FolderRule] { config.rules(in: folder) }

    var selectedRule: FolderRule? {
        guard case .rule(let id) = selection else { return nil }
        return config.rules.first { $0.id == id }
    }

    var selectedFolder: FolderRuleFolder? {
        switch selection {
        case .folder(let id): return config.folder(id)
        case .rule: return selectedRule.flatMap { config.folder($0.folderID) }
        default: return nil
        }
    }

    /// The folder new rules go into: the selected one, else the first.
    var targetFolder: FolderRuleFolder? { selectedFolder ?? config.folders.first }

    /// The draft differs from the saved rule (only kept for rules that are on).
    var hasUnappliedChanges: Bool { draft != nil && draft != draftBase }

    /// Don't silently transfer an external Always Allow to different draft actions.
    var hasConflict: Bool { hasUnappliedChanges && selectedRule != draftBase }

    // MARK: Selection and drafts

    func selectDefault() {
        guard selection == nil else { return }
        if let first = config.rules.first { selection = .rule(first.id) } else if let folder = config.folders.first { selection = .folder(folder.id) }
    }

    private func selectionChanged() {
        flushCommit()
        parkDraft()
        loadDraft()
        cancelTurnOn()
        editingNewRule = nil
        testTicket &+= 1
        testing = false
        testResult = nil
        testFile = nil
        preview = nil
        refreshPreview()
    }

    private func loadDraft() {
        draft = selectedRule
        draftBase = draft
        guard let saved = draft, let edits = parked.removeValue(forKey: saved.id) else { return }
        draft = edits.draft
        draftBase = edits.base
        follow(saved)
    }

    private func parkDraft() {
        guard let draft, let draftBase, draft != draftBase, config.rules.contains(where: { $0.id == draft.id }) else { return }
        parked[draft.id] = (draft, draftBase)
        toast.show("Your edits to “\(draft.name)” wait there until you apply them", tone: .info)
    }

    private func configChanged() {
        guard case .rule = selection else { return }
        guard let saved = selectedRule else {
            draft = nil
            draftBase = nil
            return
        }
        if turnOnConfig != nil, turnOnConfig != config { cancelTurnOn() }
        follow(saved)
        // 9.3.1: the list says what would happen with the rules as they are. A
        // switch turned on or off left "The rule changed. Refresh…" in its place.
        if preview != nil || previewLoading, previewConfig != config, !hasUnappliedChanges {
            if isResting { dropPreview() } else { refreshPreview() }
        }
    }

    /// Takes over what changed of the saved rule, unless the edits are in the way.
    private func follow(_ saved: FolderRule) {
        if draft == draftBase || draft == nil || draft == saved {
            draft = saved
            draftBase = saved
        } else if var base = draftBase {
            // Follow just an on/off change. Any other external edit requires
            // reloading instead of merging permissions into different actions.
            base.isEnabled = saved.isEnabled
            guard base == saved else { return }
            draftBase = saved
            draft?.isEnabled = saved.isEnabled
            // Off now: its edits save themselves, and there is no Apply Changes.
            if !saved.isEnabled { scheduleCommit() }
        }
    }

    /// 9.3.1: takes in what is still being typed. A number in a field counts once
    /// the field is left, and a click on a button doesn't leave it, so "30 days"
    /// was applied as the 3 it was before.
    private func endEditing() { NSApplication.shared.keyWindow?.makeFirstResponder(nil) }

    /// Changes the draft. A rule that is off saves shortly after; one that is
    /// on waits for Apply Changes.
    func edit(_ change: (inout FolderRule) -> Void) {
        guard var rule = draft else { return }
        change(&rule)
        guard rule != draft else { return }
        cancelTurnOn()
        draft = rule
        if draftBase?.isEnabled != true { scheduleCommit() }
    }

    func binding<Value>(_ keyPath: WritableKeyPath<FolderRule, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { [weak self] in self?.draft?[keyPath: keyPath] ?? fallback },
                set: { [weak self] value in self?.edit { $0[keyPath: keyPath] = value } })
    }

    private func scheduleCommit() {
        commitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.commitDraft() } }
        commitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func flushCommit() {
        guard let work = commitWork else { return }
        work.cancel()
        commitWork = nil
        commitDraft()
    }

    private func commitDraft() {
        commitWork = nil
        guard let rule = draft, rule != draftBase, draftBase?.isEnabled != true,
              engine.config.rules.first(where: { $0.id == rule.id }) == draftBase else { return }
        draftBase = rule
        engine.update(rule)
        refreshPreview()
    }

    func applyChanges() {
        endEditing()
        guard let rule = draft, let base = draftBase, base == selectedRule, rule.id == base.id else {
            toast.show("The saved rule changed. Reload it before applying edits.", tone: .warning)
            return
        }
        if let problem = engine.savesBlocked { toast.show(problem, tone: .danger); return }
        if !rule.problems.isEmpty {
            toast.show("Fix the rule first: \(rule.problems[0])", tone: .danger)
            return
        }
        draftBase = rule
        engine.update(rule)
        toast.show("Changes applied")
        refreshPreview()
    }

    func revertChanges() {
        cancelTurnOn()
        loadDraft()
        refreshPreview()
    }

    // MARK: On and off

    /// The rule's switch: on shows the preview in place first.
    func setEnabled(_ on: Bool) {
        endEditing()
        cancelTurnOn()
        guard let rule = draft else { return }
        if !on {
            engine.setRule(rule.id, enabled: false)
            return
        }
        if let problem = rule.problems.first {
            toast.show("Can't turn it on yet: \(problem)", tone: .danger)
            return
        }
        flushCommit()
        guard !hasConflict, selectedRule == draftBase else {
            toast.show("Reload the saved rule before turning it on.", tone: .warning)
            return
        }
        let ticket = turnOnTicket
        let source = config
        Task { [weak self] in
            guard let self, ticket == turnOnTicket else { return }
            let result = await engine.preview(rule)
            guard ticket == turnOnTicket, draft == rule, config == source else { return }
            turnOnPreview = result
            turnOnPreviewRule = rule
            turnOnConfig = source
        }
    }

    /// Turn On after the preview: the listed items run without asking again.
    func confirmTurnOn() {
        guard let rule = draft, let shown = turnOnPreview, shown.ruleID == rule.id else { return }
        guard shown.folderState.problem == nil, rule.problems.isEmpty,
              rule == turnOnPreviewRule, turnOnConfig == config, draftBase == selectedRule else {
            // The conditions or actions changed after the list was made:
            // approving it would let the new rule act on the old list.
            cancelTurnOn()
            toast.show("The rule changed after the preview. Check the new list before turning it on.", tone: .warning)
            setEnabled(true)
            return
        }
        if rule != draftBase {
            draftBase = rule
            engine.update(rule)
        }
        let keys = Set(shown.willRun.map(\.id))
        engine.setRule(rule.id, enabled: true, approving: keys)
        cancelTurnOn()
        // Once it has run, the list says so.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refreshPreview() }
        let count = shown.willRun.count
        toast.show(count == 0 ? "“\(rule.name)” is on" : "“\(rule.name)” is on and handles \(count) \(count == 1 ? "item" : "items") now")
    }

    func cancelTurnOn() {
        turnOnTicket &+= 1
        turnOnPreview = nil
        turnOnPreviewRule = nil
        turnOnConfig = nil
    }

    // MARK: Preview and test

    func refreshPreview() {
        isPreviewDropped = false
        previewTask?.cancel()
        previewTicket &+= 1
        previewConfig = config
        guard let rule = draft else { preview = nil; previewRule = nil; previewLoading = false; return }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if FolderRulesPageSamples.enabled {
            previewRule = rule
            preview = FolderRulesPageSamples.preview(rule)
            previewLoading = false
            return
        }
#endif
        previewLoading = true
        previewTask = Task { [weak self] in
            guard let self else { return }
            let result = await engine.preview(rule)
            guard !Task.isCancelled, draft?.id == rule.id else { return }
            previewRule = rule
            preview = result
            previewLoading = false
        }
    }

    private var isResting = false
    private var dropWork: DispatchWorkItem?
    /// It is made again when the page comes back.
    private var isPreviewDropped = false

    /// The page is behind another, or its window is closed. 9.3.1: its list, up
    /// to 5,000 files with what would happen to each, goes after three minutes.
    /// It stayed for as long as AOM ran, and was old when the page came back.
    func rest() {
        isResting = true
        log.rest()
        dropWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                // Not from under a choice somebody made.
                guard let self, self.pickedPreviewItems.isEmpty, self.turnOnPreview == nil else { return }
                self.dropPreview()
            }
        }
        dropWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 180, execute: work)
    }

    func wake() {
        isResting = false
        dropWork?.cancel()
        dropWork = nil
        if isPreviewDropped { refreshPreview() }
    }

    func dropPreview() {
        guard preview != nil || previewLoading else { return }
        previewTask?.cancel()
        previewTicket &+= 1
        previewLoading = false
        preview = nil
        previewRule = nil
        isPreviewDropped = true
    }

    /// The picked items that would still run.
    var pickedItems: [FolderRulePreviewItem] {
        (preview?.willRun ?? []).filter { pickedPreviewItems.contains($0.id) }
    }

    func togglePicked(_ item: FolderRulePreviewItem) {
        guard item.state == .willRun else { return }
        if pickedPreviewItems.contains(item.id) { pickedPreviewItems.remove(item.id) } else { pickedPreviewItems.insert(item.id) }
    }

    func pickAll(_ on: Bool) {
        pickedPreviewItems = on ? Set((preview?.willRun ?? []).map(\.id)) : []
    }

    /// A preview refresh can reuse the same IDs with different files or steps.
    struct RunReview {
        let rule: FolderRule
        let items: [FolderRulePreviewItem]
        fileprivate let ticket: Int
        fileprivate var allWhenEmpty = false
    }

    func reviewPicked(allWhenEmpty: Bool = false) -> RunReview? {
        let all = allWhenEmpty && pickedPreviewItems.isEmpty
        let items = all ? (preview?.willRun ?? []) : pickedItems
        guard let rule = draft, FolderRulesPreviewFreshness.canRun(picked: items.count, loading: previewLoading, stale: isPreviewStale), !hasConflict, !engine.isRunning,
              rule.problems.isEmpty, preview?.folderState.problem == nil else { return nil }
        return RunReview(rule: rule, items: items, ticket: previewTicket, allWhenEmpty: all)
    }

    func runPicked(_ review: RunReview) {
        guard let current = reviewPicked(allWhenEmpty: review.allWhenEmpty), current.allWhenEmpty == review.allWhenEmpty, current.ticket == review.ticket,
              current.rule == review.rule, current.items == review.items else {
            toast.show("The preview or selection changed. Review it again.", tone: .warning)
            return
        }
        // A pause can land after Review opens. The engine owns that final
        // check. A rejection must not discard any checks or refresh the list.
        guard engine.runSelected(review.rule, items: review.items) else { return }
        pickedPreviewItems = []
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refreshPreview() }
    }

    private func prunePicked() {
        let live = Set((preview?.willRun ?? []).map(\.id))
        let kept = pickedPreviewItems.intersection(live)
        if kept != pickedPreviewItems { pickedPreviewItems = kept }
    }

    func test(_ file: URL) {
        guard let rule = draft else { return }
        testFile = file
        testResult = nil
        testing = true
        testTicket &+= 1
        let ticket = testTicket
        Task { [weak self] in
            guard let self else { return }
            let result = await engine.test(rule, file: file)
            // A newer file (or an edited rule) answers for itself.
            guard ticket == testTicket, testFile == file, draft?.id == rule.id else { return }
            testing = false
            testResult = result
            if result == nil { toast.show("“\(file.lastPathComponent)” can't be tested: rules skip hidden items and links.", tone: .warning) }
        }
    }

    func chooseTestFile() {
        let panel = AOMFilePicker.open(files: true, folders: true, multiple: false, directory: selectedFolder?.url, prompt: "Test")
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { self?.test(url) }
        }
        AOMOverlayActivation.beginSheet(panel, finish)
    }

    // MARK: Adding and removing

    func newRule(in folderID: UUID? = nil) {
        guard let id = folderID ?? targetFolder?.id else { addFolder(); return }
        let rule = engine.newRule(in: id)
        selection = .rule(rule.id)
        editingNewRule = rule.id
    }

    func add(_ template: FolderRuleTemplate) {
        guard let rule = engine.add(template) else { return }
        selection = .rule(rule.id)
        toast.show("Added “\(template.title)”. It stays off until you turn it on.")
    }

    func addFolder() {
        let panel = AOMFilePicker.open(files: false, folders: true, multiple: false, createsFolders: true,
                                       message: "Choose a folder for Folder Rules to watch.", prompt: "Watch Folder")
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { self?.addFolder(url) }
        }
        AOMOverlayActivation.beginSheet(panel, finish)
    }

    func addFolder(_ url: URL) {
        switch engine.addFolder(url) {
        case .success(let folder): selection = .folder(folder.id)
        case .failure(let failure): toast.show("Couldn't add “\(url.lastPathComponent)”: \(failure.message)", tone: .danger)
        }
    }

    /// Clears the activity list; Edit › Undo and the toast's Undo bring it back.
    func clearActivity(undoManager: UndoManager?) {
        var removed: [FolderRuleActivity] = []
        let change = AOMUndo.change("Clear Activity", undoManager: undoManager, perform: { [weak self] in
            removed = self?.engine.clearActivity() ?? []
        }, revert: { [weak self] in
            self?.engine.restoreActivity(removed)
        })
        toast.show("Activity cleared", tone: .neutral, actionTitle: "Undo", undoRegistered: undoManager != nil) { change.undo() }
    }

    func deleteRule(_ id: UUID, undoManager: UndoManager?) {
        guard let rule = config.rules.first(where: { $0.id == id }) else { return }
        var removed: (rule: FolderRule, index: Int)?
        let change = AOMUndo.change("Delete Rule", undoManager: undoManager, perform: { [weak self] in
            removed = self?.engine.delete(id)
            if self?.selection == .rule(id) { self?.selection = .folder(rule.folderID) }
        }, revert: { [weak self] in
            if let removed { self?.engine.restore(removed.rule, at: removed.index) }
            self?.selection = .rule(id)
        })
        toast.show("Deleted “\(rule.name)”", actionTitle: "Undo", undoRegistered: undoManager != nil) { change.undo() }
    }

    func removeFolder(_ id: UUID, undoManager: UndoManager?) {
        guard let folder = config.folder(id) else { return }
        var removed: (folder: FolderRuleFolder, index: Int, rules: [FolderRule])?
        let change = AOMUndo.change("Remove Folder", undoManager: undoManager, perform: { [weak self] in
            // Looked up while it is there: one of its rules may be the one chosen.
            let isChosen = self?.selectedFolder?.id == id
            removed = self?.engine.removeFolder(id)
            if isChosen { self?.selection = nil }
        }, revert: { [weak self] in
            if let removed { self?.engine.restoreFolder(removed.folder, at: removed.index, rules: removed.rules) }
            self?.selection = .folder(id)
        })
        let count = removed?.rules.count ?? 0
        toast.show("Stopped watching \(folder.name)" + (count > 0 ? " and removed \(count) \(count == 1 ? "rule" : "rules")" : ""),
                   actionTitle: "Undo", undoRegistered: undoManager != nil) { change.undo() }
    }

    func removeSelection(undoManager: UndoManager?) {
        switch selection {
        case .rule(let id): deleteRule(id, undoManager: undoManager)
        case .folder(let id): removeFolder(id, undoManager: undoManager)
        default: break
        }
    }

    func duplicateSelectedRule() {
        guard case .rule(let id) = selection, let copy = engine.duplicate(id) else { return }
        selection = .rule(copy.id)
    }

    func canMove(_ rule: FolderRule, by offset: Int) -> Bool {
        let peers = rules(in: rule.folderID)
        guard let position = peers.firstIndex(where: { $0.id == rule.id }) else { return false }
        return peers.indices.contains(position + offset)
    }

    func moveSelectedRule(by offset: Int) {
        guard let selectedRule else { return }
        move(selectedRule, by: offset)
    }

    func move(_ rule: FolderRule, by offset: Int) {
        guard !FolderRulesPageSamples.enabled, canMove(rule, by: offset) else { return }
        engine.move(rule.id, by: offset)
        // Precedence changes which rule handles a match first.
        if selectedFolder?.id == rule.folderID {
            cancelTurnOn()
            refreshPreview()
        }
    }

    // MARK: Activity

    func undo(_ entry: FolderRuleActivity) {
        engine.undo(entry.id)
    }

    static func logEntry(_ activity: FolderRuleActivity) -> AOMLogEntry {
        let tone: AOMTone
        switch activity.result {
        case .succeeded: tone = activity.undone ? .neutral : .success
        case .skipped: tone = .neutral
        case .failed: tone = .danger
        case .info: tone = .info
        }
        let title = activity.fileName.isEmpty ? activity.ruleName : activity.fileName
        let detail = activity.undone ? "Undone · " + activity.detail : activity.detail
        return AOMLogEntry(id: activity.id, date: activity.date, tone: tone, message: title, detail: detail,
                           source: activity.fileName.isEmpty ? nil : activity.ruleName)
    }
}

/// The activity as the page lists it. 9.2 (re-review 11-13): the days were
/// grouped, and each line's file looked for on the disk twice, whenever
/// anything about the rules changed.
@MainActor
final class FolderRulesActivityLog: ObservableObject {
    struct Day: Identifiable, Equatable {
        let day: Date
        var entries: [FolderRuleActivity]
        var id: Date { day }
    }

    /// Newest first, and so are their entries.
    @Published private(set) var days: [Day] = []
    /// The lines' files that are still where they went.
    @Published private(set) var present: Set<String> = []
    private var changes: AnyCancellable?
    private var look: Task<Void, Never>?

    /// While the page is in front.
    func follow(_ engine: FolderRulesEngine) {
        changes = engine.$activity.sink { [weak self] lines in MainActor.assumeIsolated { self?.show(lines) } }
    }

    func rest() { changes = nil }

    private func show(_ lines: [FolderRuleActivity]) {
        let calendar = Calendar.current
        let days = Dictionary(grouping: lines) { calendar.startOfDay(for: $0.date) }
            .map { Day(day: $0.key, entries: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }
        if days != self.days { self.days = days }
        let paths = Set(lines.compactMap(\.finalPath))
        look?.cancel()
        look = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { paths.filter(FolderRulesSafety.exists) }.value
            guard let self, !Task.isCancelled, found != self.present else { return }
            self.present = found
        }
    }
}

/// Workbench 2 (D27): whether a Folder Rules preview still describes the rule
/// being edited. Only what changes the answer counts — the folder, the match,
/// the conditions, the actions, subfolders, scan recognition and approval
/// policy — not the name or the on/off switch.
enum FolderRulesPreviewFreshness {
    static func isStale(previewFor made: FolderRule?, draft: FolderRule?) -> Bool {
        guard let made, let draft else { return false }
        guard made.id == draft.id else { return true }
        return made.folderID != draft.folderID || made.match != draft.match
            || made.conditions != draft.conditions || made.actions != draft.actions
            || made.includeSubfolders != draft.includeSubfolders || made.recognizesScans != draft.recognizesScans
            || made.runWithoutAsking != draft.runWithoutAsking
    }

    /// Run Selected: something picked, the preview current and not refreshing.
    static func canRun(picked: Int, loading: Bool, stale: Bool) -> Bool {
        picked > 0 && !loading && !stale
    }
}

/// Workbench 2 (D27): what each condition says about a tested item — it
/// matches, it doesn't, or the rule can't tell (a PDF whose text it can't
/// read) — and the item's overall verdict.
enum FolderRulesVerdict: Equatable {
    case match, noMatch, unknown

    var symbol: String { aomSymbolMetadata.symbol }

    private var aomSymbolMetadata: (symbol: String, spoken: String) {
        switch self {
        case .match: return ("checkmark.circle.fill", "matches")
        case .noMatch: return ("xmark.circle.fill", "doesn't match")
        case .unknown: return ("questionmark.circle.fill", "can't tell")
        }
    }

    var spoken: String { aomSymbolMetadata.spoken }

    /// One verdict per condition. A condition with no result, or one that
    /// reads a PDF's text while the item needs review, is unknown.
    static func conditions(_ conditions: [FolderRuleCondition], results: [Bool],
                           state: FolderRulePreviewItem.State) -> [FolderRulesVerdict] {
        let undecided: Bool
        if case .needsReview = state { undecided = true } else { undecided = false }
        return conditions.indices.map { index in
            if undecided && conditions[index].attribute == .pdfText { return .unknown }
            guard results.indices.contains(index) else { return .unknown }
            return results[index] ? .match : .noMatch
        }
    }

    /// The item as a whole.
    static func overall(_ state: FolderRulePreviewItem.State) -> FolderRulesVerdict {
        switch state {
        case .noMatch: return .noMatch
        case .needsReview: return .unknown
        default: return .match
        }
    }
}

private extension FolderRulesMessage.Tone {
    /// 7.54: the engine's tone (AOMCore) as the design token.
    var aomTone: AOMTone {
        switch self {
        case .success: return .success
        case .warning: return .warning
        case .danger: return .danger
        case .info: return .info
        }
    }
}
