import AOMCore
import AppKit
import Combine
import SwiftUI

/// What the clipboard shows when it has nothing to list. A storage failure
/// comes before "empty": until 3.3.1 a locked login Keychain or an unreadable
/// archive looked exactly like an empty history ("Your Clipboard Is Empty"),
/// which reads as "my history was deleted" (audit 2026-10-28 F08). The
/// three cases — a really empty history, a Keychain that is not available
/// yet, and a damaged archive — each say something different.
enum ClipboardEmptyContent: Equatable {
    case loading
    /// `ClipboardStore.StorageStatus.transientFailure`: retried automatically.
    case keychainUnavailable
    /// `ClipboardStore.StorageStatus.unreadableArchive`: waits for the user.
    case unreadableArchive
    case empty(paused: Bool)

    static func resolve(isLoading: Bool, storage: ClipboardStore.StorageStatus, paused: Bool) -> ClipboardEmptyContent {
        switch storage {
        case .transientFailure: return .keychainUnavailable
        case .unreadableArchive: return .unreadableArchive
        case .ok: return isLoading ? .loading : .empty(paused: paused)
        }
    }

    var isStorageProblem: Bool { self == .keychainUnavailable || self == .unreadableArchive }

    /// 7.34 (UX-03): the lock in one line each — why, and when AOM asks again.
    static let lockReason = "History is locked. New copies are only in memory."
    static let lockRetryTimes = "AOM retries Keychain access on unlock, wake or reopening Clipboard."

    var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, systemImage: String) {
        switch self {
        case .loading: return ("Unlocking Clipboard History", "lock")
        case .keychainUnavailable: return ("Clipboard History Is Locked", "lock.trianglebadge.exclamationmark")
        case .unreadableArchive: return ("Clipboard History Can't Be Read", "exclamationmark.triangle")
        case .empty: return ("Your Clipboard Is Empty", "doc.on.clipboard")
        }
    }

    var systemImage: String { aomTitleMetadata.systemImage }

    var message: String {
        switch self {
        case .loading:
            return "If a Keychain prompt appears, check that All of MacOS is requesting access."
        case .keychainUnavailable:
            return "Your saved history and pinboards are unchanged. New copies stay in memory until AOM can save them. Choose Try Again to request Keychain access now, or wait until you unlock your Mac."
        case .unreadableArchive:
            return "The saved history file could not be decoded, so AOM stopped saving to protect it. The file has not been changed. Recover Storage keeps it under a new name and starts a new history."
        case .empty(let paused):
            return paused ? "History is paused. Resume to keep what you copy."
                : "Copy text, links, colors, images or files and they appear here — searchable, pinnable and encrypted on this Mac."
        }
    }

    /// The shorter line for the ⇧⌘V shelf.
    var compactMessage: String {
        switch self {
        case .loading: return message
        case .keychainUnavailable: return "History is locked. New copies are only in memory. AOM retries Keychain access on unlock or wake."
        case .unreadableArchive: return "The history file can't be read. It is kept unchanged; recover it in Clipboard Settings."
        case .empty(let paused):
            return paused ? "Clipboard history is paused. Resume it from the ⋯ menu (⌘T)."
                : "Copy text, links, images or files to keep them here."
        }
    }
}

/// Images already have dimensions from the thumbnail. Never decode another
/// 1,200-pixel copy just to build a label.
enum ClipboardReadingPlan {
    static func requestsSummary(kind: ClipboardEntry.Kind, detailsVisible: Bool,
                                immediateCount: Int? = nil) -> Bool {
        kind != .image && (detailsVisible || (kind == .text && immediateCount == nil))
    }
}

/// Follow only the master switch; observing AppState directly would refresh
/// the entire library for unrelated editor, preset and display changes.
@MainActor
private final class ClipboardLibraryEngine: ObservableObject {
    @Published private(set) var enabled = false

    init() {
        guard let app = AppState.current else { return }
        app.$globalEnabled.removeDuplicates().assign(to: &$enabled)
    }
}

/// An already-visible action can outlive a payload edit, a Pin → Unpin
/// transition in another window or a changed expiration. Keep no clip data.
struct ClipboardLibraryIntent: Equatable {
    let id: UUID
    let version: UUID
    let boards: Set<UUID>
    let expires: Date?
    let pastesOnce: Bool

    init(_ entry: ClipboardEntry) {
        id = entry.id
        version = entry.contentVersion
        boards = entry.pinboardIDs
        expires = entry.expiresAt
        pastesOnce = entry.pastesOnce
    }

    func resolve(_ current: ClipboardEntry?, matchingBoards: Bool = false, now: Date = Date()) -> ClipboardEntry? {
        guard let current, current.id == id, current.contentVersion == version,
              current.expiresAt == expires, current.pastesOnce == pastesOnce, !current.hasExpired(at: now),
              !matchingBoards || current.pinboardIDs == boards else { return nil }
        return current
    }

    @MainActor
    func write(to store: ClipboardStore, plainText: Bool = false, recipe: ClipboardRewrite? = nil, playSound: Bool = true,
               current: @MainActor () -> ClipboardEntry?) async throws -> String {
        var title = ""
        _ = try await Self.commit([self], to: store, plainText: plainText, recipe: recipe, playSound: playSound, current: { _ in current() }) { live in
            title = String(live[0].title.prefix(40))
        }
        return title
    }

    /// Several at once, in the order they are given: words under one another,
    /// files and pictures as they are. What was copied, for the notice.
    @MainActor
    static func write(_ clips: [Self], to store: ClipboardStore, plainText: Bool = false, recipe: ClipboardRewrite? = nil,
                      playSound: Bool = true, current: @MainActor (UUID) -> ClipboardEntry?) async throws -> String {
        var title = ""
        _ = try await commit(clips, to: store, plainText: plainText, recipe: recipe, playSound: playSound, current: current) { live in
            title = live.count == 1 ? "“\(live[0].title.prefix(40))”" : ClipWords.items(live.count)
        }
        return title
    }

    /// For paste delivery, return the store's exact committed change count.
    /// Don't classify or retain a title that won't be shown.
    @MainActor
    func writeVersion(to store: ClipboardStore, plainText: Bool = false, playSound: Bool = false,
                      current: @MainActor () -> ClipboardEntry?) async throws -> Int {
        try await Self.commit([self], to: store, plainText: plainText, recipe: nil, playSound: playSound, current: { _ in current() }) { _ in }
    }

    /// The caller owns visibility, selection and page generation. Ask for its
    /// current target both on task entry and after background preparation.
    /// A successful write can then reorder the list; the store's subsequent
    /// Paste Once hook belongs to that write, not to a new selection.
    @MainActor
    private static func commit(_ clips: [Self], to store: ClipboardStore, plainText: Bool, recipe: ClipboardRewrite?, playSound: Bool,
                               current: @MainActor (UUID) -> ClipboardEntry?,
                               onAdmission: @MainActor ([ClipboardEntry]) -> Void) async throws -> Int {
        @MainActor func live() -> [ClipboardEntry]? {
            var found: [ClipboardEntry] = []
            for clip in clips {
                guard let entry = clip.resolve(current(clip.id)) else { return nil }
                found.append(entry)
            }
            return found.isEmpty ? nil : found
        }
        try Task.checkCancellation()
        guard !PresetManager.isUIPreview, live() != nil else { throw CancellationError() }
        var admitted = false
        return try await store.writeAsync(entryIDs: clips.map(\.id), plainText: plainText, recipe: recipe, playSound: playSound,
            shouldCommit: {
                if admitted { return true }
                guard let live = live() else { return false }
                onAdmission(live)
                admitted = true
                return true
            })
    }
}

/// Clipboard library: the full, searchable history and pinboards in the main
/// window (the ⇧⌘V shelf is the quick-paste surface). One search field,
/// pinboard tabs, filter menus and an adaptive card grid whose
/// image thumbnails decode off the main thread.
struct ClipboardStudioView: View {
    /// Observed through `observation` (survey 09-1): a copy made while the page
    /// is hidden or the window is closed filters no list until it is seen again.
    private let store = ClipboardStore.shared
    @StateObject private var observation = AOMPageObservation([ClipboardStore.shared.aomChanges, ClipboardPreferences.shared.aomChanges,
                                                                  PasteRecipeStore.shared.aomChanges])
    @StateObject private var engine = ClipboardLibraryEngine()
    @StateObject private var search = ClipboardPanelState()
    // 7.66 (redesign P0): a list with the item beside it by default, as Notes
    // and Mail; a saved Gallery choice stays, and the toolbar switches both.
    @AppStorage("AOMClipboardGridLayout") private var gridLayout = false
    @AppStorage("AOMClipboardHistoryGrouping") private var historyGrouping = ClipboardLibraryAge.oneDay
    @State private var ageCache = ClipboardLibraryAgeCache()
    @State private var calendarDay = Date()
    /// What is chosen. The first item, which the list shows by itself while
    /// nothing is, isn't: no command is about it.
    @State private var selection = AOMListSelection<UUID>()
    @Environment(\.aomPageActivity) private var pageActivity
    @FocusState private var galleryFocused: Bool
    @FocusState private var listFocused: Bool
    @State private var boardCounts: [UUID: Int] = [:]
    @State private var pinnedCount = 0
    @State private var sources: [ClipboardStore.AppSource] = []
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var showingSettings = false
    @State private var showingNewBoardSheet = false
    @State private var pendingHistoryErase: ClipboardStore.HistoryEraseReview?
    @State private var showingRecoverConfirmation = false
    @State private var newBoardName = ""
    @State private var newBoardColor = "blue"
    /// A pinboard awaiting the same delete-items-too choice as the shelf.
    @State private var boardPendingDeletion: ClipboardStore.BoardDeletionReview?
    @StateObject private var toast = AOMToastModel()
    /// List + detail (design-3.4.0 b.2): the list column's width.
    /// 9.4: a key of its own; the width kept before was for one-line rows.
    @AOMStoredWidth("AOMClipboardItemsWidth") private var listWidth: Double = AOMSize.clipListIdeal
    /// Workbench 2 (D15, D09): the selected item's details in a trailing
    /// inspector when the window has room; in the detail otherwise.
    private struct CopyReview: Identifiable {
        let id = UUID()
        let entries: [ClipboardLibraryIntent]
        let recipe: ClipboardRewrite
        let original: String
        let result: String
    }
    @State private var copyReview: CopyReview?
    @AppStorage("AOMClipboardInspector") private var showsInspector = false
    @State private var inspectorBeside = false
    /// D16: the pinboard and type the library was narrowed to, kept across
    /// the page being rebuilt (LRU eviction, relaunch). The search text isn't.
    @AppStorage("AOMClipboardLibraryBoard") private var savedBoard = ""
    @AppStorage("AOMClipboardLibraryKind") private var savedKind = ""
    @Environment(\.undoManager) private var undoManager
    @State private var showingNewTextSheet = false
    @State private var newText = ""
    /// 9.3: the text window of Edit….
    @State private var editing: ClipboardEditorRequest?
    /// A card has no title to type in, so Rename… asks for it.
    @State private var renamingCard: ClipboardLibraryIntent?
    @State private var cardName = ""
    /// The items that go onto the pinboard being made.
    @State private var pinsToNewBoard: [ClipboardLibraryIntent] = []
    /// The detail's title while it is being renamed in place.
    @State private var renaming: ClipboardLibraryIntent?
    private var renamingID: UUID? { renaming?.id }
    @State private var renameText = ""
    @State private var renameOriginal = ""
    @State private var renameGeneration = AOMFocusGeneration()
    @FocusState private var renameFocused: Bool
    /// Characters, words and lines (or pixels) for the detail, read off the
    /// main thread by the preview cache.
    @State private var expandedDetails = false
    @State private var detailContent: (version: UUID, summary: String, count: Int?)?
    /// The history revision `boardCounts` was counted from.
    @State private var boardCountsRevision: Int?
    /// 7.40.2: Edit › Find… (⌘F) focuses the search through this.
    @State private var findRequest = false
    /// 7.48: the page's one search field, its first control.
    @FocusState private var searchFocused: Bool
    /// 7.48: the card whose preview is open (Space, as Paste and Quick Look).
    @State private var previewID: UUID?
    /// 7.48: a pinboard being renamed from its tab's menu, and the new name.
    @State private var boardBeingRenamed: ClipboardPinboard?
    /// 8.15 (C02): the pinboard whose Smart Rules are open.
    @State private var smartRulesBoard: ClipboardPinboard?
    @State private var boardNameDraft = ""

    private let boardColors = ["blue", "purple", "pink", "red", "orange", "yellow", "green", "gray"]

    private var filteredEntries: [ClipboardEntry] {
        search.displayedResults(in: store)
    }

    /// 7.40.1: search by words or by meaning, as on the shelf.
    private var meaningSwitch: some View {
        let on = ClipboardPanelState.asksForMeaning(search.query)
        return Button {
            search.query = ClipboardPanelState.togglingMeaning(search.query)
            searchFocused = true
        } label: {
            Label(on ? "Meaning On" : "Search by Meaning", systemImage: on ? "checkmark.circle.fill" : "text.magnifyingglass")
                .foregroundStyle(on ? AOMColor.accent : AOMColor.textGuide)
        }
        .help(on ? "Searching by meaning; click to match words" : "Search by meaning")
        .accessibilityLabel("Search by meaning")
        .aomCoachAnchor("clipboard.meaning")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.aomIf(on, .isSelected))
    }


    /// One search field in the page header. The toolbar keeps By Meaning.
    private func searchBar(count: Int?) -> some View {
        let label = count.map { $0 == 1 ? "1 match" : "\($0.formatted()) matches" }
        return ClipboardSearchBar(text: $search.query, focus: $searchFocused,
                                  resultLabel: isNarrowed ? label : nil,
                                  indexing: store.indexingImages,
                                  onMoveToResults: moveToResults)
    }

    /// Return or ↓ in the search: the keyboard goes to the cards, on the
    /// first one unless a card that is still shown is selected.
    private func moveToResults() {
        guard pageActivity.isActive, let snapshot = search.displayedSnapshot(in: store),
              let first = snapshot.entries.first,
              (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
        if selection.cursor.flatMap({ snapshot.index(of: $0) }) == nil {
            selection = AOMListSelection(ageSections(snapshot).first?.rows.first?.id ?? first.id)
        }
        focusCollection()
    }

    private func focusCollection() {
        if gridLayout { galleryFocused = true } else { listFocused = true }
    }


    private var subtitle: String {
        let count = store.entries.count
        let pinned = pinnedCount
        var parts = ["\(count.formatted()) item\(count == 1 ? "" : "s")", "\(store.boards.count) pinboard\(store.boards.count == 1 ? "" : "s")"]
        if pinned > 0 { parts.append("\(pinned.formatted()) pinned") }
        if saving.canResume && store.pauseRemainingSeconds > 0 {
            let minutes = max(1, Int((Double(store.pauseRemainingSeconds) / 60).rounded(.up)))
            parts.append("resumes in \(minutes) min")
        }
        return AOMMeta.phrase(parts)
    }

    private var saving: ClipboardLibrarySaving {
        savingState(engineOn: engine.enabled)
    }

    private func savingState(engineOn: Bool) -> ClipboardLibrarySaving {
        ClipboardLibrarySaving(engineOn: engineOn, enabled: store.settings.enabled, paused: store.paused,
                               resumesSoon: store.pauseRemainingSeconds > 0,
                               loading: store.isLoading, storage: store.storageStatus)
    }

    private func setSaving(_ resume: Bool, for seconds: Int = 0) {
        guard pageActivity.isActive, !PresetManager.isUIPreview else { return }
        let live = savingState(engineOn: AppState.current?.globalEnabled == true)
        if resume {
            guard live.canResume else { return }
            store.resume()
        } else {
            guard live.canPause else { return }
            store.pause(for: seconds)
        }
    }

    @ViewBuilder private var historyControl: some View {
        let state = saving
        switch state.status {
        case .pausedWithAOM:
            AOMStatusPill("Paused with AOM", tone: .neutral, symbol: "pause.fill")
                .help("Use Controls › Resume AOM to resume the app")
        case .historyOff:
            Button("History Off · Settings…", systemImage: "gearshape") { showingSettings = true }
                .buttonStyle(AOMSoftButtonStyle())
                .help("Turn on clipboard history in Clipboard Settings")
        case .locked, .unreadable, .loading:
            AOMStatusPill(state.status == .loading ? "Loading" : "Not saving",
                          tone: state.status.tone ?? .neutral, symbol: state.status == .loading ? "hourglass" : "lock")
        case .saving, .paused:
            // A toolbar shows no switch's own label.
            Text("Save History").aomText(AOMFont.callout, AOMColor.text).accessibilityHidden(true)
            Toggle("Save History", isOn: Binding(get: { saving.status.isSaving }, set: { setSaving($0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!state.canPause && !state.canResume)
                .help(state.canResume ? "Resume clipboard history" : "Pause history until you resume")
                .accessibilityLabel("Save clipboard history")
                .aomCoachAnchor("clipboard.saveHistory")
            if case .paused(let resumes) = state.status {
                AOMStatusPill(resumes ? "Timed pause" : "Paused", tone: .neutral, symbol: "pause.fill")
            }
        }
    }

    private var headerHelp: String {
        "\(saving.status.tileStatus). \(subtitle).\n\nWhen history is on, copies are encrypted on this Mac so you can search and paste them again. Pinboards keep items past the history limit. Open the shelf with \(ClipboardShortcuts.shared.shortcut(for: .history)?.displayString ?? "its shortcut") to paste without leaving your app."
    }

    private var shelfButton: some View {
        Button { ClipboardPanelController.shared.show() } label: {
            Label("Open Shelf", systemImage: "rectangle.bottomthird.inset.filled")
        }
        .accessibilityLabel("Open Shelf")
        .aomCoachAnchor("clipboard.openShelf")
        .help("Browse and paste recent copies without leaving your app")
    }

    /// A query and its scope belong together. The field stays mounted when
    /// type labels collapse to a picker, including during IME composition.
    private func header(count: Int?) -> some View {
        HStack(spacing: AOMSpace.x3) {
            searchBar(count: count)
                .frame(minWidth: 220, maxWidth: .infinity)
            ClipboardFilterMenus(kind: $search.kind, source: $search.source, recentDays: $search.recentDays,
                                 sources: sources, onClear: { search.clear(.filters) })
                .layoutPriority(1)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("clipboard.facets", [
                    "typeActive": search.kind != nil, "appActive": search.source != nil,
                    "dateActive": search.recentDays != 0,
                    "selected": selection.single.map { search.displayedIDs.contains($0) } ?? false,
                    "matches": count ?? -1,
                ])
#endif
        }
        .frame(minHeight: ClipboardSearchBar.height)
    }

    /// A pinboard is a place, not a filter. Changing facets above never
    /// displaces a drop target or opens another row over the results.
    private var boardBar: some View {
        let showScope = search.board != nil && !search.query.isEmpty && store.settings.searchesAllLists
        return HStack(spacing: AOMSpace.x3) {
            boardTabs
                .help("Pinboard totals include all items, before search filters. " + subtitle)
                .frame(minWidth: showScope ? 156 : 250, maxWidth: .infinity, alignment: .leading)
            if showScope, let board = search.board {
                AOMPopUp("Search in", selection: Binding(get: { !search.searchesAllLists(in: store) }, set: { only in
                    search.setBoardOnly(only, expecting: board, in: store)
                })) {
                    Text("All Lists").tag(false)
                    Text("This Pinboard").tag(true)
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("Search scope")
                .aomCoachAnchor("clipboard.searchScope")
                .help("Search all lists or just this pinboard. Keep the same words and filters.")
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("clipboard.pinboard.scope", [
                    "narrowed": search.scopeBoard(in: store) == board, "matches": search.displayedIDs.count
                ])
#endif
            }
        }
        .padding(.horizontal, AOMSpace.pageMargin)
    }

    // 7.38: the page's column is a method of its own; as one chain the body
    // took 0.23 s to type-check.
    private func pageColumn(_ snapshot: ClipboardResultSnapshot?, state: ClipboardEmptyContent) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: AOMSpace.x3) {
                header(count: snapshot?.entries.count).padding(.horizontal, AOMSpace.pageMargin)
                boardBar
            }
            .padding(.top, AOMSpace.pageTop)
            // Copies made while storage is blocked are listed but not saved:
            // the library says so above the list, with the way to fix it.
            if state == .keychainUnavailable && !store.entries.isEmpty {
                ClipboardLockNotice(store: store)
                    .padding(.horizontal, AOMSpace.x4).padding(.vertical, AOMSpace.x3)
            } else if state.isStorageProblem && !store.entries.isEmpty {
                AOMNotice(.warning, "Clipboard history isn't being saved", detail: state.message) { storageActions(state) }
                    .padding(.horizontal, AOMSpace.x4).padding(.vertical, AOMSpace.x3)
            }
            Group {
                if let snapshot {
                    if snapshot.entries.isEmpty {
                        emptyLibrary(state)
                    } else {
                        library(snapshot)
                    }
                } else {
                    AOMDelayedProgress {
                        HStack(spacing: AOMSpace.x2) {
                            ProgressView().controlSize(.small)
                            Text("Searching clipboard…").font(AOMFont.callout)
                        }
                        .padding(AOMSpace.pageMargin)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private typealias BoardTally = (byBoard: [UUID: Int], pinned: Int, sources: [ClipboardStore.AppSource])

    /// Pinboard counts, pinned copies and source apps, off the main thread.
    /// A function of its own: inside `body` its closure took the compiler
    /// most of the 0.67 s the body cost to check.
    nonisolated private static func tally(_ entries: [ClipboardEntry]) -> BoardTally {
        var counts: [UUID: Int] = [:]
        var pinned = 0
        for entry in entries where !entry.pinboardIDs.isEmpty {
            pinned += 1
            for id in entry.pinboardIDs { counts[id, default: 0] += 1 }
        }
        return (counts, pinned, ClipboardStore.AppSource.collect(from: entries))
    }

    var body: some View {
        let snapshot = search.displayedSnapshot(in: store)
        let state = ClipboardEmptyContent.resolve(isLoading: store.isLoading, storage: store.storageStatus, paused: store.paused)
        let page = clipboardPage(snapshot, state: state)
        let active = clipboardLifecycle(page, pending: snapshot == nil)
        let sheets = clipboardSheets(active)
        return clipboardDialogs(sheets)
            .sheet(item: $copyReview) { review in copyPreview(review) }
            .onChange(of: showsInspector) { _, open in
                if !open && pageActivity.isActive && selection.cursor != nil { focusCollection() }
            }
            .aomToast(toast)
            // 6.0: the selected item and what can be done to it, in the action bar.
            .aomBarContext(id: clipboardBarKey) { clipboardBarContext() }
            .aomObserving(observation)
    }

    private func clipboardPage(_ snapshot: ClipboardResultSnapshot?, state: ClipboardEmptyContent) -> some View {
        let base = pageColumn(snapshot, state: state)
        .aomPageGround()
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { findRequest = true })
        .aomPageToolbar {
            toolbarContent
            ToolbarItem(placement: .primaryAction) { meaningSwitch }
        }
        return base
        .onChange(of: findRequest) { _, requested in
            guard requested else { return }
            findRequest = false
            searchFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if pageActivity.isActive { calendarDay = Date() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            if pageActivity.isActive { calendarDay = Date() }
        }
        .aomSheet(item: $smartRulesBoard) { board in
            SmartPinboardRulesSheet(board: board, store: store)
        }
        // 8.16 (N06): Save as Runbook… from the Paste Stack, and the runbook list.
        .modifier(PasteRunbookPageSheets())
        // 8.17 (U01): the Recipes sheet.
        .modifier(PasteRecipePageSheet())
        // 9.5: Copy Rules.
        .modifier(CopyRulesPageSheet())
        // 9.3 (U2): Edit… from the menu, in the shelf's own window.
        .background { ClipboardTextEditorPresenter(request: $editing, store: store).accessibilityHidden(true) }
        .alert("Rename Item", isPresented: Binding(get: { renamingCard != nil }, set: { if !$0 { renamingCard = nil } })) {
            TextField("Title", text: $cardName)
            Button("Rename") { commitCardRename() }
                .keyboardShortcut(.defaultAction)
                .disabled(cardName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { renamingCard = nil }
        }
        .alert("Rename Pinboard", isPresented: Binding(get: { boardBeingRenamed != nil },
                                                       set: { if !$0 { boardBeingRenamed = nil } })) {
            TextField("Name", text: $boardNameDraft)
            Button("Rename") { commitBoardRename() }
                .keyboardShortcut(.defaultAction)
                .disabled(boardNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { boardBeingRenamed = nil }
        }
    }

    private func clipboardLifecycle<Content: View>(_ content: Content, pending: Bool) -> some View {
        // Pinboard counts follow the history while the page is selected and on
        // screen, and catch up on return if the history changed meanwhile.
        let counted = content.aomVisibleTask(id: store.revision) {
            let revision = store.revision
            guard revision != boardCountsRevision else { return }
            let entries = store.entries
            let counts = await Task.detached(priority: .userInitiated) { Self.tally(entries) }.value
            guard !Task.isCancelled, store.revision == revision else { return }
            boardCounts = counts.byBoard
            pinnedCount = counts.pinned
            sources = counts.sources
            boardCountsRevision = revision
        }
        .aomSheet(isPresented: $showingSettings) {
            ModuleSettingsSheet("Clipboard Settings", done: { showingSettings = false }) {
                ClipboardSettingsView()
            }
        }
        let selectionAware = counted
        .onChange(of: search.displayedIDs) { _, ids in reconcileSelection(ids, pending: pending) }
        .onChange(of: pending) { _, pending in reconcileSelection(search.displayedIDs, pending: pending) }
        .onChange(of: selection.single) { _, id in
            // A title that was typed is kept when something else is chosen.
            if let renamingID, renamingID != id { commitRename(renamingID) }
            if previewID != id { previewID = nil }
        }
        .onChange(of: gridLayout) { _, _ in cancelRename(); previewID = nil }
        .onChange(of: store.boards.map(\.id)) { _, ids in
            if let board = search.board, !ids.contains(board) { search.board = nil; selection.end() }
        }
        let active = selectionAware.aomPageLifecycle(onActivate: {
            calendarDay = Date()
            store.retryLockedStorage()
            _ = filteredEntries
            reconcileSelection(search.displayedIDs, pending: search.isSearchPending)
        }, onDeactivate: { cancelRename(); previewID = nil })
#if DEBUG || AOM_INTERNAL_PREVIEWS
        return active.task { await seedClipboardPreview() }
#else
        return active
#endif
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private func seedClipboardPreview() async {
        guard AOMWorkbenchPreviewData.enabled else { return }
        await store.ready()
        guard !Task.isCancelled, store.entries.isEmpty else { return }
        var samples = AOMWorkbenchPreviewData.clipboard()
        if CommandLine.arguments.contains("--aom-preview-clipboard-age-sections") {
            // Keep all three native section headers visible at the window
            // minimum, independent of when or where the CI runner starts.
            historyGrouping = .oneDay
            let now = Date()
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-86_400)
            let pinned = samples.entries.filter { !$0.pinboardIDs.isEmpty }.prefix(2)
            let others = samples.entries.filter { $0.pinboardIDs.isEmpty }.prefix(4).enumerated().map { index, entry in
                var item = entry
                item.createdAt = index < 2 ? now : yesterday
                item.lastCopiedAt = item.createdAt
                return item
            }
            samples.entries = (Array(pinned) + others).sorted { $0.lastCopiedAt > $1.lastCopiedAt }
        }
        store.seedWorkbenchPreview(entries: samples.entries, boards: samples.boards)
        if CommandLine.arguments.contains("--aom-preview-clipboard-pinboard-search"),
           let board = samples.boards.first?.id, store.boards.contains(where: { $0.id == board }) {
            search.board = board
            search.query = "회의"
            search.setBoardOnly(true, expecting: board, in: store)
        }
        if CommandLine.arguments.contains("--aom-preview-clipboard-facets") {
            search.kind = .text
            search.source = "com.apple.Notes"
        }
        if CommandLine.arguments.contains("--aom-preview-clipboard-selection"),
           let sample = samples.entries.dropFirst().first, store.entries.contains(where: { $0.id == sample.id }) {
            selection = AOMListSelection(sample.id)
        }
    }
#endif

    private func clipboardSheets<Content: View>(_ content: Content) -> some View {
        content
        .aomSheet(isPresented: $showingNewBoardSheet) { newBoardSheet }
        .onChange(of: search.board) { _, board in savedBoard = board?.uuidString ?? "" }
        .onChange(of: search.kind) { _, kind in savedKind = kind?.rawValue ?? "" }
        .aomSheet(isPresented: $showingNewTextSheet) { newTextSheet }
        .onAppear(perform: restoreClipboardFilters)
        // 9.3.1: at launch the page is here before the saved pinboards are, so
        // the one last shown was never found.
        .onChange(of: store.isLoading) { _, isLoading in if !isLoading { restoreClipboardFilters() } }
    }

    private func restoreClipboardFilters() {
        // D16: back to the pinboard and type last shown, if they still exist.
        let restored = ClipboardLibraryFilterMemory.restore(board: savedBoard, kind: savedKind,
                                                           boards: store.boards.map(\.id))
        if search.board == nil { search.board = restored.board }
        if search.kind == nil { search.kind = restored.kind }
        // Isolated previews can open the settings sheet for review
        // (`--aom-preview-clipboard-settings`).
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-clipboard-settings") {
            showingSettings = true
        }
    }

    private func clipboardDialogs<Content: View>(_ content: Content) -> some View {
        let board = content
        .confirmationDialog("Delete “\(boardPendingDeletion?.name ?? "")”?", isPresented: Binding(
            get: { boardPendingDeletion != nil }, set: { if !$0 { boardPendingDeletion = nil } }), presenting: boardPendingDeletion) { review in
            let only = review.onlyHere
            Button(only == 0 ? "Delete Pinboard" : "Delete Pinboard and \(only) Item\(only == 1 ? "" : "s")", role: .destructive) {
                deletePendingBoard(review, deletingItems: true)
            }
            if only > 0 {
                Button("Delete Pinboard, Keep Items") { deletePendingBoard(review, deletingItems: false) }
            }
            Button("Cancel", role: .cancel) { boardPendingDeletion = nil }
        } message: { review in
            Text(ClipboardBoardDeletionCopy.message(onlyHere: review.onlyHere))
        }
        let erase = board
        .clipboardEraseConfirmation($pendingHistoryErase, store: store, toast: toast)
        return erase
        .confirmationDialog("Recover clipboard storage?", isPresented: $showingRecoverConfirmation) {
            Button("Archive Unreadable File and Resume", role: .destructive) { Task { await store.recoverStorage() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The unreadable file is renamed and kept; AOM then starts a new history file.") }
    }

    // MARK: - Actions (9.3: one list for the bar, the menus and the keys)

    /// What the bar's words, its buttons and its "…" depend on.
    private struct BarKey: Equatable {
        struct Board: Equatable { let id: UUID; let name: String; let color: String }
        let clips: ClipSelectionSnapshot?
        let isPicking: Bool
        let gallery: Bool
        let onePinboardPerItem: Bool
        let boards: [Board]
        let tags: [String]
        let recipes: [PasteRecipe]
    }

    private var clipboardBarKey: BarKey? {
        let clips = ClipSelectionSnapshot(chosenEntries)
        guard clips != nil || selection.isPicking else { return nil }
        return BarKey(clips: clips, isPicking: selection.isPicking, gallery: gridLayout,
                      onePinboardPerItem: store.settings.onePinboardPerItem,
                      boards: store.boards.map { BarKey.Board(id: $0.id, name: $0.name, color: $0.color) },
                      tags: store.tagCounts.prefix(ClipActionList.tagLimit).map(\.tag),
                      recipes: PasteRecipeStore.shared.recipes)
    }

    private func clipboardBarContext() -> AOMBarContext? {
        let list = actionList(chosenEntries)
        guard list != nil || selection.isPicking else { return nil }
        let end: @MainActor () -> Void = { selection.end(); focusCollection() }
        let isEnding = selection.isPicking || selection.chosen.count > 1
        return AOMBarContext(title: list?.clips.title ?? "Select items", details: list?.clips.details ?? [],
                             target: "Clip", actions: list?.actions ?? [], end: isEnding ? end : nil)
    }

    /// The results as they are now: for the current query and revision, and
    /// only while the page is in view and its pinboard still exists.
    private func liveSnapshot() -> ClipboardResultSnapshot? {
        guard pageActivity.isActive, search.board.map({ id in store.boards.contains { $0.id == id } }) != false else { return nil }
        return search.displayedSnapshot(in: store)
    }

    private func liveEntry(_ id: UUID) -> ClipboardEntry? { liveSnapshot()?.entry(id) }

    /// From the first to the last as they are listed, the groups by age in turn.
    private func order(_ snapshot: ClipboardResultSnapshot) -> [UUID] {
        let sections = ageSections(snapshot)
        return sections.isEmpty ? snapshot.ids : sections.flatMap { $0.rows.map(\.id) }
    }

    private var chosenEntries: [ClipboardEntry] {
        guard !selection.chosen.isEmpty, let snapshot = liveSnapshot() else { return [] }
        if let id = selection.single { return snapshot.entry(id).map { [$0] } ?? [] }
        return selection.ids(in: order(snapshot)).compactMap(snapshot.entry)
    }

    /// What a right-click on `entry` or its "…" offers: about all the chosen
    /// ones when it is one of several.
    private func actions(on entry: ClipboardEntry) -> [AOMBarAction] {
        let isOneOfSeveral = selection.contains(entry.id) && selection.chosen.count > 1
        return actionList(isOneOfSeveral ? chosenEntries : [entry])?.actions ?? []
    }

    private func own(_ entry: ClipboardEntry, _ verbs: Set<AOMVerb>) -> [AOMBarAction] {
        actionList([entry])?.actions(only: verbs) ?? []
    }

    /// For a button of the reader that does one of them.
    private func perform(_ verb: AOMVerb, on entry: ClipboardEntry) {
        guard let action = own(entry, [verb]).first, action.isEnabled else { return }
        action.run()
    }

    /// `entries`: in the order of the list. Each action looks at them again: a
    /// menu can stay open over an edit, a search or a deletion.
    private func actionList(_ entries: [ClipboardEntry]) -> ClipActionList? {
        guard let clips = ClipSelectionSnapshot(entries) else { return nil }
        let look: @MainActor (ClipboardEntry) -> Void = { preview($0) }
        return ClipActionList(
            store: store, clips: clips,
            isPicked: selection.isPicking && clips.ids.isSubset(of: selection.chosen),
            page: ClipActionList.Page(
                copy: { copy($0, as: $1) },
                // The list shows it beside itself.
                look: gridLayout ? look : nil,
                places: entries.count == 1 ? places(of: entries[0]) : [],
                show: { show($0, in: $1) },
                edit: { edit($0) },
                share: { AOMShare.show($0) },
                open: { open($0) },
                rename: { beginRename($0) },
                choose: { choose($0) },
                newPinboard: { presentNewBoard(pinning: $0) },
                delete: { delete($0) },
                say: { say($0, $1, $2) }),
            live: {
                guard pageActivity.isActive else { return nil }
                guard let now = clips.current({ liveEntry($0) }) else {
                    toast.show("The item changed. Choose it again.", tone: .neutral)
                    return nil
                }
                return now
            })
    }

    private func say(_ text: String, _ tone: AOMTone, _ undo: ClipActionList.Undo?) {
        toast.show(text, tone: tone, action: undo.map { undo in { undo.run() } })
    }

    // MARK: - Selection

    /// Several are picked from here on, one after the other: `entry` is the
    /// first of them, or none yet. While they are being picked it is taken or
    /// left like by a click.
    private func choose(_ entry: ClipboardEntry? = nil) {
        if let entry, selection.isPicking, let snapshot = liveSnapshot() {
            selection.click(entry.id, in: order(snapshot))
        } else {
            selection.startPicking(with: entry?.id)
        }
        focusCollection()
    }

    private func click(_ entry: ClipboardEntry) {
        guard let snapshot = liveSnapshot(), snapshot.entry(entry.id)?.contentVersion == entry.contentVersion else { return }
        let held = NSApp.currentEvent?.modifierFlags ?? []
        selection.click(entry.id, command: held.contains(.command), shift: held.contains(.shift), in: order(snapshot))
        focusCollection()
    }

    /// The arrows move, Space picks (⇧ takes all up to it), Esc goes out one
    /// level. Every other key belongs to an action, and is looked up in the
    /// list the bar and the menu are made from; what is left filters.
    /// `columns`: of the gallery. A native list moves by itself until several
    /// are being picked.
    private func handleKey(_ press: KeyPress, columns: Int? = nil, focused: Bool, scroll: (UUID) -> Void) -> KeyPress.Result {
        guard pageActivity.isActive, renamingID == nil,
              (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true,
              let snapshot = liveSnapshot(), !snapshot.ids.isEmpty else { return .ignored }
        let modifiers = press.modifiers.intersection([.command, .option, .control, .shift])
        let key = press.shortcutKey
        switch key {
        case .leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end:
            guard modifiers.isEmpty || modifiers == .shift else { return .ignored }
            if columns == nil {
                if key == .leftArrow || key == .rightArrow { return .ignored }
                if !selection.isPicking, key == .upArrow || key == .downArrow { return .ignored }
            }
            let ids = order(snapshot)
            guard let index = ClipboardBoardCursor.destination(key, from: selection.cursor.flatMap(ids.firstIndex(of:)), count: ids.count,
                                                               columns: columns ?? 1, rtl: layoutDirection == .rightToLeft) else { return .ignored }
            selection.move(to: ids[index], extending: modifiers == .shift, in: ids)
            scroll(ids[index])
            return .handled
        default:
            break
        }
        // Held down, the rest would be done over and over.
        guard press.phase == .down else { return .ignored }
        switch key {
        case .escape:
            guard modifiers.isEmpty else { return .ignored }
            if previewID != nil {
                previewID = nil
                return .handled
            }
            return selection.end() ? .handled : .ignored
        case .space:
            guard modifiers.isEmpty || modifiers == .shift else { return .ignored }
            selection.pick(extending: modifiers == .shift, in: order(snapshot))
            return .handled
        case .return:
            guard modifiers.isEmpty || modifiers == .command, !selection.isPicking, !selection.chosen.isEmpty else { return .ignored }
            copy(chosenEntries)
            return .handled
        default:
            if modifiers == .command, key == "a" {
                selection.chooseAll(in: order(snapshot))
                return .handled
            }
            if actionList(chosenEntries)?.actions.answer(press) == true { return .handled }
            return filterFromCollection(press, focused: focused)
        }
    }

    // MARK: - What only the page does

    /// ⌘Y in the gallery: the card's content large beside it, and away again.
    private func preview(_ entry: ClipboardEntry) {
        guard previewID != entry.id else {
            previewID = nil
            return
        }
        if selection.single != entry.id || selection.isPicking { selection = AOMListSelection(entry.id) }
        galleryFocused = true
        previewID = entry.id
    }

    private func places(of entry: ClipboardEntry) -> [ClipActionList.Place] {
        ClipboardPanelState.showInTargets(for: entry, viewing: search.board, searching: isNarrowed, boards: store.boards).compactMap { id in
            guard let id else { return ClipActionList.Place(board: nil, title: "History") }
            return store.boards.first { $0.id == id }.map { ClipActionList.Place(board: id, title: $0.name) }
        }
    }

    private func show(_ entry: ClipboardEntry, in place: ClipActionList.Place) {
        let id = entry.id
        openBoard(place.board) {
            search.clearLibraryFilters()
            selection = AOMListSelection(id)
            focusCollection()
        }
    }

    private func edit(_ entry: ClipboardEntry) {
        guard !PresetManager.isUIPreview else { return }
        guard let editor = ClipEditing(entry, in: store) else {
            toast.show("Couldn't read this item to edit it. Copy it again.", tone: .danger)
            return
        }
        editor.open(entry, in: store) { editing = $0 }
    }

    private func open(_ entry: ClipboardEntry) {
        guard !PresetManager.isUIPreview else { return }
        if let url = ClipActionList.link(entry) { NSWorkspace.shared.open(url) }
        else { for url in entry.fileURLs.prefix(10) { NSWorkspace.shared.open(url) } }
    }

    /// The retry or recovery for a storage problem, on the same screen that
    /// reports it (until 3.3.1 they lived only in Clipboard Settings).
    @ViewBuilder
    private func storageActions(_ state: ClipboardEmptyContent) -> some View {
        switch state {
        case .keychainUnavailable:
            Button("Try Again") { Task { await store.retrySavingNow() } }
                .aomPrimaryButton()
        case .unreadableArchive:
            HStack(spacing: AOMSpace.x2) {
                Button("Recover Storage…") { showingRecoverConfirmation = true }
                    .aomPrimaryButton()
                Button("Clipboard Settings…") { showingSettings = true }
            }
        case .loading, .empty:
            EmptyView()
        }
    }

    // MARK: - Library (list + detail like Mail and Notes; Paste's cards for the gallery)

    /// What the gallery's foot says at its leading end, as Finder's status bar.
    private func galleryCount(_ entries: [ClipboardEntry]) -> String {
        let shown = entries.count == 1 ? "1 item" : "\(entries.count.formatted()) items"
        if search.searchesAllLists(in: store) { return "\(shown) across all lists" }
        guard let board = search.board, let name = store.boards.first(where: { $0.id == board })?.name else { return shown }
        return "\(shown) on \(name)"
    }

    /// A selection already has its title and commands in the shell's
    /// action bar. Never allocate a second strip beneath the same cards.
    private func galleryHints(_ entries: [ClipboardEntry]) -> some View {
        HStack(spacing: AOMSpace.x3) {
            Text(galleryCount(entries))
                .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                .lineLimit(1)
            Spacer(minLength: AOMSpace.x2)
            AOMKeyHints([.init(keys: "Space", title: "Select"), .init(keys: "↩", title: "Copy"),
                         .init(keys: "⌘Y", title: AOMVerb.quickLook.title), .init(keys: "⌫", title: "Delete")])
        }
        .accessibilityIdentifier("ClipboardGalleryFooter")
    }

    private func gallery(_ entries: [ClipboardEntry]) -> some View {
        GeometryReader { geometry in
            let gap = ClipboardBoardCursor.libraryGap
            let width = geometry.size.width - 2 * AOMSpace.pageMargin
            let layout = ClipboardBoardCursor.libraryLayout(width: width)
            let columns = layout.columns
            let column = GridItem(.fixed(layout.side), spacing: gap)
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    ScrollView {
                        // Align the first card with the pinboard tabs above.
                        LazyVGrid(columns: Array(repeating: column, count: columns), alignment: .leading, spacing: gap) {
                            ForEach(entries) { entry in libraryCard(entry, side: layout.side).id(entry.id) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, AOMSpace.pageMargin)
                        .padding(.vertical, gap)
                    }
                    if selection.chosen.isEmpty, !selection.isPicking {
                        galleryHints(entries)
                            .padding(.horizontal, AOMSpace.pageMargin)
                            .frame(minHeight: AOMSize.actionBarHeight)
                    }
                }
                .focusable()
                .focusEffectDisabled()
                .focused($galleryFocused)
                .aomWindowPart(.list) { galleryFocused = true }
                .onKeyPress(phases: [.down, .repeat]) { press in
                    handleKey(press, columns: columns, focused: galleryFocused) { proxy.scrollTo($0) }
                }
                .aomPageDeleteCommand { delete(chosenEntries) }
                .accessibilityLabel("Clipboard items")
                .accessibilityHint("Type to filter, or press Command F to focus search.")
                // 7.66: switching from the list keeps the same item in view.
                .task { if let id = selection.cursor { proxy.scrollTo(id, anchor: .center) } }
                .onChange(of: search.board) { _, _ in if let id = selection.single { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }

    private func library(_ snapshot: ClipboardResultSnapshot) -> some View {
        Group {
            if gridLayout { gallery(snapshot.entries) } else { listLayout(snapshot) }
        }
    }

    private func listLayout(_ snapshot: ClipboardResultSnapshot) -> some View {
        let entries = snapshot.entries
        let sections = ageSections(snapshot)
        let fallback = sections.isEmpty ? (isNarrowed ? nil : snapshot.ids.first) : sections.first?.rows.first?.id
        // Displaying an automatic preview is not selection for a command.
        let several = selection.isPicking || selection.chosen.count > 1
        let preview = several ? nil : snapshot.preview(selected: selection.single, fallback: fallback)
        let previewID = selection.chosen.isEmpty ? preview?.id : nil
        let clips = several ? ClipSelectionSnapshot(chosenEntries) : nil
        let terms = ClipboardCardTitle.highlightTerms(search.query)
        // AOMListDetail draws plain columns and protects the detail's
        // minimum width by temporarily narrowing the list.
        return AOMListDetail(listWidth: $listWidth, listRange: AOMSize.clipListRange, listIdeal: AOMSize.clipListIdeal,
                             listInset: AOMSpace.pageMargin,
                             showsInspector: $showsInspector, narrowInspector: .inDetail,
                             onArrangementChange: { inspectorBeside = $0.showsInspectorBeside }) {
            clipboardListColumn(entries, sections: sections, terms: terms, previewID: previewID)
        } detail: {
            clipboardListDetail(preview, several: several, clips)
        } inspector: {
            if showsInspector && inspectorBeside { inspector(preview, clips).aomPaneCard([.vertical, .trailing]) }
        }
        .aomListDetailSelection(selection.isPicking ? nil : selection.single)
    }

    private func clipboardListDetail(_ preview: ClipboardEntry?, several: Bool,
                                     _ clips: ClipSelectionSnapshot?) -> some View {
        Group {
            if let preview {
                detailPane(preview)
            } else if several {
                // What can be done to them is in the bar below.
                AOMEmptyState(clips.map { "\(ClipWords.items($0.count)) selected" } ?? "Select items", systemImage: "checkmark.circle",
                              message: clips?.isSingle == false ? clips?.details.aomMetaLine() ?? "" : "Click items, or press Space on them. Esc ends it.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .aomPaneCard([.vertical, .trailing])
            } else {
                Label("Select an item to preview it.", systemImage: "doc.on.clipboard")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .padding(AOMSpace.pageMargin)
            }
        }
    }

    private func clipboardListColumn(_ entries: [ClipboardEntry], sections: [ClipboardLibraryAge.Section],
                                     terms: [String], previewID: UUID?) -> some View {
        AOMListColumn(rows: {
            ScrollViewReader { proxy in
                clipboardNativeList(entries, sections: sections, terms: terms, previewID: previewID, proxy: proxy)
            }
        }, footer: { clipboardListFooter })
    }

    private var clipboardListFooter: some View {
        let delete = actionList(chosenEntries)?.actions(only: [.delete]).first
        return AOMAddRemoveBar(addLabel: "New Text Item", add: {
            newText = ""
            showingNewTextSheet = true
        }, removeLabel: selection.chosen.count > 1 ? ClipWords.delete(selection.chosen.count) : "Delete Item",
           remove: delete.map { action in { action.run() } }) {
            Button(selection.isPicking ? "Done Selecting" : "Select Items") { if !selection.isPicking || !selection.end() { choose() } }
            Button("New Pinboard…") { presentNewBoard() }
            Button("Open Shelf") { ClipboardPanelController.shared.show() }
            Divider()
            Button("Erase History…", role: .destructive) { pendingHistoryErase = store.reviewHistoryErase() }
                .disabled(!store.entries.contains { $0.pinboardIDs.isEmpty })
        }
    }

    private func clipboardNativeList(_ entries: [ClipboardEntry], sections: [ClipboardLibraryAge.Section],
                                     terms: [String], previewID: UUID?, proxy: ScrollViewProxy) -> some View {
        let chosen = Binding<Set<UUID>>(get: { selection.chosen }, set: { ids in
            guard !selection.isPicking, let snapshot = liveSnapshot() else { return }
            selection.adopt(ids, in: order(snapshot))
        })
        let rows = List(selection: chosen) {
            clipboardListRows(entries, sections: sections, terms: terms, previewID: previewID)
        }
        let styled = rows
            // 7.66: switching from the gallery keeps the same item in view.
            .task { if let id = selection.cursor { proxy.scrollTo(id, anchor: .center) } }
            // Plain rows with hairlines; no striped fills below the history.
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .aomSoftSelection()
            .focused($listFocused)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, AOMSize.clipRowMin)
        let interactive = styled
            .onKeyPress(phases: [.down, .repeat]) { press in
                handleKey(press, focused: listFocused) { proxy.scrollTo($0) }
            }
            .onChange(of: historyGrouping) { _, _ in
                if let id = selection.cursor { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: search.board) { _, _ in if let id = selection.single { proxy.scrollTo(id, anchor: .center) } }
            .aomPageDeleteCommand { delete(chosenEntries) }
            .accessibilityLabel("Clipboard items")
            .accessibilityHint("Type to filter, or press Command F to focus search.")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        return interactive.aomPreviewSection("clipboard.ages", clipboardAgePreviewFacts(sections))
#else
        return interactive
#endif
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private func clipboardAgePreviewFacts(_ sections: [ClipboardLibraryAge.Section]) -> [String: Any] {
        [
            "pinned": sections.first(where: { $0.id == .pinned })?.rows.count ?? 0,
            "today": sections.first(where: { $0.id == .today })?.rows.count ?? 0,
            "archive": sections.first(where: { $0.id == .archive })?.rows.count ?? 0
        ]
    }
#endif

    @ViewBuilder
    private func clipboardListRows(_ entries: [ClipboardEntry], sections: [ClipboardLibraryAge.Section],
                                   terms: [String], previewID: UUID?) -> some View {
        if sections.isEmpty {
            ForEach(entries) { entry in
                presentedRow(entry, matching: terms, previewID: previewID)
            }
        } else {
            ForEach(sections) { section in
                clipboardAgeSection(section, entries: entries, terms: terms, previewID: previewID)
            }
        }
    }

    private func clipboardAgeSection(_ section: ClipboardLibraryAge.Section, entries: [ClipboardEntry],
                                     terms: [String], previewID: UUID?) -> some View {
        Section {
            ForEach(section.rows) { row in
                presentedRow(entries[row.offset], matching: terms, previewID: previewID, showsPin: section.id != .pinned)
            }
        } header: {
            HStack(spacing: AOMSpace.x2) {
                Text(section.id.rawValue)
                    .aomText(AOMFont.callout.weight(.semibold), AOMColor.text)
                Text(section.rows.count.formatted())
                    .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
            }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHint(section.id == .archive ? "Older copies, still saved in history" : "")
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("clipboard.age.\(section.id.rawValue.lowercased())", ["count": section.rows.count])
#endif
        }
    }

    private func ageSections(_ snapshot: ClipboardResultSnapshot) -> [ClipboardLibraryAge.Section] {
        guard !gridLayout, ClipboardLibraryAge.usesSections(historyGrouping,
                    hasQueryOrFilters: !search.query.isEmpty || search.hasFacetFilters,
                    hasPinboard: search.board != nil) else { return [] }
        return ageCache.sections(snapshot, age: historyGrouping, now: calendarDay)
    }

    /// `showsPin`: not in the Pinned section, whose title already says it.
    private func presentedRow(_ entry: ClipboardEntry, matching terms: [String], previewID: UUID?, showsPin: Bool = true) -> some View {
        let isChosen = selection.contains(entry.id)
        return ClipboardLibraryRow(
            entry: entry, title: ClipboardCardTitle.list(entry, matching: terms), terms: terms, source: Self.listSource(entry), showsPin: showsPin,
            isSelected: isChosen || previewID == entry.id,
            isAtCursor: selection.isPicking && selection.cursor == entry.id,
            mark: selection.isPicking ? isChosen : isChosen && selection.chosen.count > 1 ? true : nil,
            isPicking: selection.isPicking,
            onPick: { click(entry) },
            onCopy: { if let now = liveEntry(entry.id) { copy([now]) } },
            onDrag: {
                ClipboardLibraryIntent(entry).resolve(liveEntry(entry.id)).map(ClipboardStudioDrag.provider(for:)) ?? NSItemProvider()
            },
            own: { own(entry, $0) },
            actions: { actions(on: entry) })
            .tag(entry.id)
    }

    private func filterFromCollection(_ press: KeyPress, focused: Bool) -> KeyPress.Result {
        guard pageActivity.isActive, !searchFocused, renamingID == nil, previewID == nil,
              let seed = AOMListTypeToFilter.seed(press, listFocused: focused) else { return .ignored }
        if findRequest { search.query += seed } else { search.query = seed }
        findRequest = true
        return .handled
    }

    /// Whether a search or filter (not the board, which is a place) narrows the library.
    private var isNarrowed: Bool {
        !search.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || search.hasFacetFilters
    }

    private func reconcileSelection(_ ids: [UUID], pending: Bool) {
        if !pending {
            var next = selection
            next.reconcile(with: liveSnapshot().map(order) ?? ids)
            if next != selection { selection = next }
        }
        if let renamingID, pending || !ids.contains(renamingID) { cancelRename() }
        if let previewID, pending || !ids.contains(previewID) { self.previewID = nil }
    }

    /// The pinboard on screen while its lock is closed: it was left open there
    /// until its time ran out, or the page came back to it.
    private var closedBoard: ClipboardPinboard? {
        guard let id = search.scopeBoard(in: store), !store.isBoardOpen(id) else { return nil }
        return store.boards.first { $0.id == id }
    }

    /// 7.40.2: the shared empty state (symbol, title, sentence, one action),
    /// as the ⇧⌘V shelf has. An empty result can shed a filter or search;
    /// an empty store instead offers setup or recovery.
    @ViewBuilder
    private func emptyLibrary(_ state: ClipboardEmptyContent) -> some View {
        if store.entries.isEmpty, case .empty = state {
            switch saving.status {
            case .historyOff:
                ClipboardEmptyBoard("Clipboard History Is Off", message: "Turn on history in Clipboard Settings to save new copies.") {
                    Button("Clipboard Settings…") { showingSettings = true }.aomPrimaryButton()
                }
            case .pausedWithAOM:
                ClipboardEmptyBoard("AOM Is Paused", message: "Choose Controls › Resume AOM to resume the app. History keeps its own settings.") {
                    Button("Clipboard Settings…") { showingSettings = true }.aomPrimaryButton()
                }
            case .paused:
                ClipboardEmptyBoard(state.title, message: state.message) {
                    Button("Resume History") { setSaving(true) }.aomPrimaryButton()
                }
            case .saving, .locked, .unreadable, .loading:
                ClipboardEmptyBoard(state.title, message: state.message) {
                    Button("New Text Item…") {
                        newText = ""
                        showingNewTextSheet = true
                    }
                    .aomPrimaryButton()
                }
            }
        } else if store.entries.isEmpty {
            AOMEmptyState(state.title, systemImage: state.systemImage, message: state.message) {
                storageActions(state)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let board = closedBoard {
            // 9.3.1: its items are hidden, not gone; "Pinboard Is Empty" said so.
            AOMEmptyState("“\(board.name)” Is Locked", systemImage: "lock",
                          message: "Its items stay hidden until you unlock it.") {
                Button("Unlock…") { openBoard(board.id) }.aomPrimaryButton()
                Button("Show All Items") { search.board = nil }
                    .buttonStyle(AOMSoftButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let board = search.board, !search.query.isEmpty,
                  store.settings.searchesAllLists, !search.searchesAllLists(in: store), !search.hasFacetFilters {
            AOMEmptyState("No Matches on This Pinboard", systemImage: "magnifyingglass",
                          message: "Try the same search in history and all pinboards.") {
                Button("Search All Lists") {
                    search.setBoardOnly(false, expecting: board, in: store)
                    searchFocused = true
                }
                .buttonStyle(AOMSoftButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let relief = search.searchRelief {
            VStack(spacing: AOMSpace.x2) {
                ContentUnavailableView.search.fixedSize(horizontal: false, vertical: true)
                Button(relief.title) {
                    search.clear(relief)
                    searchFocused = true
                }
                .buttonStyle(AOMSoftButtonStyle())
                .help(relief.explanation)
                .accessibilityHint(relief.explanation)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            AOMEmptyState("Pinboard Is Empty", systemImage: "tray",
                          message: "Pin items to this board from their menu.") {
                Button("Show All Items") { search.board = nil }
                    .buttonStyle(AOMSoftButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// AOM itself: items it makes (text it writes, edited images) carry the
    /// release bundle ID; copies from its own windows carry the running one.
    private static let ownBundleIDs = AOMApp.ownBundleIDs.union([Bundle.main.bundleIdentifier].compactMap { $0 })

    /// The source a list row names. AOM's own items name none, so rows don't
    /// all repeat "All of MacOS"; the preview pane still shows the source.
    private static func listSource(_ entry: ClipboardEntry) -> String? {
        guard let id = entry.sourceBundleID, ownBundleIDs.contains(id) else { return entry.sourceName }
        return nil
    }

    /// Like a document reader, actions stay with the item's name while
    /// long copied text scrolls. Media get a well, prose gets the page.
    private func detailPane(_ entry: ClipboardEntry) -> some View {
        let beside = showsInspector && inspectorBeside
        let detailsVisible = beside || expandedDetails
        // Default previews need only a character count. The shared snippet
        // helper bounds this work to 512 UTF-8 bytes on the first render.
        let immediate = !detailsVisible && entry.kind == .text
            ? ClipboardCardSnippet.immediateCount(entry.text) : nil
        let cached = detailContent?.version == entry.contentVersion ? detailContent : nil
        let wantsSummary = cached == nil && ClipboardReadingPlan.requestsSummary(
            kind: entry.kind, detailsVisible: detailsVisible, immediateCount: immediate)
        return VStack(spacing: 0) {
            detailHeader(entry)
                .padding(.horizontal, AOMSpace.x5)
                .padding(.vertical, AOMSpace.x4)
            AOMDivider().padding(.horizontal, AOMSpace.x5)
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.x4) {
                    if entry.kind == .color, let ink = entry.text.flatMap({ ClipboardColorEditor.color($0) }) {
                        ClipColorDetail(ink: ink, written: entry.text ?? "") { toast.show("Copied \($0)") }
                            .onDrag { liveEntry(entry.id).map(ClipboardStudioDrag.provider(for:)) ?? NSItemProvider() }
                    } else {
                        readingSurface(entry)
                    }
                    // 8.17 (U02): the item's own note and tags.
                    ClipNotesTagsEditor(store: store, entry: entry)
                    if !entry.fileURLs.isEmpty {
                        Button("Show in Finder", systemImage: "folder") {
                            perform(.showInFinder, on: entry)
                        }
                        .buttonStyle(AOMSoftButtonStyle())
                    }
                    if !beside {
                        DisclosureGroup(isExpanded: $expandedDetails) {
                            if expandedDetails {
                                ForEach(details(entry)) { row in detailRow(row.label, row.value) }
                            }
                        } label: {
                            HStack(spacing: AOMSpace.x2) {
                                Text("Details")
                                if !expandedDetails, entry.kind == .text,
                                   let count = immediate ?? cached?.count {
                                    Text(ClipboardPreviewCache.counted(count, "character"))
                                        .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                                }
                            }
                        }
                    }
                }
                .padding(AOMSpace.x5)
                .frame(maxWidth: AOMSize.readableWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The divider alone parts it from the details, as from the list.
        .aomPaneCard(beside ? .vertical : [.vertical, .trailing])
        .background {
            if wantsSummary {
                Color.clear.aomVisibleTask(id: entry.contentVersion) {
                    guard let current = liveReadableEntry(matching: entry) else { return }
                    let content = await ClipboardPreviewCache.shared.content(for: current)
                    guard !Task.isCancelled, liveReadableEntry(matching: current) != nil else { return }
                    detailContent = (current.contentVersion, content.summary, content.characterCount)
                }
            }
        }
        .id(entry.id)
    }

    private func liveReadableEntry(matching shown: ClipboardEntry) -> ClipboardEntry? {
        guard let current = liveEntry(shown.id), current.contentVersion == shown.contentVersion else { return nil }
        return current
    }

    private func readingSurface(_ entry: ClipboardEntry) -> some View {
        let media = entry.kind == .image || entry.kind == .color
        let well = media || entry.kind == .file
        // Prose has no well round it, so no corners to clip its first letter.
        let shape = RoundedRectangle(cornerRadius: well ? AOMRadius.card : 0, style: .continuous)
        return ClipboardStudioCard.Preview(entry: entry, large: true, onOpenLink: {
            perform(.openLink, on: entry)
        }, onImageSummary: { size in
            guard liveReadableEntry(matching: entry) != nil else { return }
            detailContent = (entry.contentVersion, size, nil)
        })
        .frame(maxWidth: .infinity, minHeight: media ? AOMSize.tileMin : AOMSize.textPreviewMinHeight,
               alignment: well ? .center : .topLeading)
        // Prose reads straight off the card; a picture or a file sits
        // in a well.
        .padding(media || !well ? 0 : AOMSpace.x4)
        .background { if well { shape.fill(AOMColor.sunken) } }
        .clipShape(shape)
        .onDrag { liveEntry(entry.id).map(ClipboardStudioDrag.provider(for:)) ?? NSItemProvider() }
    }

    /// The fixed metadata of an item, in one order for the detail and the
    /// inspector: what it is, where and when it came from, how big, where pinned.
    private struct DetailRow: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private func details(_ entry: ClipboardEntry) -> [DetailRow] {
        [DetailRow(label: "Kind", value: entry.kind.displayName),
         DetailRow(label: "From", value: entry.sourceName ?? "Unknown app"),
         DetailRow(label: "Copied", value: entry.lastCopiedAt.formatted(date: .abbreviated, time: .shortened)),
         DetailRow(label: "Contents", value: detailContent?.version == entry.contentVersion ? detailContent?.summary ?? "…" : "…"),
         DetailRow(label: "Pinboards", value: pinboardNames(entry) ?? "None")]
    }

    /// The trailing inspector: the selected item's details as aligned
    /// label/value rows (AOMInspectorRow), nothing when no item is selected.
    @ViewBuilder private func inspector(_ entry: ClipboardEntry?, _ clips: ClipSelectionSnapshot?) -> some View {
        AOMInspector {
            if let clips {
                AOMInspectorSection("Details", showsDivider: false) {
                    AOMInspectorRow("Selected") { Text(ClipWords.items(clips.count)).monospacedDigit() }
                    if !clips.isSingle {
                        AOMInspectorRow("Kinds") { Text(clips.details.formatted(.list(type: .and))).monospacedDigit() }
                    }
                }
            } else if let entry {
                AOMInspectorSection("Details", showsDivider: false) {
                    ForEach(details(entry)) { row in
                        AOMInspectorRow(row.label) {
                            Text(row.value).monospacedDigit().textSelection(.enabled)
                        }
                    }
                }
                if let bundle = entry.sourceBundleID, !bundle.isEmpty {
                    AOMInspectorSection("Source") {
                        AOMInspectorRow("Bundle ID") { Text(bundle).textSelection(.enabled) }
                    }
                }
            } else {
                AOMInspectorSection("Details", showsDivider: false) {
                    Text("Select an item to see where it came from and what it holds.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        AOMSettingRow(title) {
            Text(value)
                .aomText(AOMFont.body, AOMColor.textGuide)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func pinboardNames(_ entry: ClipboardEntry) -> String? {
        let names = store.boards.filter { entry.pinboardIDs.contains($0.id) }.map(\.name)
        return names.isEmpty ? nil : names.formatted(.list(type: .and))
    }

    private func detailHeader(_ entry: ClipboardEntry) -> some View {
        let title = ClipboardCardTitle.reader(entry)
        let unavailable = liveEntry(entry.id)?.contentVersion != entry.contentVersion
        let kind = title == entry.kind.displayName ? nil : entry.kind.displayName
        return HStack(alignment: .center, spacing: AOMSpace.x3) {
            Group {
                if let icon = AppMetadataCache.shared.icon(for: entry.sourceBundleID) {
                    Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    AOMTitleMark(entry.kind.symbol, font: .title.weight(.medium))
                }
            }
            .frame(width: AOMIcon.actionTile, height: AOMIcon.actionTile)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                if renamingID == entry.id {
                    TextField("Title", text: $renameText)
                        .textFieldStyle(.plain).focusEffectDisabled()
                        .font(AOMFont.title)
                        .focused($renameFocused)
                        .task(id: renameGeneration.token) { [token = renameGeneration.token] in
                            await Task.yield()
                            guard !Task.isCancelled, renameGeneration.matches(token), renamingID == entry.id,
                                  liveEntry(entry.id) != nil else { return }
                            renameFocused = true
                        }
                        .onSubmit { commitRename(entry.id) }
                        .onExitCommand { cancelRename() }
                        .onChange(of: renameFocused) { _, focused in if !focused { commitRename(entry.id) } }
                        .accessibilityLabel("Title")
                } else {
                    Button { beginRename(entry) } label: {
                        HStack(spacing: AOMSpace.x1) {
                            Text(title)
                                .aomText(AOMFont.cardTitle, AOMColor.text)
                                .lineLimit(2)
                                .truncationMode(entry.kind == .link || entry.kind == .file ? .middle : .tail)
                                .multilineTextAlignment(.leading)
                            Image(systemName: "pencil")
                                .aomText(AOMFont.callout, AOMColor.textGuide)
                        }
                        .frame(minHeight: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(unavailable)
                    .help("Rename “\(title)”")
                    .accessibilityLabel("Rename title, \(title)")
                }
                Text([kind, entry.sourceName, AOMRelativeTime.string(entry.lastCopiedAt)]
                        .compactMap { $0 }.aomMetaLine())
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x2)
            // An automatic preview is not a selection; these explicit controls
            // name just that visible row. Once selected, Copy and Stack live in
            // the action bar and the reader exposes Pinboards instead.
            if selection.single != entry.id {
                Button { perform(.copy, on: entry) } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(AOMSoftButtonStyle())
                .fixedSize()
                .disabled(unavailable)
                .aomShortcut("c", modifiers: [.command, .shift])
                .help("Copy this item (⇧⌘C, or press Return in the list)")
                AOMIconButton("square.stack", label: "Add to Paste Stack") { perform(.addToStack, on: entry) }
                .help("Add to Paste Stack without starting collection")
                .disabled(unavailable)
            } else {
                Menu {
                    AOMActionLines(actions: own(entry, [.pinboards]).first?.choices ?? [])
                } label: {
                    Label(entry.pinboardIDs.isEmpty ? "Pin" : "Pinned",
                          systemImage: entry.pinboardIDs.isEmpty ? "pin" : "pin.fill")
                }
                .menuStyle(.aomSoft)
                .fixedSize()
                .disabled(unavailable)
                .help("Choose pinboards for this item")
                .accessibilityLabel("Pinboards for this item")
                .accessibilityValue(pinboardNames(entry) ?? "Not pinned")
            }
            AOMActionsButton("Clip Actions") { actions(on: entry) }
                .disabled(unavailable)
        }
    }

    private func beginRename(_ entry: ClipboardEntry) {
        let item = ClipboardLibraryIntent(entry)
        guard let live = item.resolve(liveEntry(entry.id)), live.title == entry.title else { return }
        let title = live.title
        guard !gridLayout else {
            cardName = title
            renamingCard = item
            return
        }
        selection = AOMListSelection(entry.id)
        renameOriginal = title
        renameText = title
        renaming = item
        renameGeneration.invalidate()
    }

    private func commitCardRename() {
        guard let item = renamingCard else { return }
        renamingCard = nil
        rename(item.resolve(liveEntry(item.id)), to: cardName)
    }

    private func rename(_ entry: ClipboardEntry?, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let entry, !trimmed.isEmpty, trimmed != entry.title else { return }
        store.rename(entryID: entry.id, title: trimmed)
        toast.show("Renamed to “\(trimmed.prefix(40))”")
    }

    private func cancelRename() {
        guard renamingID != nil else { return }
        renaming = nil
        renameText = ""
        renameOriginal = ""
        renameGeneration.invalidate()
        renameFocused = false
    }

    private func commitRename(_ id: UUID) {
        guard let renaming, renaming.id == id else { return }
        let entry = renaming.resolve(liveEntry(id))
        let typed = renameText, original = renameOriginal
        cancelRename()
        guard let entry, entry.title == original else { return }
        rename(entry, to: typed)
    }

    /// The toast and Edit › Undo each address this command's deletion receipt.
    private func delete(_ entries: [ClipboardEntry]) {
        guard let first = entries.first else { return }
        let ids = entries.map(\.id)
        // The keys land on the item that takes its place, else on the last.
        if let snapshot = liveSnapshot() { selection.remove(Set(ids), from: order(snapshot)) }
        if let renamingID, ids.contains(renamingID) { cancelRename() }
        let store = store
        var receipt: ClipboardStore.DeletionReceipt?
        let revert: @MainActor () -> Void = {
            guard let current = receipt else { return }
            receipt = nil
            _ = store.undoDeletion(current)
        }
        AOMUndo.perform(ClipWords.delete(ids.count), undoManager: undoManager, perform: {
            receipt = store.deleteRecordingReceipt(entryIDs: ids)
        }, revert: revert)
        toast.show("Deleted " + (ids.count == 1 ? "“\(first.title.prefix(40))”" : ClipWords.items(ids.count)), action: revert)
    }

    private func libraryCard(_ entry: ClipboardEntry, side: CGFloat) -> some View {
        let isChosen = selection.contains(entry.id)
        return ClipboardStudioCard(entry: entry, age: AOMRelativeTime.string(entry.lastCopiedAt), cardSide: side,
            query: search.query,
            isSelected: isChosen, keyboardHere: galleryFocused, boards: store.boards,
            mark: selection.isPicking ? isChosen : isChosen && selection.chosen.count > 1 ? true : nil,
            isPicking: selection.isPicking, isAtCursor: selection.isPicking && selection.cursor == entry.id,
            own: { own(entry, $0) }, actions: { actions(on: entry) })
            .equatable()
            .onTapGesture {
                // While several are picked the second click would take it back.
                if NSApp.currentEvent?.clickCount == 2 {
                    if !selection.isPicking, let now = liveEntry(entry.id) { copy([now]) }
                } else {
                    click(entry)
                }
            }
            .accessibilityAddTraits(.aomSelected(isChosen))
            .accessibilityAction(.default) { click(entry) }
            .onDrag {
                guard let current = ClipboardLibraryIntent(entry).resolve(liveEntry(entry.id)) else { return NSItemProvider() }
                return ClipboardStudioDrag.provider(for: current)
            }
            .aomPopover(isPresented: Binding(
                get: { previewID == entry.id && selection.single == entry.id && pageActivity.isActive },
                set: { if !$0, previewID == entry.id { previewID = nil } }
            )) {
                if let current = liveEntry(entry.id) {
                    quickPreview(current)
                }
            }
    }

    /// The library never hands a preview to the shelf's paste controller.
    private func quickPreview(_ entry: ClipboardEntry) -> some View {
        VStack(spacing: AOMSpace.x3) {
            HStack {
                Text(entry.title)
                    .font(AOMFont.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Close") { previewID = nil }
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                ClipboardStudioCard.Preview(entry: entry, large: true)
                    .frame(maxWidth: .infinity, minHeight: AOMSize.tileMin, alignment: .topLeading)
                    .id(entry.contentVersion)
            }
        }
        .padding(AOMSpace.x4)
        .frame(width: 420, height: 300)
        .onKeyPress(phases: .down) { press in
            let modifiers = press.modifiers.intersection([.command, .shift, .option, .control])
            guard modifiers.isEmpty && press.key == .space || modifiers == .command && press.shortcutKey == "y" else { return .ignored }
            previewID = nil
            return .handled
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            HStack(spacing: AOMSpace.x2) { historyControl }.help(headerHelp)
        }
        ToolbarItem(placement: .automatic) { shelfButton }
        ToolbarItem(placement: .automatic) {
            Picker("Layout", selection: $gridLayout) {
                Label("List", systemImage: "list.bullet").tag(false)
                Label("Gallery", systemImage: "square.grid.2x2").tag(true)
            }
            .aomToolbarSegments().labelStyle(.iconOnly).labelsHidden().fixedSize()
            .help("Show a list with the item beside it, or cards")
            .accessibilityIdentifier("ClipboardLibraryLayout")
        }
        ToolbarItem(placement: .automatic) {
            Menu {
                if !gridLayout {
                    Button(showsInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing") {
                        withAnimation(AOMMotion.panel) { showsInspector.toggle() }
                    }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                    Picker("Group History by Age", selection: $historyGrouping) {
                        ForEach(ClipboardLibraryAge.allCases) { Text($0.label).tag($0) }
                    }
                    .help("Groups the unfiltered history list. Archive keeps older copies; nothing is moved or deleted.")
                    Divider()
                }
                Button("Open Shelf", systemImage: "rectangle.bottomthird.inset.filled") { ClipboardPanelController.shared.show() }
                // "History", the page's own word for it; "Recording" is the
                // screen recorder's (Capture, the status menu).
                if saving.canResume {
                    Button("Resume History") { setSaving(true) }
                } else if saving.canPause {
                    Menu("Pause History") {
                        Button("For 5 Minutes") { setSaving(false, for: 300) }
                        Button("For 15 Minutes") { setSaving(false, for: 900) }
                        Button("For 1 Hour") { setSaving(false, for: 3600) }
                        Divider()
                        Button("Until Resumed") { setSaving(false) }
                    }
                }
                Divider()
                // Erase never touches pinned items (the old "Clear All History"
                // deleted pinboard items too, without asking).
                Button("Erase History…", role: .destructive) { pendingHistoryErase = store.reviewHistoryErase() }
                    .disabled(!store.entries.contains { $0.pinboardIDs.isEmpty })
                Divider()
                Button("Clipboard Settings…") { showingSettings = true }
            } label: {
                Label("View", systemImage: "slider.horizontal.3")
            }
            .help("Clipboard inspector and history options")
        }
        // 9.0: one menu with names, where three unlabelled icons stood.
        ToolbarItem(placement: .automatic) {
            Menu {
                PasteRecipesButton()
                CopyRulesButton()
                PasteRunbooksMenu()
                ClipTagsMenu(store: store, search: { search.query = $0 }, toast: toast)
            } label: {
                Label("Recipes, Runbooks and Tags", systemImage: "wand.and.stars")
            }
            .help("Paste recipes, Copy Rules, saved Paste Stacks, and your tags and notes")
            .aomCoachAnchor("clipboard.recipes")
            .aomCoachAnchor("clipboard.runbooks")
            .aomCoachAnchor("clipboard.tags")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("New Text Item…", systemImage: "plus") {
                newText = ""
                showingNewTextSheet = true
            }
            .help("New text item")
            AOMToolbarMoreMenu("More to Add") {
                Button("New Text Item…") { newText = ""; showingNewTextSheet = true }
                Button("New Pinboard…") { presentNewBoard() }
            }
        }
    }

    // MARK: - Pinboards

    private var boardTabs: some View {
        ClipboardPinboardTabs(boards: store.boards, counts: boardCounts, historyCount: store.entries.count,
                              selection: search.board, paused: !saving.status.isSaving,
                              onSelect: { openBoard($0) },
                              onNew: { presentNewBoard() },
                              onRename: { board in
                                  boardNameDraft = board.name
                                  boardBeingRenamed = board
                              },
                              onRecolor: { board, color in store.setBoardColor(id: board.id, color: color) },
                              onDelete: { boardPendingDeletion = store.reviewBoardDeletion(id: $0.id) },
                              onPin: { id, board in
                                  // One of several that are chosen brings them all.
                                  let dragged = selection.contains(id) && selection.chosen.count > 1 ? chosenEntries
                                      : liveEntry(id).map { [$0] } ?? []
                                  let entries = dragged.filter { ClipboardStudioDrag.canPin($0, to: board.id) }
                                  guard !entries.isEmpty else { return }
                                  ClipActionList.setPinned(true, entries, on: board, in: store) { say($0, $1, $2) }
                              },
                              onSmartRules: { smartRulesBoard = $0 },
                              spring: search.spring,
                              isOpen: { store.isBoardOpen($0) })
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Goes to a pinboard, or to the history. 8.9 (R-242): a locked one opens
    /// after Touch ID.
    private func openBoard(_ id: UUID?, then: @escaping @MainActor () -> Void = {}) {
        guard let id else {
            search.board = nil
            return then()
        }
        guard let board = store.boards.first(where: { $0.id == id }) else { return }
        guard !store.isBoardOpen(id) else {
            search.board = id
            return then()
        }
        Task {
            guard await ClipboardBoardLock.unlock(board, in: store) else { return }
            search.board = id
            then()
        }
    }

    private func commitBoardRename() {
        guard let board = boardBeingRenamed else { return }
        boardBeingRenamed = nil
        let name = boardNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != board.name,
              store.boards.contains(where: { $0.id == board.id && $0.name == board.name }) else { return }
        store.renameBoard(id: board.id, name: name)
        toast.show("Renamed to “\(name.prefix(40))”")
    }

    // MARK: - New Board and New Text sheets

    /// `entries`: they go onto it once it is made.
    private func presentNewBoard(pinning entries: [ClipboardEntry] = []) {
        pinsToNewBoard = entries.map(ClipboardLibraryIntent.init)
        newBoardName = ""
        newBoardColor = "blue"
        showingNewBoardSheet = true
    }

    /// A text item typed by hand (the shelf's New Text Item).
    private var newTextSheet: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("New Text Item").font(AOMFont.title).foregroundStyle(AOMColor.text)
            TextEditor(text: $newText)
                .font(AOMFont.body)
                .frame(minHeight: AOMSize.tileMin * 0.75)
                .scrollContentBackground(.hidden)
                .padding(AOMSpace.x1)
                .background(AOMColor.field, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
                .accessibilityLabel("Text")
            HStack {
                Text("Saved in clipboard history, encrypted on this Mac.")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                Spacer()
                Button("Cancel") { showingNewTextSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    let text = newText
                    showingNewTextSheet = false
                    if let entry = store.createTextItem(text) {
                        selection = AOMListSelection(entry.id)
                        toast.show("Added “\(entry.title.prefix(40))”")
                    } else {
                        // Nothing else keeps one out: it is kept in memory
                        // while the history can't be saved.
                        toast.show("Couldn't add the text because it is larger than 20 MB", tone: .danger)
                    }
                }
                .aomPrimaryButton()
                .keyboardShortcut(.defaultAction)
                .disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: AOMSize.readableWidth * 0.7)
    }

    private var newBoardSheet: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            Text("New Pinboard").font(AOMFont.pageStatus).foregroundStyle(AOMColor.text)
            TextField("Name (e.g. Snippets, Colors, Work)", text: $newBoardName)
                .textFieldStyle(.roundedBorder)
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text("Color").font(AOMFont.caption.weight(.medium)).foregroundStyle(AOMColor.textGuide)
                HStack(spacing: AOMSpace.x3) {
                    ForEach(boardColors, id: \.self) { colorName in
                        Button { newBoardColor = colorName } label: {
                            Circle()
                                .fill(clipboardBoardColor(colorName))
                                .frame(width: AOMFeatureSize.swatch, height: AOMFeatureSize.swatch)
                                .overlay(Circle().strokeBorder(AOMColor.text,
                                                               lineWidth: newBoardColor == colorName ? AOMFeatureSize.swatchRing : 0)
                                    .padding(-AOMFeatureSize.swatchRing - 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(colorName.capitalized)
                        .accessibilityAddTraits(.aomSelected(newBoardColor == colorName))
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { showingNewBoardSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Create") {
                    let trimmed = newBoardName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let board = store.createBoard(name: trimmed, color: newBoardColor)
                    showingNewBoardSheet = false
                    guard store.boards.contains(where: { $0.id == board.id }) else {
                        toast.show("Pinboard limit reached", tone: .warning)
                        return
                    }
                    let entries = pinsToNewBoard.compactMap { clip in clip.resolve(store.entries.first { $0.id == clip.id }) }
                    pinsToNewBoard = []
                    guard !entries.isEmpty else { return toast.show("Created pinboard “\(board.name)”") }
                    ClipActionList.setPinned(true, entries, on: board, in: store) { say($0, $1, $2) }
                }
                .aomPrimaryButton()
                .disabled(newBoardName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: AOMFeatureSize.sheetCompact)
    }

    // MARK: - Helpers

    private func copyPreview(_ review: CopyReview) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text(review.recipe.title).aomText(AOMFont.cardTitle, AOMColor.text)
            HStack(alignment: .top, spacing: AOMSpace.x3) {
                rewriteColumn("Original", review.original)
                Divider()
                rewriteColumn("Result", review.result)
            }
            HStack {
                Spacer()
                Button("Cancel") { copyReview = nil }.keyboardShortcut(.cancelAction)
                Button("Copy Result") {
                    copyReview = nil
                    let current = review.entries.compactMap { $0.resolve(liveEntry($0.id)) }
                    guard current.count == review.entries.count else {
                        toast.show("Selection changed. Preview the current items again.", tone: .warning)
                        return
                    }
                    copy(current, as: .rewritten(review.recipe), reviewed: true)
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(AOMSpace.x5)
        .frame(minWidth: 540, idealWidth: 660, minHeight: 300, idealHeight: 400)
    }

    private func rewriteColumn(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text(title).aomText(AOMFont.headline, AOMColor.text)
            ScrollView {
                Text(verbatim: String(text.prefix(4000))).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if text.prefix(4001).count > 4000 {
                Text("First 4,000 characters shown").aomText(AOMFont.caption, AOMColor.textGuide)
            }
        }.frame(maxWidth: .infinity)
    }

    private func copy(_ entries: [ClipboardEntry], as form: ClipActionList.Form = .full, reviewed: Bool = false) {
        let clips = entries.map(ClipboardLibraryIntent.init)
        guard !PresetManager.isUIPreview, !clips.isEmpty else { return }
        let pageGeneration = pageActivity.generation
        var recipe: ClipboardRewrite?
        if case .rewritten(let rewrite) = form {
            if !reviewed {
                let texts = entries.compactMap(\.text)
                guard texts.count == entries.count else { return }
                Task {
                    do {
                        let result = try await Task.detached(priority: .userInitiated) {
                            let original = texts.joined(separator: "\n")
                            let output = try rewrite.apply(to: original)
                            guard output.utf8.count <= ClipboardStore.maximumEntryBytes else { throw ClipboardStore.StoreError.tooLarge }
                            return (original, output)
                        }.value
                        guard pageGeneration == pageActivity.generation, pageActivity.isActive,
                              clips.allSatisfy({ $0.resolve(liveEntry($0.id)) != nil }) else { return }
                        copyReview = CopyReview(entries: clips, recipe: rewrite, original: result.0, result: result.1)
                    } catch { toast.show(error.localizedDescription, tone: .warning) }
                }
                return
            }
            recipe = rewrite
        }
        Task { [recipe] in
            do {
                let copied = try await ClipboardLibraryIntent.write(clips, to: store, plainText: form == .plain, recipe: recipe) { id in
                    guard pageGeneration == pageActivity.generation else { return nil }
                    return liveEntry(id)
                }
                toast.show(recipe.map { "Copied as \($0.title)" } ?? "Copied \(copied)")
            } catch is CancellationError {
                return
            } catch { toast.show("Couldn't copy because \(error.localizedDescription)", tone: .danger) }
        }
    }

    private func deletePendingBoard(_ board: ClipboardStore.BoardDeletionReview, deletingItems: Bool) {
        boardPendingDeletion = nil
        guard let (deleted, receipt) = store.deleteBoard(review: board, deletingItems: deletingItems) else {
            toast.show("Pinboard changed. Nothing was deleted.", tone: .warning)
            return
        }
        if search.board == board.id { search.board = nil }
        toast.show(deleted > 0 ? "Deleted \(board.name) and \(deleted) item\(deleted == 1 ? "" : "s")" : "Deleted \(board.name)",
                   action: { _ = store.undoDeletion(receipt) })
    }

}

/// The grid and its keyboard share the exact same pitch, even after a resize.
enum ClipboardBoardCursor {
    /// A compact board keeps four legible previews at the minimum window.
    /// The actual grid and arrow keys use this one measurement.
    static let libraryGap = AOMSpace.x3
    static func libraryLayout(width: CGFloat) -> (columns: Int, side: CGFloat) {
        layout(width: width, gap: libraryGap, minimumSide: ClipboardStudioCard.compactMinimum)
    }

    static func layout(width: CGFloat, gap: CGFloat, minimumSide: CGFloat = 204) -> (columns: Int, side: CGFloat) {
        let count = columns(width: width, side: minimumSide, gap: gap)
        let available = (width - CGFloat(count - 1) * gap) / CGFloat(count)
        return (count, min(ClipboardStudioCard.side, max(1, available.rounded(.down))))
    }

    static func columns(width: CGFloat, side: CGFloat, gap: CGFloat) -> Int {
        max(1, Int((width + gap) / (side + gap)))
    }

    static func destination(_ key: KeyEquivalent, from index: Int?, count: Int, columns: Int,
                            rtl: Bool = false) -> Int? {
        guard count > 0, columns > 0 else { return nil }
        if key == .home { return 0 }
        if key == .end { return count - 1 }
        guard let index, (0..<count).contains(index) else { return 0 }
        switch key {
        case .leftArrow, .rightArrow:
            let forward = (key == .rightArrow) != rtl
            return min(count - 1, max(0, index + (forward ? 1 : -1)))
        case .upArrow: return index < columns ? index : index - columns
        case .downArrow:
            let nextRow = (index / columns + 1) * columns
            return nextRow < count ? min(index + columns, count - 1) : index
        default: return nil
        }
    }
}

/// A pinboard's colour by name: its dot in the gallery and its colour in the
/// filter bar.
func clipboardBoardColor(_ name: String) -> Color {
    switch name.lowercased() {
    case "blue": return .blue
    case "purple": return .purple
    case "pink": return .pink
    case "red": return .red
    case "orange": return .orange
    case "yellow": return .yellow
    case "green": return .green
    default: return .gray
    }
}

// MARK: - Clipboard Studio Card

private struct ClipboardStudioCard: View, Equatable {
    let entry: ClipboardEntry
    let age: String
    let cardSide: CGFloat
    let query: String
    @State private var isHovered = false
    /// The menu of a right-click, or one of the footer's lists, is open.
    @State private var isMenuOpen = false
    @State private var isListOpen = false
    @State private var characters: (version: UUID, count: Int)?
    let isSelected: Bool
    /// False while the search field has the keyboard: the selection greys.
    let keyboardHere: Bool
    let boards: [ClipboardPinboard]
    /// Whether it is among those being picked; nil: nothing is.
    let mark: Bool?
    let isPicking: Bool
    /// The keys are on it while others are picked.
    let isAtCursor: Bool
    /// Some of what can be done to this one, whatever else is chosen.
    let own: @MainActor (Set<AOMVerb>) -> [AOMBarAction]
    /// The menu.
    let actions: @MainActor () -> [AOMBarAction]
    private var appIcon: NSImage? { AppMetadataCache.shared.icon(for: entry.sourceBundleID) }

    /// What the card shows and what its actions check a clip against; no
    /// payload is compared. Changing focus redraws the selected card. 9.2
    /// (re-review 04-14): the store's revision stood for all of it, so one more
    /// copy, or one pin, drew every card on the page again.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry.looksLike(rhs.entry) && lhs.age == rhs.age &&
        lhs.cardSide == rhs.cardSide && lhs.query == rhs.query &&
        lhs.isSelected == rhs.isSelected && (!lhs.isSelected || lhs.keyboardHere == rhs.keyboardHere) &&
        lhs.mark == rhs.mark && lhs.isPicking == rhs.isPicking && lhs.isAtCursor == rhs.isAtCursor &&
        lhs.boards.elementsEqual(rhs.boards) { $0.id == $1.id && $0.name == $1.name && $0.color == $1.color }
    }

    /// 7.46 (Paste's card): a square object, a header line with the source and
    /// the time, the content as the body, and a quiet footer that turns into
    /// the quick actions on hover. 7.66: the header is one neutral line.
    nonisolated static let side: CGFloat = 232
    /// Room for the header line and at least 100 pt of preview.
    nonisolated static let compactMinimum: CGFloat = 164
    private var compact: Bool { cardSide < Self.side - AOMSpace.x6 }
    static let headerHeight: CGFloat = 36
    static let footerHeight: CGFloat = 34

    private var pinned: [ClipboardPinboard] { boards.filter { entry.pinboardIDs.contains($0.id) } }

    /// The quiet line under the content: what the item is, in numbers or words.
    @ViewBuilder private var metadata: some View {
        if let note = entry.note, entry.hasNote {
            // 8.17 (U02): a note's first line, 60 characters at most; the whole note in help and VoiceOver.
            Label(String((note.split(separator: "\n").first.map(String.init) ?? note).prefix(60)), systemImage: "note.text")
                .help(note)
                .accessibilityLabel("Note: \(note)")
        } else if entry.kind == .text {
            let cached = characters?.version == entry.contentVersion ? characters?.count : nil
            if let count = cached ?? ClipboardCardSnippet.immediateCount(entry.text) {
                Text(count == 1 ? "1 character" : "\(count.formatted()) characters")
            } else {
                // Only visible, long text clips need a separate counting task.
                Text(entry.kind.displayName)
                    .aomVisibleTask(id: entry.contentVersion) {
                        let content = await ClipboardPreviewCache.shared.content(for: entry)
                        guard !Task.isCancelled else { return }
                        characters = (entry.contentVersion, content.characterCount ?? entry.previewText.count)
                    }
            }
        } else {
            Text(nonTextMetadata)
        }
    }

    private var nonTextMetadata: String {
        switch entry.kind {
        case .text: return entry.kind.displayName
        case .file:
            let count = entry.fileURLs.count
            return count == 1 ? "1 file" : "\(count) files"
        case .link, .color, .image:
            return entry.sourceName ?? entry.kind.displayName
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerStrip
            Preview(entry: entry, query: query)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(entry.kind == .image ? AOMColor.sunken : AOMColor.object)
                .clipped()
            footer
        }
        .frame(width: cardSide, height: cardSide)
        // The selection ring and the hover lift come from the object card (7.46).
        .aomObjectCard(selected: isSelected, dimSelection: !keyboardHere, radius: AOMRadius.card)
        .contentShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
        .overlay {
            if isAtCursor {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                    .strokeBorder(AOMColor.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) { AOMPickMark(isPicked: mark).padding(AOMSpace.x2) }
        .aomActionMenu(ring: isSelected || isAtCursor ? nil : AOMRadius.card, isOpen: $isMenuOpen, actions)
        .onHover { isHovered = $0 }
        .aomAnimation(.quick, value: isHovered)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(entry.kind.displayName): \(entry.title)")
        .accessibilityActions { AOMSpokenActions(actions) }
    }

    /// 7.66 (redesign P0): the source as its app's icon at 16 pt beside the
    /// title and the time — not a band of the app's colour, which repeated
    /// one hue across a board of one app's clips.
    private var headerStrip: some View {
        let title = ClipboardCardTitle.header(entry)
        let origin = [entry.sourceName, age].compactMap { $0 }.aomMetaLine()
        return HStack(spacing: AOMSpace.x2) {
            Group {
                if let appIcon {
                    Image(nsImage: appIcon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: entry.kind.symbol).aomText(AOMFont.caption, AOMColor.textSecondary)
                }
            }
            .frame(width: AOMIcon.row, height: AOMIcon.row)
            .accessibilityHidden(true)
            Text(title)
                .aomText(AOMFont.headline, AOMColor.text)
                .lineLimit(1)
            Spacer(minLength: AOMSpace.x1)
            Text(age)
                .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel(origin)
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: compact ? AOMSize.rowStandard : Self.headerHeight)
        .help(origin)
    }

    /// The footer: the metadata at rest; Copy, the pinboards and "…" while
    /// hovered or selected, as at the end of a row. Pinboards are dots at the end.
    private var footer: some View {
        HStack(spacing: AOMSpace.x2) {
            if !isPicking, isHovered || isSelected || isListOpen {
                AOMRowActions(target: "Clip", symbols: own(ClipActionList.row), isOpen: $isListOpen, actions: actions)
                Spacer(minLength: 0)
            } else {
                Image(systemName: entry.kind.symbol)
                    .imageScale(.small)
                    .accessibilityHidden(true)
                metadata
                    .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: AOMSpace.x1)
                let pins = pinned
                if !pins.isEmpty {
                    HStack(spacing: AOMSpace.x1) {
                        ForEach(pins.prefix(4)) { board in
                            Circle().fill(clipboardBoardColor(board.color)).frame(width: 7, height: 7)
                        }
                        if pins.count > 4 {
                            Text("+\(pins.count - 4)").font(AOMFont.caption.monospacedDigit())
                                .foregroundStyle(AOMColor.textGuide)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Pinned to " + pins.map(\.name).joined(separator: ", "))
                }
            }
        }
        .buttonStyle(.borderless)
        .aomText(AOMFont.callout, AOMColor.textGuide)
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: compact ? AOMSize.rowStandard : Self.footerHeight)
        .frame(maxWidth: .infinity)
        .background(AOMColor.sunken)
    }

    nonisolated fileprivate static func isLikelyCode(_ text: String) -> Bool {
        ["func ", "struct ", "class ", "import ", "const ", "var ", "let ", "def ", "return ", "{", "}"].contains { text.contains($0) }
    }
}


extension ClipboardStudioCard {
    /// The content of one item, made for its kind. `large` is the library's
    /// preview pane: full text, a bigger image and the whole link.
    struct Preview: View {
        let entry: ClipboardEntry
        var large = false
        var onOpenLink: (() -> Void)? = nil
        var onImageSummary: ((String) -> Void)? = nil
        var query = ""
        @Environment(\.aomPageActivity) private var pageActivity
        @State private var decoded: (revision: UUID, thumbnail: ClipboardThumbnailCache.Preview)?
        private var thumbnail: ClipboardThumbnailCache.Preview? {
            decoded?.revision == entry.contentVersion ? decoded?.thumbnail : nil
        }

        var body: some View {
            if entry.kind == .image {
                content.aomVisibleTask(id: entry.contentVersion) {
                    guard thumbnail == nil else { return }
                    let snapshot = entry
                    let result = await ClipboardThumbnailCache.shared.preview(of: snapshot)
                    guard !Task.isCancelled, pageActivity.isActive else { return }
                    guard let result else { onImageSummary?("Image unavailable"); return }
                    decoded = (snapshot.contentVersion, result)
                    onImageSummary?(result.dimensions == "Image" ? "Image" : "\(result.dimensions) pixels")
                }
            } else {
                content
            }
        }

        private func textPreview(_ snippet: ClipboardSnippet) -> Text {
            if !large, !query.isEmpty, !ClipboardPanelState.asksForMeaning(query) {
                let search = ClipboardSearchQuery(query)
                if !search.highlightValues.isEmpty {
                    return Text(search.highlighted(entry.text ?? entry.previewText, limit: 280))
                }
            }
            return snippet.isCode ? Text(snippet.colored) : Text(verbatim: snippet.text)
        }

        @ViewBuilder private var content: some View {
            switch entry.kind {
            case .color:
                let hex = entry.text ?? "#000000"
                let swatch = ClipboardColorEditor.color(hex) ?? .black
                let opaque = swatch.withAlphaComponent(1)
                Rectangle().fill(Color(nsColor: swatch))
                    .frame(minHeight: large ? AOMSize.tileMin : nil)
                    .overlay {
                        Text(hex.uppercased())
                            .font(AOMFont.mono.weight(.semibold))
                            .foregroundStyle(AOMSwatchContrast.prefersBlack(opaque) ? Color.black : Color.white)
                            .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x0_5)
                            .background(Color(nsColor: opaque), in: RoundedRectangle(cornerRadius: AOMRadius.panel))
                    }
            case .image:
                if let image = thumbnail?.image {
                    // Edge to edge in a card (Paste); the inspector keeps a margin.
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .padding(large ? AOMSpace.x2 : 0)
                        .overlay(alignment: .bottomTrailing) {
                            if let size = thumbnail?.dimensions {
                                Text(size).font(AOMFont.badge).monospacedDigit()
                                    .padding(.horizontal, AOMSpace.x1).padding(.vertical, AOMSpace.x0_5)
                                    .aomMediaBadge()
                                    .padding(AOMSpace.x2)
                            }
                        }
                } else {
                    Image(systemName: "photo").font(AOMFont.title.weight(.regular)).foregroundStyle(AOMColor.textSecondary)
                }
            case .link:
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    let address = entry.text ?? ""
                    Text(URL(string: address)?.host ?? "Link")
                        .aomText(AOMFont.pageStatus, AOMColor.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(large ? address : String(address.prefix(220)))
                        .aomText(large ? AOMFont.body : AOMFont.callout, AOMColor.textGuide)
                        .lineLimit(large ? nil : 4)
                        .textSelection(.enabled)
                    if large, let onOpenLink {
                        Button("Open in Browser", action: onOpenLink).buttonStyle(AOMSoftButtonStyle())
                    }
                    Spacer(minLength: 0)
                }
                .padding(large ? 0 : AOMSpace.x3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .file:
                VStack(spacing: AOMSpace.x2) {
                    let files = entry.fileURLs
                    if let url = files.first {
                        let side = large ? AOMFeatureSize.fileIconLarge : AOMFeatureSize.fileIcon
                        Image(nsImage: AppMetadataCache.shared.fileIcon(for: url)).resizable().scaledToFit()
                            .frame(width: side, height: side)
                    } else {
                        Image(systemName: "doc.fill").font(AOMFont.hero.weight(.regular)).foregroundStyle(AOMColor.textSecondary)
                    }
                    Text(files.count > 1 ? "\(files.first?.lastPathComponent ?? "") +\(files.count - 1)"
                         : files.first?.lastPathComponent ?? "File")
                        .aomText(AOMFont.caption.weight(.medium), AOMColor.text)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                        // 9.3.1: which files they are; of several only the
                        // first was named anywhere.
                        .help(files.prefix(20).map(\.path).joined(separator: "\n") + (files.count > 20 ? "\n…" : ""))
                }
                .padding(AOMSpace.x2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .text:
                let snippet = ClipboardSnippet.of(entry, limit: large ? 16_000 : 280)
                let code = snippet.isCode
                let prominent = !large && !code && snippet.isShort
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    if prominent {
                        textPreview(snippet)
                            .font(AOMFont.title)
                            .lineLimit(3)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        textPreview(snippet)
                            .aomText(code ? (large ? AOMFont.body : AOMFont.callout).monospaced() : AOMFont.body, AOMColor.text)
                            .lineSpacing(AOMSpace.x0_5)
                            .lineLimit(large ? nil : 6)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, maxHeight: large ? nil : .infinity, alignment: .topLeading)
                            .mask {
                                if large {
                                    Rectangle()
                                } else {
                                    LinearGradient(stops: [.init(color: .black, location: 0.80), .init(color: .clear, location: 1)],
                                                   startPoint: .top, endPoint: .bottom)
                                }
                            }
                    }
                    if large, snippet.isCut {
                        Text("Preview shortened. Copy includes the full text.")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                }
                .padding(large ? 0 : AOMSpace.x3)
                .frame(maxWidth: .infinity, maxHeight: large ? nil : .infinity, alignment: .topLeading)
            }
        }

    }
}

/// The start of a text clip as a card or the detail shows it: cut, told from
/// code and colored once for each content. 9.2 (re-review 04-15): the detail
/// did that for 16,000 characters at every pass of the page.
@MainActor
final class ClipboardSnippet {
    let text: String
    let isCut: Bool
    let isCode: Bool
    let isShort: Bool
    private(set) lazy var colored = ClipboardCodeHighlighter.attributed(text)

    init(_ full: String, limit: Int) {
        let end = full.index(full.startIndex, offsetBy: limit, limitedBy: full.endIndex) ?? full.endIndex
        text = String(full[..<end])
        isCut = end < full.endIndex
        isCode = ClipboardStudioCard.isLikelyCode(text)
        isShort = ClipboardCardSnippet.isShort(text)
    }

    private static let known: NSCache<NSString, ClipboardSnippet> = {
        let cache = NSCache<NSString, ClipboardSnippet>()
        cache.countLimit = 300
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()
    /// 9.3.1: they go three minutes after the last one shown. Colored code is
    /// many small pieces of memory, which the limit above doesn't count.
    private static let idle = ClipboardIdleClear(after: 180) {
        Task { @MainActor in ClipboardSnippet.known.removeAllObjects() }
    }

    static func of(_ entry: ClipboardEntry, limit: Int) -> ClipboardSnippet {
        idle.touch()
        let key = "\(entry.contentVersion.uuidString):\(limit)" as NSString
        if let snippet = known.object(forKey: key) { return snippet }
        let snippet = ClipboardSnippet(entry.text ?? entry.previewText, limit: limit)
        known.setObject(snippet, forKey: key, cost: snippet.text.utf8.count)
        return snippet
    }
}

/// Dragging an item out of the library: its files, its link or its text,
/// the way the shelf hands them to other apps (#100).
@MainActor
enum ClipboardStudioDrag {
    static func provider(for entry: ClipboardEntry) -> NSItemProvider {
        guard !entry.hasExpired(at: Date()) else { return NSItemProvider() }
        let provider = externalProvider(for: entry)
        let id = entry.id
        // Private identity supplements the original public drag representation.
        provider.registerDataRepresentation(forTypeIdentifier: PasteClipboardDrag.entryType, visibility: .ownProcess) { done in
            done(Data(id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }

    static func canPin(_ entry: ClipboardEntry, to board: UUID, now: Date = Date()) -> Bool {
        !entry.pinboardIDs.contains(board) && !entry.hasExpired(at: now)
    }

    private static func externalProvider(for entry: ClipboardEntry) -> NSItemProvider {
        if let url = entry.fileURLs.first {
            return NSItemProvider(object: url as NSURL)
        }
        if entry.kind == .image, let type = entry.imageType { return picture(entry, type: type) }
        if entry.kind == .link, let url = URL(string: (entry.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) {
            return NSItemProvider(object: url as NSURL)
        }
        return NSItemProvider(object: (entry.text ?? entry.title) as NSString)
    }

    /// The picture as it was copied, and as TIFF for an app that takes only
    /// that. 9.2 (re-review 04-17): read when an app asks for it, off the main
    /// thread; taking hold of a card decrypted and decoded it first.
    private static func picture(_ entry: ClipboardEntry, type: String) -> NSItemProvider {
        let provider = NSItemProvider()
        let tiff = NSPasteboard.PasteboardType.tiff.rawValue
        for wanted in type == tiff ? [tiff] : [type, tiff] {
            provider.registerDataRepresentation(forTypeIdentifier: wanted, visibility: .all) { done in
                DispatchQueue.global(qos: .userInitiated).async {
                    let data = entry.imageData(caching: false)
                    let picture = wanted == type ? data : data.flatMap { NSBitmapImageRep(data: $0)?.tiffRepresentation }
                    done(picture, picture == nil ? CocoaError(.fileReadUnknown) : nil)
                }
                return nil
            }
        }
        return provider
    }
}

/// D16: which saved pinboard and type filter to restore. A pinboard that was
/// deleted meanwhile, or a value an older build wrote, restores nothing.
enum ClipboardLibraryFilterMemory {
    static func restore(board: String, kind: String, boards: [UUID]) -> (board: UUID?, kind: ClipboardEntry.Kind?) {
        let id = UUID(uuidString: board).flatMap { boards.contains($0) ? $0 : nil }
        return (id, ClipboardEntry.Kind(rawValue: kind))
    }
}

/// 7.34 (spec UX-03): a locked history says why in one line, when AOM asks
/// again, and offers Try Again; while macOS shows its prompt it says to answer
/// it. The list comes back by itself once the key is allowed (the store
/// publishes the loaded history). Shown on the Clipboard page and the shelf.
struct ClipboardLockNotice: View {
    @ObservedObject var store: ClipboardStore
    var compact = false

    var body: some View {
        if store.storageStatus == .transientFailure {
            // One line when it fits; in a narrow shelf or a longer
            // translation the sentences wrap and the action goes under them.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) {
                    lock
                    sentences(wrap: false)
                    Spacer(minLength: AOMSpace.x2)
                    action
                }
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    HStack(alignment: .top, spacing: AOMSpace.x2) { lock; sentences(wrap: true) }
                    action
                }
            }
            .padding(.horizontal, compact ? AOMSpace.x3 : AOMSpace.x4)
            .padding(.vertical, compact ? AOMSpace.x1 + AOMSpace.x0_5 : AOMSpace.x2)
            .background(AOMColor.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            // 7.35 (review): the button keeps its own focus for VoiceOver and
            // the keyboard; the sentences read as one.
            .accessibilityElement(children: .contain)
        }
    }

    private var lock: some View {
        Image(systemName: "lock.fill")
            .foregroundStyle(AOMColor.warningText)
            .accessibilityHidden(true)
    }

    private func sentences(wrap: Bool) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Text(ClipboardEmptyContent.lockReason)
                .aomText(AOMFont.callout.weight(.medium), AOMColor.warningText)
            Text(ClipboardEmptyContent.lockRetryTimes)
                .aomText(AOMFont.caption, AOMColor.textGuide)
        }
        .lineLimit(wrap ? nil : 1)
        .fixedSize(horizontal: false, vertical: wrap)
        .accessibilityElement(children: .combine)
        // 7.36 (Codex Clipboard P1): VoiceOver can try again from the notice.
        .accessibilityActions {
            if !store.isLoading {
                Button("Try Again") { Task { await store.retrySavingNow() } }
            }
        }
    }

    @ViewBuilder private var action: some View {
        if store.isLoading {
            HStack(spacing: AOMSpace.x1) {
                ProgressView().controlSize(.small)
                Text("Requesting Keychain access…")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
            }
        } else {
            Button("Try Again") { Task { await store.retrySavingNow() } }
                .controlSize(compact ? .small : .regular)
                .help("Ask macOS for access to the key that unlocks clipboard history")
        }
    }
}
