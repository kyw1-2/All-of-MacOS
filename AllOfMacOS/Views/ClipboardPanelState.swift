import AOMCore
import AppKit
import SwiftUI

@MainActor
final class ClipboardPanelState: ObservableObject {
    /// ⌘C in the shelf copies and keeps the shelf open on purpose (Paste
    /// does the same) so several items can be copied in a row; the status
    /// says so, because every other capture surface closes after Copy.
    nonisolated static func multiCopyStatus(count: Int) -> String {
        "\(count == 1 ? "Copied" : "Copied \(count) items") — the shelf stays open for more. Return pastes, Esc closes."
    }
    @Published var query = "" {
        didSet { if query.isEmpty, thisBoardOnly { thisBoardOnly = false } }
    }
    /// What Undo Delete brought back.
    nonisolated static func restoredStatus(items: Int, boards: Int) -> String {
        let parts: [String?] = [boards == 0 ? nil : "\(boards.formatted()) pinboard\(boards == 1 ? "" : "s")", items == 0 ? nil : ClipWords.items(items)]
        let restored = parts.compactMap { $0 }.joined(separator: " and ")
        return restored.isEmpty ? "Nothing to restore." : "Restored \(restored)."
    }
    /// 7.22: secret items the user revealed in this panel session. Cleared
    /// when the panel closes, so nothing stays revealed by accident.
    @Published var revealedSecrets = Set<UUID>()

    /// The menu's checkmark: Paste Once or Never; a timed expiry has none.
    nonisolated static func lifetime(of entry: ClipboardEntry) -> ClipboardStore.Lifetime? {
        if entry.pastesOnce { return .pasteOnce }
        return entry.expiresAt == nil ? .never : nil
    }

    nonisolated static func lifetimeStatus(_ lifetime: ClipboardStore.Lifetime, count: Int) -> String {
        let subject = count == 1 ? "This item" : "\(count) items"
        switch lifetime {
        case .never: return "\(subject) now follow\(count == 1 ? "s" : "") the history limits."
        case .pasteOnce: return "\(subject) will be deleted after the next paste; ⌘Z brings \(count == 1 ? "it" : "them") back."
        default: return "\(subject) will be deleted \(lifetime.title.lowercased())."
        }
    }
    @Published var recentSearches: [String] = []
    func rememberSearch() {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        recentSearches.removeAll { $0 == value }
        recentSearches.insert(value, at: 0)
        recentSearches = Array(recentSearches.prefix(8))
    }
    @Published var kind: ClipboardEntry.Kind?
    @Published var source: String?
    @Published var board: UUID? {
        didSet { if oldValue != board, thisBoardOnly { thisBoardOnly = false } }
    }
    /// Narrow one search, not the saved preference or any other window.
    @Published private var thisBoardOnly = false
    @Published var recentDays = 0

    /// Toolbar filters are a layer on top of the query. Even a typed
    /// type:, from: or board: term belongs to the user's search, not that layer.
    var hasFacetFilters: Bool { kind != nil || source != nil || recentDays != 0 }

    enum SearchRelief: Equatable {
        case filters, search
        var title: String { self == .filters ? "Clear Filters" : "Clear Search" }
        var explanation: String {
            self == .filters ? "Remove type, app and date filters. Keep your search."
                : "Try different words or clear the search."
        }
    }

    /// Removing the narrower layer first never throws away a typed query.
    var searchRelief: SearchRelief? {
        if hasFacetFilters { return .filters }
        return query.isEmpty ? nil : .search
    }

    func clear(_ layer: SearchRelief) {
        switch layer {
        case .filters:
            kind = nil
            source = nil
            recentDays = 0
        case .search:
            query = ""
        }
    }

    /// Programmatic full reset; a board is a location, not a filter.
    func clearLibraryFilters() {
        clear(.search)
        clear(.filters)
    }

    @Published var selected = Set<UUID>()
    @Published var focusedID: UUID?
    @Published var keyboardScrollTarget: UUID?
    private var selectionAnchor: UUID?
    @Published var searchFieldActive = false
    @Published var filtersExpanded = false
    @Published var commandHeld = false
    /// Cards currently on screen, for ⌘1–9. Scrolling changes this constantly;
    /// it only needs to re-render the panel while ⌘ badges are showing, so
    /// changes are published only then (the next ⌘ press reads the latest).
    var visibleCardIDs: [UUID] = [] {
        didSet { if commandHeld, visibleCardIDs != oldValue { objectWillChange.send() } }
    }
    func setCommandHeld(_ held: Bool) { if commandHeld != held { commandHeld = held } }
    private var stackGeneration: UInt64 = 0
    @Published var stack: [UUID] = [] {
        didSet {
            stackGeneration &+= 1
            // Collecting again after a finished batch starts a fresh meter.
            if oldValue.isEmpty && !stack.isEmpty { resetStackProgress() }
        }
    }
    /// 8.16 (N08): holding a dragged card over a pinboard opens it.
    let spring = AOMSpringLoader()
    /// 8.16 (N06): the runbook this stack is a copy of, for its step labels.
    @Published var stackRunbook: PasteRunbookRun?
    @Published private(set) var stackCompleted = 0
    @Published private(set) var stackReceipt: ClipboardStackReceipt?
    @Published var stackNotice = ""
    var stackOrder: ClipboardStackOrder { .init(ids: stack, reversed: stackReversed, generation: stackGeneration) }

    /// Adding a selection, collecting copies and taking over ⌘V are three
    /// independent actions. Only the session's explicit switch may arm ⌘V.
    enum StackRouting: Equatable { case manual, enabled, unavailable }
    @Published private(set) var stackRouting: StackRouting = .manual

    func setStackRouting(_ enable: Bool, start: () -> Bool, stop: () -> Void) {
        if !enable {
            stackRouting = .manual
            stop()
        } else if stackRouting != .enabled {
            stackRouting = start() ? .enabled : .unavailable
            if stackRouting == .unavailable { stop() }
        }
    }

    func shouldRouteStackPaste(stackVisible: Bool, historyVisible: Bool, externalTarget: Bool) -> Bool {
        stackRouting == .enabled && stackVisible && !historyVisible && externalTarget && !stack.isEmpty
    }

    func queueSelection(_ ids: [UUID]) {
        var queued = Set(stack)
        let additions = ids.filter { queued.insert($0).inserted }
        if !additions.isEmpty { stack.append(contentsOf: additions) }
    }

    func collectStackCopy(_ id: UUID) {
        if stackMode { stack.append(id) }
    }

    func isCurrentStackRequest(_ entry: ClipboardEntry, order: ClipboardStackOrder,
                               in entries: [ClipboardEntry], now: Date = Date()) -> Bool {
        guard stackOrder == order, nextStackID == entry.id else { return false }
        return entries.contains {
            $0.id == entry.id && $0.contentVersion == entry.contentVersion &&
                $0.pastesOnce == entry.pastesOnce && $0.expiresAt == entry.expiresAt && !$0.hasExpired(at: now)
        }
    }

    func resetStackProgress() {
        stackGeneration &+= 1
        stackRunbook = nil
        stackCompleted = 0
        stackReceipt = nil
        stackNotice = ""
    }

    func pruneStack(in entries: [ClipboardEntry], now: Date = Date()) {
        if let receipt = stackReceipt, !receipt.available(in: entries, now: now) { stackReceipt = nil }
        guard !stack.isEmpty else { return }
        let live = Set(entries.lazy.filter { !$0.hasExpired(at: now) }.map(\.id))
        if stack.contains(where: { !live.contains($0) }) { stack.removeAll { !live.contains($0) } }
    }

    @discardableResult
    func editStack(_ edit: ClipboardStackOrder.Edit, at index: Int, expected: ClipboardStackOrder) -> Bool {
        guard expected == stackOrder, let updated = expected.editing(edit, at: index) else { return false }
        stack = updated
        return true
    }

    /// A disappearing row must not turn a click on it into a paste of
    /// something else. Shortcuts without a row use the current live head.
    func stackHead(in entries: [ClipboardEntry], expected: ClipboardStackOrder? = nil,
                   displayed: ClipboardEntry? = nil) -> ClipboardEntry? {
        if let expected, expected != stackOrder { return nil }
        pruneStack(in: entries)
        guard let id = nextStackID, let entry = entries.first(where: { $0.id == id }) else { return nil }
        if let displayed, !isCurrentStackRequest(displayed, order: stackOrder, in: [entry]) { return nil }
        return entry
    }

    func completeStackItem(_ entry: ClipboardEntry, expected: ClipboardStackOrder) {
        guard stackOrder == expected, nextStackID == entry.id else { return }
        if entry.pastesOnce { stack.removeAll { $0 == entry.id } }
        else if stackReversed { stack.removeLast() } else { stack.removeFirst() }
        stackCompleted += 1
        stackReceipt = ClipboardStackReceipt(entry)
        stackNotice = ""
    }

    @discardableResult
    func putBack(_ receipt: ClipboardStackReceipt, in entries: [ClipboardEntry]) -> Bool {
        guard stackReceipt == receipt, receipt.available(in: entries) else { return false }
        let completed = stackCompleted
        if stackReversed { stack.append(receipt.id) } else { stack.insert(receipt.id, at: 0) }
        stackCompleted = max(0, completed - 1)
        stackReceipt = nil
        stackNotice = ""
        return true
    }

    @Published var stackMode = false
    /// Paste Stack direction toggle: newest copy first when true.
    @Published var stackReversed = UserDefaults.standard.bool(forKey: "AOMPasteStackReversed") {
        didSet {
            stackGeneration &+= 1
            UserDefaults.standard.set(stackReversed, forKey: "AOMPasteStackReversed")
        }
    }
    /// The item that ⌘V / Paste Next will deliver, honoring the direction.
    var nextStackID: UUID? { stackReversed ? stack.last : stack.first }
    /// A direction change while dragging invalidates the drop, too.
    func reorderStack(from source: Int, before target: Int, expected: ClipboardStackOrder) {
        guard expected == stackOrder, stack.indices.contains(source), stack.indices.contains(target), source != target else { return }
        var updated = stack
        let moved = updated.remove(at: source)
        let destination = target - (source < target ? 1 : 0) + (stackReversed ? 1 : 0)
        updated.insert(moved, at: min(max(0, destination), updated.count))
        stack = updated
    }
    /// Multi-item deletes ask first, like Paste's "Delete selected items?".
    @Published var pendingDeletion: [UUID] = []
    @Published var status = ""
    @Published var searchFocusToken = UUID()
    @Published var searchExpanded = false
    @Published var editor: ClipboardEditorRequest?
    @Published var preview: ClipboardEntry?
    @Published var editingTitleID: UUID?
    /// A card asked to rename its title in place (Rename in the card menu,
    /// ⌘R on the selection), Paste-style; the card clears it when it starts.
    @Published var renameRequestID: UUID?
    /// Intelligent Clipboard picks for the current destination, best first.
    /// Shown at the front of Clipboard History when no search or filter is on.
    @Published var suggestedIDs: [UUID] = []

    /// Date filter codes: 0 any, 1 today, -1 yesterday, -7 this week,
    /// -14 last week, N > 1 the last N days (Paste's Date filter section).
    static let dateFilters: [(code: Int, title: String)] = [
        (1, "Today"), (-1, "Yesterday"), (-7, "This Week"), (-14, "Last Week"), (30, "Last 30 Days"),
    ]
    static func dateFilterTitle(_ code: Int) -> String {
        dateFilters.first { $0.code == code }?.title ?? (code > 1 ? "Last \(code) Days" : "Any Time")
    }

    static func dateRange(for code: Int, now: Date = Date(),
                          calendar: Calendar = .current) -> (since: Date?, before: Date?) {
        let today = calendar.startOfDay(for: now)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        switch code {
        case 0: return (nil, nil)
        case 1: return (today, nil)
        case -1: return (calendar.date(byAdding: .day, value: -1, to: today), today)
        case -7: return (weekStart, nil)
        case -14: return (calendar.date(byAdding: .day, value: -7, to: weekStart), weekStart)
        default: return (calendar.date(byAdding: .day, value: -(max(code, 1) - 1), to: today), nil)
        }
    }

    private struct ResultsKey: Equatable {
        let store: ObjectIdentifier, revision: Int, query: String, kind: ClipboardEntry.Kind?
        let source: String?, board: UUID?, recentDays: Int, day: Date, suggested: [UUID]
        let concealSecrets: Bool, revealedSecrets: Set<UUID>
    }
    private var resultsCache: (key: ResultsKey, page: ClipboardResultSnapshot)?
    var displayedIDs: [UUID] { isSearchPending ? [] : (resultsCache?.page.ids ?? []) }

    /// 9.3.1: the list last shown goes with a shelf that is closed for good;
    /// it is found again when it is asked for. It kept a copy of the history
    /// as it was then, deleted items included.
    func forgetResults() {
        searchTask?.cancel()
        searchTask = nil
        pendingSearchKey = nil
        selectionAfterSearch = nil
        resultsCache = nil
    }

    /// A query, or a filter chosen while the search is open.
    var isSearching: Bool {
        !query.isEmpty || (searchExpanded && (kind != nil || source != nil || recentDays != 0))
    }

    /// The pinboard results are limited to. Paste searches every list from
    /// any pinboard ("search looks across all of your lists rather than
    /// filtering the one you're in"); AOM does too unless the user turned
    /// that off. A typed `board:` filter still narrows the results.
    func scopeBoard(in store: ClipboardStore) -> UUID? {
        isSearching && !thisBoardOnly && store.settings.searchesAllLists ? nil : board
    }

    func setBoardOnly(_ only: Bool, expecting id: UUID, in store: ClipboardStore) {
        guard board == id, !query.isEmpty, store.settings.searchesAllLists,
              store.boards.contains(where: { $0.id == id }), only != thisBoardOnly else { return }
        thisBoardOnly = only
    }

    /// True while results come from every list although a pinboard is open.
    func searchesAllLists(in store: ClipboardStore) -> Bool {
        board != nil && scopeBoard(in: store) == nil
    }

    private func resultsKey(_ store: ClipboardStore) -> ResultsKey {
        ResultsKey(store: ObjectIdentifier(store), revision: store.revision, query: query, kind: kind,
                   source: source, board: scopeBoard(in: store), recentDays: recentDays,
                   // 9.3.1: suggestions lead the history, never a search: one that
                   // the shelf opened with was thrown away and run again for them.
                   day: Calendar.current.startOfDay(for: Date()), suggested: query.isEmpty ? suggestedIDs : [],
                   concealSecrets: ClipboardPreferences.shared.concealSecrets, revealedSecrets: revealedSecrets)
    }

    /// 7.22: the words after a leading "~" (or "의미:"/"meaning:"), when the query
    /// asks to search by meaning.
    nonisolated static func meaningQuery(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard let prefix = meaningPrefix(of: trimmed) else { return nil }
        let rest = trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }

    /// The prefixes that ask for a search by meaning; "~" is what the switch writes.
    nonisolated static let meaningPrefixes = ["~", "meaning:", "의미:"]

    nonisolated private static func meaningPrefix(of trimmed: String) -> String? {
        let lowered = trimmed.lowercased()
        return meaningPrefixes.first { lowered.hasPrefix($0) }
    }

    /// 7.40: the search field's By Meaning switch is on (also while the words
    /// after "~" are still empty). Reads the query as `meaningQuery` does.
    nonisolated static func asksForMeaning(_ query: String) -> Bool {
        meaningPrefix(of: query.trimmingCharacters(in: .whitespaces)) != nil
    }

    /// 7.40: the switch adds or removes the "~" in front of the query, the
    /// same prefix the field always understood when typed.
    nonisolated static func togglingMeaning(_ query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard let prefix = meaningPrefix(of: trimmed) else { return "~ " + trimmed }
        return trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
    }

    /// Memoised per store revision and filter state: the panel, every card and
    /// the key handler ask for this many times per update.
    func results(in store: ClipboardStore) -> [ClipboardEntry] {
        results(in: store, key: resultsKey(store)).entries
    }

    private func results(in store: ClipboardStore, key: ResultsKey) -> ClipboardResultSnapshot {
        if let resultsCache, resultsCache.key == key { return resultsCache.page }
        let range = Self.dateRange(for: recentDays)
        var value = store.filtered(query: query, kind: kind, source: source,
                                   board: key.board, since: range.since)
        if let before = range.before { value.removeAll { $0.lastCopiedAt >= before } }
        if !suggestedIDs.isEmpty, board == nil, query.isEmpty, kind == nil, source == nil, recentDays == 0 {
            value = Self.promoting(suggestedIDs, in: value)
        }
        let page = ClipboardResultSnapshot(value, revision: key.revision)
        resultsCache = (key, page)
        return page
    }

    private var searchTask: Task<Void, Never>?
    private var pendingSearchKey: ResultsKey?
    private var selectionAfterSearch: (key: ResultsKey, index: Int)?
    @Published private var searchCompletion = 0
    var isSearchPending: Bool { pendingSearchKey != nil }

    /// UI-only search path. Full text matching never runs in a view body or a
    /// key handler. An obsolete search cannot restore its results/selection.
    func displayedResults(in store: ClipboardStore) -> [ClipboardEntry] {
        displayedSnapshot(in: store)?.entries ?? []
    }

    /// Pending work has no selectable page, even if a prior result is cached.
    func displayedSnapshot(in store: ClipboardStore) -> ClipboardResultSnapshot? {
        let key = resultsKey(store)
        // A neighbour was requested for a particular list. After a reset,
        // retyping the same query must not resurrect that old selection.
        if let pending = selectionAfterSearch, pending.key != key { selectionAfterSearch = nil }
        if query.isEmpty {
            searchTask?.cancel(); searchTask = nil; pendingSearchKey = nil
            return results(in: store, key: key)
        }
        if let resultsCache, resultsCache.key == key {
            searchTask?.cancel(); searchTask = nil; pendingSearchKey = nil
            return resultsCache.page
        }
        if pendingSearchKey != key {
            searchTask?.cancel()
            pendingSearchKey = key
            let snapshot = store.visibleEntries(revealing: key.board), boards = store.boards
            let range = Self.dateRange(for: recentDays)
            // 7.23 (7.22 open item): a hidden secret is not found by typing
            // part of its value — the card stayed hidden but still showed up
            // as a match, which told an onlooker the text was there. It is
            // still found by app, type, pinboard, date or `is:secret`.
            // 7.40.1: the same rule for a search by meaning. 9.2: asked of the
            // verdicts already made, not worked out again for every letter.
            let classOf = ClipboardIntelligence.shared.verdictLookup()
            let isSecret: @Sendable (ClipboardEntry) -> Bool = { classOf($0) == .secret }
            let hidden: @Sendable (ClipboardEntry) -> Bool = { entry in
                key.concealSecrets && !key.revealedSecrets.contains(entry.id) && isSecret(entry)
            }
            let inFilters: @Sendable (ClipboardEntry) -> Bool = { entry in
                (key.kind == nil || entry.kind == key.kind) &&
                (key.source == nil || entry.sourceBundleID == key.source || entry.sourceName == key.source) &&
                (key.board == nil || entry.pinboardIDs.contains(key.board!)) &&
                (range.since == nil || entry.lastCopiedAt >= range.since!) &&
                (range.before == nil || entry.lastCopiedAt < range.before!)
            }
            // 7.22: "~ words" searches by meaning (on-device sentence
            // embeddings), within the same kind, app, pinboard and date
            // filters. 7.40.1: in this background task like a plain search;
            // it ranked up to 5,000 items on the main thread on every key.
            if let meaning = Self.meaningQuery(query) {
                searchTask = Task.detached(priority: .userInitiated) { [weak self, weak store] in
                    let scope = ClipboardStore.ordered(snapshot.filter(inFilters), board: key.board, boards: boards)
                    guard !Task.isCancelled,
                          let ranked = ClipboardMeaningIndex.shared.rank(meaning, in: scope, hidden: hidden, isSecret: isSecret),
                          !Task.isCancelled else { return }
                    await MainActor.run { self?.finishSearch(key, ranked, store: store) }
                }
                return nil
            }
            searchTask = Task.detached(priority: .userInitiated) { [weak self, weak store] in
                let search = ClipboardSearchQuery(key.query, boards: boards)
                var matches: [ClipboardEntry] = []
                for entry in snapshot {
                    guard !Task.isCancelled else { return }
                    if inFilters(entry) && search.matches(entry, boards: boards, contentHidden: hidden, isSecret: isSecret) {
                        matches.append(entry)
                    }
                }
                guard !Task.isCancelled else { return }
                let found = ClipboardStore.ordered(matches, board: key.board, boards: boards)
                await MainActor.run { self?.finishSearch(key, found, store: store) }
            }
        }
        return nil
    }

    /// A finished background search, kept only while it is still the one
    /// asked for (the query, filters and history unchanged).
    private func finishSearch(_ key: ResultsKey, _ found: [ClipboardEntry], store: ClipboardStore?) {
        guard let store, pendingSearchKey == key, resultsKey(store) == key else { return }
        resultsCache = (key, ClipboardResultSnapshot(found, revision: key.revision))
        pendingSearchKey = nil
        if let pending = selectionAfterSearch, pending.key == key {
            selectionAfterSearch = nil
            selectNeighbor(at: pending.index, from: found)
        }
        searchCompletion &+= 1
    }

    func selectNeighbor(at index: Int, in store: ClipboardStore) {
        let current = displayedResults(in: store)
        if let pendingSearchKey { selectionAfterSearch = (pendingSearchKey, index) }
        else { selectNeighbor(at: index, from: current) }
    }

    private func selectNeighbor(at index: Int, from entries: [ClipboardEntry]) {
        guard !entries.isEmpty else { return }
        let next = entries[min(max(0, index), entries.count - 1)]
        select(next.id, in: entries)
        keyboardScrollTarget = next.id
    }

    /// Moves the suggested entries to the front, in suggestion order.
    static func promoting(_ ids: [UUID], in entries: [ClipboardEntry]) -> [ClipboardEntry] {
        let picked = ids.compactMap { id in entries.first { $0.id == id } }
        guard !picked.isEmpty else { return entries }
        let set = Set(picked.map(\.id))
        return picked + entries.filter { !set.contains($0.id) }
    }

    func quickPasteIDs(in store: ClipboardStore) -> [UUID] {
        let visible = Set(visibleCardIDs)
        // Stop at nine; mapping/filtering all 10,000 clips on every modifier
        // event made the shortcut badges needlessly scale with history size.
        return Array(displayedResults(in: store).lazy.map(\.id)
            .filter { visible.isEmpty || visible.contains($0) }.prefix(9))
    }

    /// The selected items, in the order they are shown.
    func selectedIDs(in store: ClipboardStore) -> [UUID] {
        guard !selected.isEmpty, let page = displayedSnapshot(in: store) else { return [] }
        // 9.2: one is looked up; the whole history was gone through for each key.
        if selected.count == 1, let only = selected.first { return page.index(of: only) == nil ? [] : [only] }
        return page.ids.filter { selected.contains($0) }
    }

    /// Keep pinboard tab changes atomic, without leaving stale selection
    /// attached to clips from the previously displayed collection.
    func selectBoard(_ id: UUID?) {
        board = id
        clearSelection()
    }

    /// 8.9 (R-240): a search, type, app, date or pinboard filter is on.
    var isFiltering: Bool {
        !query.isEmpty || kind != nil || source != nil || board != nil || recentDays != 0
    }

    /// 8.9 (R-240): from a filtered result, show the item in the whole
    /// history, among what was copied before and after it.
    func showInHistory(_ id: UUID) {
        query = ""; kind = nil; source = nil; recentDays = 0
        board = nil
        clearSelection()
        selected = [id]
        selectionAnchor = id
        focusedID = id
        keyboardScrollTarget = id
    }

    func clearSelection() {
        selectionAfterSearch = nil
        if preview != nil { preview = nil }
        if !selected.isEmpty { selected.removeAll() }
        if focusedID != nil { focusedID = nil }
        if keyboardScrollTarget != nil { keyboardScrollTarget = nil }
        selectionAnchor = nil
    }

    func select(_ id: UUID, in entries: [ClipboardEntry], extend: Bool = false, toggle: Bool = false) {
        guard let next = entries.firstIndex(where: { $0.id == id }) else { return }
        if extend, let anchor = selectionAnchor,
           let start = entries.firstIndex(where: { $0.id == anchor }) {
            selected = Set(entries[min(start, next)...max(start, next)].map(\.id))
        } else if toggle {
            if !selected.insert(id).inserted { selected.remove(id) }
            selectionAnchor = id
        } else {
            selected = [id]
            selectionAnchor = id
        }
        let focus = selected.contains(id) ? id : entries.first(where: { selected.contains($0.id) })?.id
        if focusedID != focus { focusedID = focus }
        if searchFieldActive { searchFieldActive = false }
    }

    func selectAll(in entries: [ClipboardEntry]) {
        selected = Set(entries.map(\.id))
        selectionAnchor = entries.first?.id
        focusedID = entries.first?.id
    }

    func showIn(_ board: UUID?, entryID: UUID) {
        query = ""
        kind = nil
        source = nil
        recentDays = 0
        searchExpanded = false
        filtersExpanded = false
        selectBoard(board)
        selected = [entryID]
        focusedID = entryID
        selectionAnchor = entryID
        // The shelf is rebuilt for the new list first; scroll once it exists.
        DispatchQueue.main.async { [weak self] in self?.keyboardScrollTarget = entryID }
    }

    /// Where ⌘G takes an item (Paste's "jump to where an item lives"): its
    /// pinboard when it is pinned and not already shown there, otherwise
    /// Clipboard History.
    static func home(of entry: ClipboardEntry, viewing board: UUID?, searching: Bool,
                     boards: [ClipboardPinboard]) -> UUID? {
        let pinned = boards.map(\.id).filter(entry.pinboardIDs.contains)
        if let board, !searching, entry.pinboardIDs.contains(board) { return nil }
        return pinned.first
    }

    /// Paste's Show In menu: the lists an item lives in other than the one on
    /// screen. Search results are not a list, so a search offers them all.
    static func showInTargets(for entry: ClipboardEntry, viewing board: UUID?, searching: Bool,
                              boards: [ClipboardPinboard]) -> [UUID?] {
        let lists: [UUID?] = [nil] + boards.map(\.id).filter(entry.pinboardIDs.contains).map(Optional.some)
        guard !searching else { return lists }
        return lists.filter { $0 != board }
    }
}

struct ClipboardEditorRequest: Identifiable {
    enum Operation { case renameEntry(UUID), editEntry(UUID), newText, newBoard, renameBoard(UUID) }
    let id = UUID()
    var operation: Operation
    var title: String
    var text: String
    /// They go onto the new pinboard.
    var pins: Set<UUID> = []

    var isTextEditor: Bool {
        switch operation {
        case .editEntry, .newText: return true
        default: return false
        }
    }
}

/// Paste-inspired contextual shortcuts, isolated for deterministic tests.
/// A user must explicitly select a card before Space or Command-E is handled.
enum ClipboardHistoryKeyboard {
    enum Action: Equatable { case preview, edit, rename }

    static func selectionAction(keyCode: UInt16, characters: String?,
                                modifiers: NSEvent.ModifierFlags) -> Action? {
        let blocked: NSEvent.ModifierFlags = [.option, .control]
        guard modifiers.intersection(blocked).isEmpty else { return nil }
        if keyCode == 49, !modifiers.contains(.command) { return .preview }
        guard modifiers.contains(.command), !modifiers.contains(.shift) else { return nil }
        // Hardware key codes survive Korean and other IME composition.
        if keyCode == 16 { return .preview } // ANSI Y: Quick Look, as everywhere
        if keyCode == 14 { return .edit }   // ANSI E
        if keyCode == 15 { return .rename } // ANSI R
        switch characters?.lowercased() {
        case "e": return .edit
        case "r": return .rename
        default: return nil
        }
    }
}
