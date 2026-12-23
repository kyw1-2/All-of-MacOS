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
/// 1,200-pixel copy just to build a label. Hidden content is not summarized.
enum ClipboardReadingPlan {
    static func requestsSummary(kind: ClipboardEntry.Kind, concealed: Bool, detailsVisible: Bool,
                                immediateCount: Int? = nil) -> Bool {
        !concealed && kind != .image && (detailsVisible || (kind == .text && immediateCount == nil))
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
        _ = try await commit(to: store, plainText: plainText, recipe: recipe, playSound: playSound, current: current) { live in
            title = String(ClipboardSecretDisplay.title(live).prefix(40))
        }
        return title
    }

    /// For paste delivery, return the store's exact committed change count.
    /// Don't classify or retain a title that won't be shown.
    @MainActor
    func writeVersion(to store: ClipboardStore, plainText: Bool = false, playSound: Bool = false,
                      current: @MainActor () -> ClipboardEntry?) async throws -> Int {
        try await commit(to: store, plainText: plainText, recipe: nil, playSound: playSound, current: current) { _ in }
    }

    /// The caller owns visibility, selection and page generation. Ask for its
    /// current target both on task entry and after background preparation.
    /// A successful write can then reorder the list; the store's subsequent
    /// Paste Once hook belongs to that write, not to a new selection.
    @MainActor
    private func commit(to store: ClipboardStore, plainText: Bool, recipe: ClipboardRewrite?, playSound: Bool,
                        current: @MainActor () -> ClipboardEntry?,
                        onAdmission: @MainActor (ClipboardEntry) -> Void) async throws -> Int {
        try Task.checkCancellation()
        guard !PresetManager.isUIPreview, resolve(current()) != nil else { throw CancellationError() }
        var admitted = false
        return try await store.writeAsync(entryIDs: [id], plainText: plainText, recipe: recipe, playSound: playSound,
            shouldCommit: {
                if admitted { return true }
                guard let live = resolve(current()) else { return false }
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
    private let preferences = ClipboardPreferences.shared
    @StateObject private var observation = AOMPageObservation([ClipboardStore.shared.aomChanges, ClipboardPreferences.shared.aomChanges])
    @StateObject private var engine = ClipboardLibraryEngine()
    @StateObject private var search = ClipboardPanelState()
    // 7.66 (redesign P0): a list with the item beside it by default, as Notes
    // and Mail; a saved Gallery choice stays, and the toolbar switches both.
    @AppStorage("AOMClipboardGridLayout") private var gridLayout = false
    @AppStorage("AOMClipboardHistoryGrouping") private var historyGrouping = ClipboardLibraryAge.oneDay
    @State private var ageCache = ClipboardLibraryAgeCache()
    @State private var calendarDay = Date()
    @State private var target = AOMActionTarget<UUID>()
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
    @AOMStoredWidth("AOMClipboardListWidth") private var listWidth: Double = 294
    /// Workbench 2 (D15, D09): the selected item's details in a trailing
    /// inspector when the window has room; in the detail otherwise.
    @AppStorage("AOMClipboardInspector") private var showsInspector = true
    @State private var inspectorBeside = false
    /// D16: the pinboard and type the library was narrowed to, kept across
    /// the page being rebuilt (LRU eviction, relaunch). The search text isn't.
    @AppStorage("AOMClipboardLibraryBoard") private var savedBoard = ""
    @AppStorage("AOMClipboardLibraryKind") private var savedKind = ""
    @Environment(\.undoManager) private var undoManager
    @State private var showingNewTextSheet = false
    @State private var newText = ""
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
        if target.selected.flatMap({ snapshot.index(of: $0) }) == nil {
            target.selected = ageSections(snapshot).first?.rows.first?.id ?? first.id
        }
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

    /// What the page is and what it holds, the switch that saves, the shelf.
    private var pageHeader: some View {
        AOMPageHeader("Clipboard", subtitle: subtitle, help: headerHelp) {
            historyControl
            Button { ClipboardPanelController.shared.show() } label: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AOMSpace.x2) {
                        Label("Open Shelf", systemImage: "rectangle.bottomthird.inset.filled")
                        if let shortcut = ClipboardShortcuts.shared.shortcut(for: .history) {
                            AOMShortcutKeys(shortcut: shortcut)
                        }
                    }.fixedSize()
                    Label("Open Shelf", systemImage: "rectangle.bottomthird.inset.filled").fixedSize()
                }
            }
            .accessibilityLabel("Open Shelf")
            .aomCoachAnchor("clipboard.openShelf")
            .help("Browse and paste recent copies without leaving your app")
        }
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
                    "selected": target.selected.map { search.displayedIDs.contains($0) } ?? false,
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
                pageHeader.padding(.horizontal, AOMSpace.pageMargin)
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
                            .id(preferences.concealSecrets)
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
        .onChange(of: preferences.concealSecrets) { _, _ in
            previewID = nil
            cancelRename()
        }
        .aomSheet(item: $smartRulesBoard) { board in
            SmartPinboardRulesSheet(board: board, store: store)
        }
        // 8.16 (N06): Save as Runbook… from the Paste Stack, and the runbook list.
        .modifier(PasteRunbookPageSheets())
        // 8.17 (U01): the Recipes sheet.
        .modifier(PasteRecipePageSheet())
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
        .onChange(of: target.selected) { _, id in
            if renamingID != id { cancelRename() }
            if previewID != id { previewID = nil }
        }
        .onChange(of: gridLayout) { _, _ in cancelRename(); previewID = nil }
        .onChange(of: store.boards.map(\.id)) { _, ids in
            if let board = search.board, !ids.contains(board) { search.board = nil; target.selected = nil }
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
            target.selected = sample.id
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

    /// Compare the fields the action bar actually shows or validates. No
    /// concatenating UUID strings, retaining clip payloads or board item orders.
    private struct BarKey: Equatable {
        struct Board: Equatable { let id: UUID; let name: String }
        let item: ClipboardLibraryIntent
        let title: String
        let gallery: Bool
        let boards: [Board]
    }

    private var clipboardBarKey: BarKey? {
        guard let entry = liveEntry() else { return nil }
        return BarKey(item: ClipboardLibraryIntent(entry), title: ClipboardSecretDisplay.title(entry),
                      gallery: gridLayout,
                      boards: store.boards.prefix(4).map { BarKey.Board(id: $0.id, name: $0.name) })
    }

    /// 7.16 (GPT V03): the bar's buttons find the item and the board again
    /// by id when pressed; one deleted or renamed meanwhile isn't acted on
    /// through a stale copy.
    private func liveEntry(expecting id: UUID? = nil, addressedTo row: UUID? = nil) -> ClipboardEntry? {
        guard pageActivity.isActive, search.board.map({ id in store.boards.contains { $0.id == id } }) != false else { return nil }
        // Refresh against the current query/revision *before* inspecting pending.
        // This also blocks a shortcut in the same turn as a query change.
        return search.displayedSnapshot(in: store)?.resolve(target, addressedTo: row, expecting: id)
    }

    /// The shell displays three direct buttons, then More. List already
    /// shows a preview; only Gallery needs that action in the bar.
    static func selectionActions(gallery: Bool, copy: @escaping @MainActor (Bool) -> Void,
                                 preview: @escaping @MainActor () -> Void,
                                 queue: @escaping @MainActor () -> Void) -> [AOMBarAction] {
        let hue = AOMModule.clipboard.hue
        let primary = AOMBarAction(id: "clip.copy", title: "Copy", identity: AOMIdentity(symbol: "doc.on.doc", color: hue),
                                   run: { copy(false) }, key: SwiftUI.KeyboardShortcut(.return, modifiers: .command))
        let plain = AOMBarAction(id: "clip.plain", title: "Copy as Plain Text", identity: AOMIdentity(symbol: "textformat", color: hue),
                                 run: { copy(true) })
        let stack = AOMBarAction(id: "clip.stack.add", title: "Add to Paste Stack",
                                 identity: AOMIdentity(symbol: "square.stack", color: hue), run: queue)
        guard gallery else { return [primary, plain, stack] }
        let look = AOMBarAction(id: "clip.preview", title: "Preview", identity: AOMIdentity(symbol: "eye", color: hue),
                                run: preview)
        return [primary, look, stack, plain]
    }

    private func clipboardBarContext() -> AOMBarContext? {
        guard let key = clipboardBarKey else { return nil }
        let hue = AOMModule.clipboard.hue
        let item = key.item
        let resolve: @MainActor () -> ClipboardEntry? = {
            item.resolve(liveEntry(expecting: item.id), matchingBoards: true)
        }
        var actions = Self.selectionActions(gallery: key.gallery, copy: { plain in
            guard resolve() != nil else { return }
            copy(item, plainText: plain)
        }, preview: {
            guard gridLayout, resolve() != nil else { return }
            galleryFocused = true
            previewID = item.id
        }, queue: {
            queueForLater(item, current: resolve())
        })
        if !key.gallery {
            actions.append(AOMBarAction(id: "clip.rename", title: "Rename", identity: AOMIdentity(symbol: "pencil", color: hue),
                                        run: { if let now = resolve() { beginRename(now) } }))
        }
        for board in key.boards {
            let pinned = item.boards.contains(board.id)
            actions.append(AOMBarAction(id: "clip.pin.\(board.id)", title: pinned ? "Unpin from \(board.name)" : "Pin to \(board.name)",
                                        identity: AOMIdentity(symbol: pinned ? "pin.slash" : "pin", color: hue),
                                        run: {
                                            guard let now = resolve(),
                                                  store.boards.contains(where: { $0.id == board.id && $0.name == board.name }) else { return }
                                            togglePin(now, boardID: board.id)
                                        }))
        }
        actions.append(AOMBarAction(id: "clip.delete", title: "Delete", identity: AOMIdentity(symbol: "trash", color: AOMColor.danger),
                                    run: { if let now = resolve() { delete(now) } }))
        let title = key.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return AOMBarContext(title: title.isEmpty ? "Selected item" : String(title.prefix(60)), actions: actions)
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
            ClipboardKeyHints()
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
                    if target.selected == nil {
                        galleryHints(entries)
                            .padding(.horizontal, AOMSpace.pageMargin)
                            .frame(minHeight: AOMSize.actionBarHeight)
                    }
                }
                .focusable()
                .focusEffectDisabled()
                .focused($galleryFocused)
                .onKeyPress(.space, phases: .down) { press in
                    guard press.modifiers.intersection([.command, .shift, .option, .control]).isEmpty,
                          let entry = liveEntry() else { return .ignored }
                    previewID = previewID == entry.id ? nil : entry.id
                    return .handled
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .escape]) { press in
                    guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty,
                          pageActivity.isActive else { return .ignored }
                    if press.key == .escape {
                        if previewID != nil {
                            previewID = nil
                            return .handled
                        }
                        guard target.selected != nil else { return .ignored }
                        target.selected = nil
                        return .handled
                    }
                    guard let current = search.displayedSnapshot(in: store),
                          let index = ClipboardBoardCursor.destination(press.key,
                            from: target.selected.flatMap { current.index(of: $0) },
                            count: current.ids.count, columns: columns, rtl: layoutDirection == .rightToLeft)
                    else { return .ignored }
                    let id = current.ids[index]
                    target.selected = id
                    proxy.scrollTo(id)
                    return .handled
                }
                .onKeyPress(.return) { copyFromSelection() }
                .onKeyPress(characters: .init(charactersIn: "cC")) { press in copyFromSelection(press) }
                .onKeyPress(phases: .down) { press in filterFromCollection(press, focused: galleryFocused) }
                .aomPageDeleteCommand { if let entry = liveEntry() { delete(entry) } }
                .accessibilityLabel("Clipboard items")
                .accessibilityHint("Type to filter, or press Command F to focus search.")
                // 7.66: switching from the list keeps the same item in view.
                .task { if let id = target.selected { proxy.scrollTo(id, anchor: .center) } }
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
        let preview = snapshot.preview(selected: target.selected, fallback: fallback)
        let previewID = preview?.id
        let concealed = preview.map { ClipboardSecretDisplay.conceals($0) } ?? false
        let terms = ClipboardCardTitle.highlightTerms(search.query)
        // AOMListDetail draws plain columns and protects the detail's
        // minimum width by temporarily narrowing the list.
        return AOMListDetail(listWidth: $listWidth, listInset: AOMSpace.pageMargin,
                             showsInspector: $showsInspector, narrowInspector: .inDetail,
                             onArrangementChange: { inspectorBeside = $0.showsInspectorBeside }) {
            clipboardListColumn(entries, sections: sections, terms: terms, previewID: previewID)
        } detail: {
            clipboardListDetail(preview, concealed: concealed)
        } inspector: {
            if showsInspector && inspectorBeside { inspector(preview, hidden: concealed).aomPaneCard([.vertical, .trailing]) }
        }
        .aomListDetailSelection(target.selected)
    }

    private func clipboardListDetail(_ preview: ClipboardEntry?, concealed: Bool) -> some View {
        Group {
            if let preview {
                detailPane(preview, hidden: concealed)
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
        let remove: (() -> Void)? = liveEntry().map { entry in
            let item = ClipboardLibraryIntent(entry)
            return {
                if let now = item.resolve(liveEntry(expecting: item.id), matchingBoards: true) { delete(now) }
            }
        }
        return AOMAddRemoveBar(addLabel: "New Text Item", add: {
            newText = ""
            showingNewTextSheet = true
        }, removeLabel: "Delete Item", remove: remove) {
            Button("New Pinboard…") { presentNewBoard() }
            Button("Open Shelf") { ClipboardPanelController.shared.show() }
            Divider()
            Button("Erase History…", role: .destructive) { pendingHistoryErase = store.reviewHistoryErase() }
                .disabled(!store.entries.contains { $0.pinboardIDs.isEmpty })
        }
    }

    private func clipboardNativeList(_ entries: [ClipboardEntry], sections: [ClipboardLibraryAge.Section],
                                     terms: [String], previewID: UUID?, proxy: ScrollViewProxy) -> some View {
        let rows = List(selection: $target.selected) {
            clipboardListRows(entries, sections: sections, terms: terms, previewID: previewID)
        }
        let styled = rows
            // 7.66: switching from the gallery keeps the same item in view.
            .task { if let id = target.selected { proxy.scrollTo(id, anchor: .center) } }
            // Plain rows with hairlines; no striped fills below the history.
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .aomSoftSelection()
            .focused($listFocused)
            .scrollContentBackground(.hidden)
            // Two-line rows (title over source and time), as Mail.
            .environment(\.defaultMinListRowHeight, AOMSize.listRowDouble)
        let interactive = styled
            .onKeyPress(.return) { copyFromSelection() }
            .onKeyPress(characters: .init(charactersIn: "cC")) { press in copyFromSelection(press) }
            .onKeyPress(phases: .down) { press in filterFromCollection(press, focused: listFocused) }
            .onChange(of: historyGrouping) { _, _ in
                if let id = target.selected { proxy.scrollTo(id, anchor: .center) }
            }
            .aomPageDeleteCommand(perform: deleteSelectedLibraryItem)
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

    private func deleteSelectedLibraryItem() {
        if let entry = liveEntry() { delete(entry) }
    }

    private func ageSections(_ snapshot: ClipboardResultSnapshot) -> [ClipboardLibraryAge.Section] {
        guard !gridLayout, ClipboardLibraryAge.usesSections(historyGrouping,
                    hasQueryOrFilters: !search.query.isEmpty || search.hasFacetFilters,
                    hasPinboard: search.board != nil) else { return [] }
        return ageCache.sections(snapshot, age: historyGrouping, now: calendarDay)
    }

    /// `showsPin`: not in the Pinned section, whose title already says it.
    private func presentedRow(_ entry: ClipboardEntry, matching terms: [String], previewID: UUID?, showsPin: Bool = true) -> some View {
        libraryRow(entry, matching: terms, showsPin: showsPin)
            .listRowSeparator(.hidden)
            .aomRowPlate(target.selected.map { $0 == entry.id } ?? (previewID == entry.id))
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
        var next = target
        next.reconcile(in: ids, pending: pending)
        if next != target { target = next }
        if let renamingID, pending || !ids.contains(renamingID) { cancelRename() }
        if let previewID, pending || !ids.contains(previewID) { self.previewID = nil }
    }

    private func copyFromSelection(_ press: KeyPress? = nil) -> KeyPress.Result {
        if let press, press.modifiers != .command && press.modifiers != [.command, .shift] { return .ignored }
        guard let entry = liveEntry() else { return .ignored }
        copy(ClipboardLibraryIntent(entry))
        return .handled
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

    /// 7.66 (redesign P0): an item as Notes and Mail list one — the source
    /// app's icon (the picture, the colour), the title in Headline over the
    /// kind and the source, the time at the end. Hierarchical styles turn
    /// white on selection.
    private func libraryRow(_ entry: ClipboardEntry, matching terms: [String], showsPin: Bool) -> some View {
        let detail = [entry.kind.displayName, Self.listSource(entry)].compactMap { $0 }.aomMetaLine()
        return HStack(spacing: AOMSpace.x3) {
            ClipboardRowLead(entry: entry, concealed: ClipboardSecretDisplay.conceals(entry))
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(ClipboardCardTitle.list(entry, matching: terms))
                    .font(AOMFont.headline)
                    .lineLimit(1)
                    // 7.21 (HIG Lists and tables): a link or file keeps its
                    // beginning and its end ("developer.apple.com/…/sidebars").
                    .truncationMode(entry.kind == .link || entry.kind == .file ? .middle : .tail)
                Text(detail)
                    .aomText(AOMFont.callout, .aomGuide)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x1)
            VStack(alignment: .trailing, spacing: AOMSpace.x0_5) {
                Text(AOMRelativeTime.string(entry.lastCopiedAt))
                    .aomText(AOMFont.caption.monospacedDigit(), .aomGuide)
                    .lineLimit(1)
                if showsPin, !entry.pinboardIDs.isEmpty {
                    Image(systemName: "pin.fill").font(AOMFont.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("Pinned")
                }
            }
            .fixedSize()
        }
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: ClipboardRowLead.side + AOMSpace.x2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .help(ClipboardSecretDisplay.title(entry))
        .tag(entry.id)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            copy(ClipboardLibraryIntent(entry), fromRow: true)
        })
        .onDrag {
            ClipboardLibraryIntent(entry).resolve(liveEntry(addressedTo: entry.id))
                .map(ClipboardStudioDrag.provider(for:)) ?? NSItemProvider()
        }
        .contextMenu { entryMenu(entry) }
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

    /// A row explicitly names its target. The selected reader menu instead
    /// follows the action bar, and cannot act after the selection has changed.
    @ViewBuilder private func entryMenu(_ entry: ClipboardEntry, fromRow: Bool = true) -> some View {
        let expected = fromRow ? nil : entry.id
        let addressed = fromRow ? entry.id : nil
        let item = ClipboardLibraryIntent(entry)
        let resolve: () -> ClipboardEntry? = {
            item.resolve(liveEntry(expecting: expected, addressedTo: addressed), matchingBoards: true)
        }
        if fromRow {
            Button("Copy") { copy(item, fromRow: true) }
        } else {
            Button("Copy") { copy(item) }
                .aomShortcut("c", modifiers: [.command, .shift])
        }
        Button("Add to Paste Stack") { queueForLater(ClipboardLibraryIntent(entry), current: resolve()) }
        // 8.16 (N03): a card that floats over other apps; never for a secret.
        if entry.text != nil, !entry.hasImageRepresentation, entry.fileURLs.isEmpty, !ClipboardSecretDisplay.conceals(entry) {
            Button("Pin as Card") { if let now = resolve() { ReferenceCardController.shared.pin(entry: now) } }
        }
        // 8.17 (U02): tags and the note, never on a hidden secret.
        if !ClipboardSecretDisplay.conceals(entry) {
            Menu("Tags") {
                ForEach(store.tagCounts.prefix(12), id: \.tag) { known in
                    Toggle(known.tag, isOn: Binding(
                        get: { entry.tagList.contains { ClipboardTags.same($0, known.tag) } },
                        set: { on in
                            if on { store.addTags([known.tag], to: [entry.id]) } else { store.removeTag(known.tag, from: [entry.id]) }
                        }))
                }
                if !store.tagCounts.isEmpty { Divider() }
                Button("Add Tags…") { promptForTags(entry.id) }
            }
            if entry.hasNote {
                Button("Clear Note") {
                    let snapshot = store.clearNotes([entry.id])
                    toast.show("Note cleared", actionTitle: "Undo") { store.restoreNotes(snapshot) }
                }
            }
        }
        if entry.kind == .text || entry.kind == .link {
            Button("Copy as Plain Text") {
                copy(item, fromRow: fromRow, plainText: true)
            }
            // 8.13 (spec C01): the same text, rewritten on its way out.
            if !ClipboardSecretDisplay.conceals(entry) {
                Menu("Copy As") {
                    ForEach(ClipboardRecipe.allCases) { recipe in
                        Button(recipe.title) { copy(item, fromRow: fromRow, recipe: .builtIn(recipe)) }
                            .help(recipe.help)
                    }
                    // 8.17 (U01): the person's own recipes.
                    PasteRecipeMenuSection { copy(item, fromRow: fromRow, recipe: .recipe($0)) }
                }
            }
        }
        if entry.kind == .link, !ClipboardSecretDisplay.conceals(entry) {
            Button("Open Link") { openLink(resolve()) }
        }
        if !entry.fileURLs.isEmpty, !ClipboardSecretDisplay.conceals(entry) {
            Button("Show in Finder") { revealFiles(resolve(), version: entry.contentVersion) }
        }
        if !gridLayout {
            Button("Rename") { if let now = resolve() { beginRename(now) } }
        }
        if !store.boards.isEmpty, fromRow || ClipboardSecretDisplay.conceals(entry) {
            Menu("Pinboards") { pinboardChoices(entry, resolve: resolve) }
        }
        Divider()
        Button("Delete", role: .destructive) { if let now = resolve() { delete(now) } }
    }

    /// Keep a menu that was already open from turning an intended Pin
    /// into an Unpin after another window updates the same board.
    private func pinboardChoices(_ entry: ClipboardEntry, resolve: @escaping () -> ClipboardEntry?) -> some View {
        ForEach(store.boards) { board in
            let pinned = entry.pinboardIDs.contains(board.id)
            Button(pinned ? "Unpin from \(board.name)" : "Pin to \(board.name)") {
                guard let current = ClipboardLibraryIntent(entry).resolve(resolve(), matchingBoards: true),
                      store.boards.contains(where: { $0.id == board.id && $0.name == board.name }) else { return }
                togglePin(current, boardID: board.id)
            }
        }
    }

    private func openLink(_ entry: ClipboardEntry?) {
        guard let entry, !ClipboardSecretDisplay.conceals(entry), entry.kind == .link, let text = entry.text,
              let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        NSWorkspace.shared.open(url)
    }

    private func revealFiles(_ entry: ClipboardEntry?, version: UUID) {
        guard !PresetManager.isUIPreview, let entry, entry.contentVersion == version,
              !ClipboardSecretDisplay.conceals(entry), !entry.fileURLs.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(entry.fileURLs)
    }

    /// Like a document reader, actions stay with the item's name while
    /// long copied text scrolls. Media get a well, prose gets the page.
    private func detailPane(_ entry: ClipboardEntry, hidden: Bool) -> some View {
        let beside = showsInspector && inspectorBeside
        let detailsVisible = beside || expandedDetails
        // Default previews need only a character count. The shared snippet
        // helper bounds this work to 512 UTF-8 bytes on the first render.
        let immediate = !hidden && !detailsVisible && entry.kind == .text
            ? ClipboardCardSnippet.immediateCount(entry.text) : nil
        let cached = detailContent?.version == entry.contentVersion ? detailContent : nil
        let wantsSummary = cached == nil && ClipboardReadingPlan.requestsSummary(
            kind: entry.kind, concealed: hidden, detailsVisible: detailsVisible, immediateCount: immediate)
        return VStack(spacing: 0) {
            detailHeader(entry, hidden: hidden)
                .padding(.horizontal, AOMSpace.x5)
                .padding(.vertical, AOMSpace.x4)
            AOMDivider().padding(.horizontal, AOMSpace.x5)
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.x4) {
                    readingSurface(entry, hidden: hidden)
                    // 8.17 (U02): the item's own note and tags.
                    ClipNotesTagsEditor(store: store, entry: entry, hidden: hidden)
                    if !hidden, !entry.fileURLs.isEmpty {
                        Button("Show in Finder", systemImage: "folder") {
                            revealFiles(liveEntry(addressedTo: entry.id), version: entry.contentVersion)
                        }
                        .buttonStyle(AOMSoftButtonStyle())
                    }
                    if !beside {
                        DisclosureGroup(isExpanded: $expandedDetails) {
                            if expandedDetails {
                                ForEach(details(entry, hidden: hidden)) { row in detailRow(row.label, row.value) }
                            }
                        } label: {
                            HStack(spacing: AOMSpace.x2) {
                                Text("Details")
                                if !hidden, !expandedDetails, entry.kind == .text,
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
        guard let current = liveEntry(addressedTo: shown.id), current.contentVersion == shown.contentVersion,
              !ClipboardSecretDisplay.conceals(current) else { return nil }
        return current
    }

    private func readingSurface(_ entry: ClipboardEntry, hidden: Bool) -> some View {
        let media = entry.kind == .image || entry.kind == .color
        let well = media || entry.kind == .file || hidden
        // Prose has no well round it, so no corners to clip its first letter.
        let shape = RoundedRectangle(cornerRadius: well ? AOMRadius.card : 0, style: .continuous)
        return ClipboardStudioCard.Preview(entry: entry, large: true, onOpenLink: {
            openLink(liveEntry(expecting: entry.id))
        }, onImageSummary: { size in
            guard !hidden, liveReadableEntry(matching: entry) != nil else { return }
            detailContent = (entry.contentVersion, size, nil)
        }, concealed: hidden)
        .frame(maxWidth: .infinity, minHeight: media ? AOMSize.tileMin : AOMSize.textPreviewMinHeight,
               alignment: well ? .center : .topLeading)
        // Prose reads straight off the card; a picture, a file or a hidden
        // item sits in a well.
        .padding(media || !well ? 0 : AOMSpace.x4)
        .background { if well { shape.fill(AOMColor.sunken) } }
        .clipShape(shape)
        .onDrag { liveEntry(expecting: entry.id).map(ClipboardStudioDrag.provider(for:)) ?? NSItemProvider() }
    }

    /// The fixed metadata of an item, in one order for the detail and the
    /// inspector: what it is, where and when it came from, how big, where pinned.
    private struct DetailRow: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private func details(_ entry: ClipboardEntry, hidden: Bool) -> [DetailRow] {
        [DetailRow(label: "Kind", value: entry.kind.displayName),
         DetailRow(label: "From", value: entry.sourceName ?? "Unknown app"),
         DetailRow(label: "Copied", value: entry.lastCopiedAt.formatted(date: .abbreviated, time: .shortened)),
         DetailRow(label: "Contents", value: hidden ? "Hidden" :
            (detailContent?.version == entry.contentVersion ? detailContent?.summary ?? "…" : "…")),
         DetailRow(label: "Pinboards", value: pinboardNames(entry) ?? "None")]
    }

    /// The trailing inspector: the selected item's details as aligned
    /// label/value rows (AOMInspectorRow), nothing when no item is selected.
    @ViewBuilder private func inspector(_ entry: ClipboardEntry?, hidden: Bool) -> some View {
        AOMInspector {
            if let entry {
                AOMInspectorSection("Details", showsDivider: false) {
                    ForEach(details(entry, hidden: hidden)) { row in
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

    private func detailHeader(_ entry: ClipboardEntry, hidden: Bool) -> some View {
        let title = ClipboardCardTitle.reader(entry, concealed: hidden)
        let unavailable = liveEntry(addressedTo: entry.id)?.contentVersion != entry.contentVersion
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
                                  liveEntry(expecting: entry.id) != nil else { return }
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
            if target.selected != entry.id {
                Button { copy(ClipboardLibraryIntent(entry), fromRow: true) } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(AOMSoftButtonStyle())
                .fixedSize()
                .disabled(unavailable)
                .aomShortcut("c", modifiers: [.command, .shift])
                .help("Copy this item (⇧⌘C, or press Return in the list)")
                AOMIconButton("square.stack", label: "Add to Paste Stack") {
                    queueForLater(ClipboardLibraryIntent(entry), current: liveEntry(addressedTo: entry.id))
                }
                .help("Add to Paste Stack without starting collection")
                .disabled(unavailable)
            } else if !hidden, !store.boards.isEmpty {
                Menu {
                    pinboardChoices(entry) { liveEntry(expecting: entry.id) }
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
            AOMIconMenu(label: "More actions", help: "More actions for this item") {
                entryMenu(entry, fromRow: target.selected != entry.id)
            }
            .disabled(unavailable)
        }
    }

    private func beginRename(_ entry: ClipboardEntry) {
        let item = ClipboardLibraryIntent(entry)
        guard !gridLayout, let live = item.resolve(liveEntry(addressedTo: entry.id)),
              live.title == entry.title else { return }
        target.selected = entry.id
        renameOriginal = ClipboardSecretDisplay.conceals(live) ? "" : live.title
        renameText = renameOriginal
        renaming = item
        renameGeneration.invalidate()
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
        let entry = renaming.resolve(liveEntry(expecting: id))
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        let original = renameOriginal
        cancelRename()
        guard let entry, !trimmed.isEmpty, trimmed != entry.title,
              (ClipboardSecretDisplay.conceals(entry) ? "" : entry.title) == original else { return }
        store.rename(entryID: id, title: trimmed)
        toast.show(ClipboardSecretDisplay.conceals(entry) ? "Renamed hidden item" : "Renamed to “\(trimmed.prefix(40))”")
    }

    /// The toast and Edit › Undo each address this command's deletion receipt.
    private func delete(_ entry: ClipboardEntry) {
        let id = entry.id
        if target.selected == id { target.selected = nil }
        if renamingID == id { cancelRename() }
        let store = store
        var receipt: ClipboardStore.DeletionReceipt?
        let revert: @MainActor () -> Void = {
            guard let current = receipt else { return }
            receipt = nil
            _ = store.undoDeletion(current)
        }
        AOMUndo.perform("Delete Item", undoManager: undoManager, perform: {
            receipt = store.deleteRecordingReceipt(entryIDs: [id])
        }, revert: revert)
        // 7.40.1: toasts name a hidden secret by the lock label, not its value.
        toast.show("Deleted “\(ClipboardSecretDisplay.title(entry).prefix(40))”", action: revert)
    }

    private func libraryCard(_ entry: ClipboardEntry, side: CGFloat) -> some View {
        ClipboardStudioCard(entry: entry, age: AOMRelativeTime.string(entry.lastCopiedAt), cardSide: side,
            concealed: ClipboardSecretDisplay.conceals(entry), query: search.query,
            isSelected: target.selected == entry.id, keyboardHere: galleryFocused, boards: store.boards,
            onCopy: { copy(ClipboardLibraryIntent(entry), fromRow: true) },
            onQueue: { queueForLater(ClipboardLibraryIntent(entry), current: liveEntry(addressedTo: entry.id)) }, onPreview: {
                guard liveEntry(addressedTo: entry.id)?.contentVersion == entry.contentVersion else { return }
                target.selected = entry.id
                galleryFocused = true
                previewID = entry.id
            }, onTogglePin: { board in
                guard let now = ClipboardLibraryIntent(entry).resolve(liveEntry(addressedTo: entry.id), matchingBoards: true),
                      store.boards.contains(where: { $0.id == board.id && $0.name == board.name }) else { return }
                togglePin(now, boardID: board.id)
            }, onDelete: {
                if let now = ClipboardLibraryIntent(entry).resolve(liveEntry(addressedTo: entry.id), matchingBoards: true) {
                    delete(now)
                }
            })
            .equatable()
            .onTapGesture {
                guard liveEntry(addressedTo: entry.id)?.contentVersion == entry.contentVersion else { return }
                target.selected = entry.id
                galleryFocused = true
                if NSApp.currentEvent?.clickCount == 2 { copy(ClipboardLibraryIntent(entry), fromRow: true) }
            }
            .accessibilityAddTraits(.aomSelected(target.selected == entry.id))
            .accessibilityAction(named: Text("Select Item")) {
                if liveEntry(addressedTo: entry.id) != nil { target.selected = entry.id; galleryFocused = true }
            }
            .onDrag {
                guard let current = ClipboardLibraryIntent(entry).resolve(liveEntry(addressedTo: entry.id)) else { return NSItemProvider() }
                return ClipboardStudioDrag.provider(for: current)
            }
            .aomPopover(isPresented: Binding(
                get: { previewID == entry.id && target.selected == entry.id && pageActivity.isActive },
                set: { if !$0, previewID == entry.id { previewID = nil } }
            )) {
                if let current = liveEntry(expecting: entry.id) {
                    quickPreview(current)
                }
            }
    }

    /// The library never hands a preview to the shelf's paste controller.
    /// Its existing local preview keeps hidden content behind an explicit Show.
    private func quickPreview(_ entry: ClipboardEntry) -> some View {
        VStack(spacing: AOMSpace.x3) {
            HStack {
                Text(ClipboardSecretDisplay.title(entry))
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
        .onKeyPress(.space, phases: .down) { press in
            guard press.modifiers.intersection([.command, .shift, .option, .control]).isEmpty else { return .ignored }
            previewID = nil
            return .handled
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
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
                PasteRunbooksMenu()
                ClipTagsMenu(store: store, search: { search.query = $0 }, toast: toast)
            } label: {
                Label("Recipes, Runbooks and Tags", systemImage: "wand.and.stars")
            }
            .help("Paste recipes, saved Paste Stacks, and your tags and notes")
            .aomCoachAnchor("clipboard.recipes")
            .aomCoachAnchor("clipboard.runbooks")
            .aomCoachAnchor("clipboard.tags")
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("New Text Item…") { newText = ""; showingNewTextSheet = true }
                Button("New Pinboard…") { presentNewBoard() }
            } label: {
                Label("New", systemImage: "plus")
            } primaryAction: {
                newText = ""
                showingNewTextSheet = true
            }
            .help("Create a text item or pinboard")
        }
    }

    // MARK: - Pinboards

    private var boardTabs: some View {
        ClipboardPinboardTabs(boards: store.boards, counts: boardCounts, historyCount: store.entries.count,
                              selection: search.board, paused: !saving.status.isSaving,
                              onSelect: { id in
                                  if let id, !store.boards.contains(where: { $0.id == id }) { return }
                                  // 8.9 (R-242): a locked pinboard opens after Touch ID.
                                  if let id, let board = store.boards.first(where: { $0.id == id }), !store.isBoardOpen(id) {
                                      Task { if await ClipboardBoardLock.unlock(board, in: store) { search.board = id } }
                                      return
                                  }
                                  search.board = id
                              },
                              onNew: presentNewBoard,
                              onRename: { board in
                                  boardNameDraft = board.name
                                  boardBeingRenamed = board
                              },
                              onRecolor: { board, color in store.setBoardColor(id: board.id, color: color) },
                              onDelete: { boardPendingDeletion = store.reviewBoardDeletion(id: $0.id) },
                              onPin: { id, board in
                                  guard let entry = liveEntry(addressedTo: id),
                                        ClipboardStudioDrag.canPin(entry, to: board.id) else { return }
                                  togglePin(entry, boardID: board.id)
                              },
                              onSmartRules: { smartRulesBoard = $0 },
                              spring: search.spring,
                              isOpen: { store.isBoardOpen($0) })
            .frame(maxWidth: .infinity, alignment: .leading)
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

    private func presentNewBoard() {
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
                        target.selected = entry.id
                        toast.show("Added “\(ClipboardSecretDisplay.title(entry).prefix(40))”")
                    } else {
                        toast.show("Couldn't add the text because history can't be saved right now", tone: .danger)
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
                    toast.show("Created pinboard “\(board.name)”")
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

    /// An explicit queue addition is not a copy or a request to start
    /// collecting unrelated future copies. Keep any active session's mode.
    private func queueForLater(_ shown: ClipboardLibraryIntent, current: ClipboardEntry?) {
        guard !PresetManager.isUIPreview, let current = shown.resolve(current) else { return }
        let controller = ClipboardPanelController.shared
        controller.state.queueSelection([current.id])
        controller.showStack(startCollecting: false)
    }

    /// 8.17 (U02): "receipt, refund" adds two tags.
    private func promptForTags(_ id: UUID) {
        let alert = NSAlert()
        alert.messageText = "Add Tags"
        alert.informativeText = "Separate tags with commas. # is optional."
        let field = NSTextField(string: "")
        field.placeholderString = "receipt, refund"
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return }
        let tags = ClipboardTags.parse(field.stringValue)
        guard !tags.isEmpty else { return }
        let snapshot = store.addTags(tags, to: [id])
        toast.show("Tagged \(tags.joined(separator: ", "))", actionTitle: "Undo") { store.restoreTags(snapshot) }
    }

    private func copy(_ item: ClipboardLibraryIntent, fromRow: Bool = false, plainText: Bool = false,
                      recipe: ClipboardRewrite? = nil) {
        let id = fromRow ? nil : item.id
        let row = fromRow ? item.id : nil
        guard !PresetManager.isUIPreview, item.resolve(liveEntry(expecting: id, addressedTo: row)) != nil else { return }
        let pageGeneration = pageActivity.generation
        Task {
            do {
                let copiedTitle = try await item.write(to: store, plainText: plainText, recipe: recipe) {
                    guard pageGeneration == pageActivity.generation else { return nil }
                    return liveEntry(expecting: id, addressedTo: row)
                }
                if let recipe {
                    toast.show("Copied as \(recipe.title)")
                } else {
                    toast.show("Copied “\(copiedTitle)”")
                }
            } catch is CancellationError {
                return
            } catch { toast.show("Couldn't copy because \(error.localizedDescription)", tone: .danger) }
        }
    }

    private func togglePin(_ entry: ClipboardEntry, boardID: UUID) {
        guard let board = store.boards.first(where: { $0.id == boardID }) else { return }
        if entry.pinboardIDs.contains(board.id) {
            if store.unpin(entryID: entry.id, boardID: board.id) {
                toast.show("Unpinned from \(board.name). It was older than the history limit, so it was deleted; Undo Delete restores it")
            } else {
                toast.show("Unpinned from \(board.name)")
            }
        } else {
            let moves = store.settings.onePinboardPerItem && !entry.pinboardIDs.isEmpty
            store.pin(entryID: entry.id, boardID: board.id)
            toast.show(moves ? "Moved to \(board.name)" : "Pinned to \(board.name)")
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

/// The keys the gallery answers, as key caps in a quiet bar under it.
struct ClipboardKeyHints: View {
    var body: some View {
        HStack(spacing: AOMSpace.x4) {
            hint("arrow.up.and.down.and.arrow.left.and.right", "Select")
            hint("space", "Preview")
            hint("return", "Copy")
            hint("delete.backward", "Delete")
        }
        .aomText(AOMFont.caption, AOMColor.textGuide)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Arrow keys select. Space previews. Return copies. Delete removes.")
    }

    private func hint(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: AOMSpace.x1) {
            Image(systemName: symbol).imageScale(.small)
                .padding(.horizontal, AOMSpace.x1)
                .frame(minWidth: AOMFeatureSize.chip, minHeight: AOMFeatureSize.chip)
                .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            Text(title)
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

// MARK: - List row lead (7.66)

/// A list row's leading mark: the picture for an image, the colour for a
/// colour, a lock for a hidden item, otherwise the source app's icon (the
/// kind's symbol when the app is unknown). Images decode off the main thread.
private struct ClipboardRowLead: View {
    let entry: ClipboardEntry
    let concealed: Bool
    @Environment(\.aomPageActivity) private var pageActivity
    @State private var decoded: (revision: UUID, image: CGImage)?
    static let side: CGFloat = 32

    var body: some View {
        content
            .frame(width: Self.side, height: Self.side)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        if concealed {
            symbol("lock")
        } else if entry.kind == .color, let hex = entry.text {
            shape.fill(Color(nsColor: ClipboardColorEditor.color(hex) ?? .black))
                .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5))
        } else if entry.kind == .image {
            Group {
                if let image = decoded?.revision == entry.contentVersion ? decoded?.image : nil {
                    Image(decorative: image, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fill)
                } else {
                    symbol("photo")
                }
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(shape)
            .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5))
            .aomVisibleTask(id: entry.contentVersion) { await decode() }
        } else if let icon = AppMetadataCache.shared.icon(for: entry.sourceBundleID) {
            Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
            symbol(entry.kind.symbol)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .aomText(AOMFont.body, .secondary)
            .frame(width: Self.side, height: Self.side)
            .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
    }

    private func decode() async {
        guard decoded?.revision != entry.contentVersion else { return }
        let snapshot = entry
        // Three times the row's side covers any display.
        guard let result = await ClipboardThumbnailCache.shared.preview(of: snapshot, maximumPixels: Int(Self.side) * 3),
              !Task.isCancelled, pageActivity.isActive, let image = result.image else { return }
        decoded = (snapshot.contentVersion, image)
    }
}

// MARK: - Clipboard Studio Card

private struct ClipboardStudioCard: View, Equatable {
    let entry: ClipboardEntry
    let age: String
    let cardSide: CGFloat
    let concealed: Bool
    let query: String
    @State private var isHovered = false
    @State private var characters: (version: UUID, count: Int)?
    let isSelected: Bool
    /// False while the search field has the keyboard: the selection greys.
    let keyboardHere: Bool
    let boards: [ClipboardPinboard]
    let onCopy: () -> Void
    let onQueue: () -> Void
    let onPreview: () -> Void
    let onTogglePin: (ClipboardPinboard) -> Void
    let onDelete: () -> Void
    private var appIcon: NSImage? { AppMetadataCache.shared.icon(for: entry.sourceBundleID) }

    /// What the card shows and what its actions check a clip against; no
    /// payload is compared. Changing focus redraws the selected card. 9.2
    /// (re-review 04-14): the store's revision stood for all of it, so one more
    /// copy, or one pin, drew every card on the page again.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry.looksLike(rhs.entry) && lhs.age == rhs.age &&
        lhs.cardSide == rhs.cardSide && lhs.query == rhs.query && lhs.concealed == rhs.concealed &&
        lhs.isSelected == rhs.isSelected && (!lhs.isSelected || lhs.keyboardHere == rhs.keyboardHere) &&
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
        if concealed {
            Text("Hidden")
        } else if let note = entry.note, entry.hasNote {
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
            Preview(entry: entry, concealed: concealed, query: query)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(entry.kind == .image ? AOMColor.sunken : AOMColor.object)
                .clipped()
            footer
        }
        .frame(width: cardSide, height: cardSide)
        // The selection ring and the hover lift come from the object card (7.46).
        .aomObjectCard(selected: isSelected, dimSelection: !keyboardHere, radius: AOMRadius.card)
        .contentShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
        .contextMenu {
            Button("Copy", action: onCopy)
            Button("Add to Paste Stack", action: onQueue)
            Button("Preview", action: onPreview)
            if !boards.isEmpty {
                Menu("Pinboards") {
                    ForEach(boards) { board in
                        Button(entry.pinboardIDs.contains(board.id) ? "Unpin from \(board.name)" : "Pin to \(board.name)") {
                            onTogglePin(board)
                        }
                    }
                }
            }
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
        .onHover { isHovered = $0 }
        .aomAnimation(.quick, value: isHovered)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(entry.kind.displayName): \(concealed ? ClipboardSecretDisplay.rowLabel : entry.title)")
        .accessibilityAction(named: "Copy", onCopy)
        .accessibilityAction(named: "Add to Paste Stack", onQueue)
        .accessibilityAction(named: "Preview", onPreview)
    }

    /// 7.66 (redesign P0): the source as its app's icon at 16 pt beside the
    /// title and the time — not a band of the app's colour, which repeated
    /// one hue across a board of one app's clips.
    private var headerStrip: some View {
        let title = ClipboardCardTitle.header(entry, concealed: concealed)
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

    /// The footer: the metadata at rest; Copy, Pin and Delete while hovered or
    /// selected (8.4: a selected card keeps them, so the keyboard reaches them
    /// too; the same three the context menu holds). Pinboards are dots at the end.
    private var footer: some View {
        HStack(spacing: AOMSpace.x2) {
            if isHovered || isSelected {
                Button(action: onCopy) { Image(systemName: "doc.on.doc") }
                    .help("Copy").accessibilityLabel("Copy item")
                Menu {
                    ForEach(boards) { board in
                        Button(entry.pinboardIDs.contains(board.id) ? "Unpin from \(board.name)" : "Pin to \(board.name)") {
                            onTogglePin(board)
                        }
                    }
                } label: {
                    Image(systemName: "pin")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .disabled(boards.isEmpty)
                .help("Pin to a pinboard").accessibilityLabel("Pin to a pinboard")
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .help("Delete").accessibilityLabel("Delete item")
                Spacer(minLength: 0)
            } else {
                Image(systemName: concealed ? "lock" : entry.kind.symbol)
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
        var concealed: Bool? = nil
        var query = ""
        @Environment(\.aomPageActivity) private var pageActivity
        @State private var decoded: (revision: UUID, thumbnail: ClipboardThumbnailCache.Preview)?
        private var thumbnail: ClipboardThumbnailCache.Preview? {
            decoded?.revision == entry.contentVersion ? decoded?.thumbnail : nil
        }

        var body: some View {
            if entry.kind == .image {
                let blocked = (concealed ?? ClipboardSecretDisplay.conceals(entry)) && revealedVersion != entry.contentVersion
                content.aomVisibleTask(id: blocked ? nil : entry.contentVersion) {
                    guard thumbnail == nil, !blocked else { return }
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

        /// 7.22: the item revealed in this preview; a different item is
        /// concealed again.
        @State private var revealedVersion: UUID?

        @ViewBuilder private var content: some View {
            if revealedVersion != entry.contentVersion, concealed ?? ClipboardSecretDisplay.conceals(entry) {
                ClipboardConcealedContent(compact: !large, length: entry.text?.prefix(24).count) { revealedVersion = entry.contentVersion }
                    .padding(large ? 0 : AOMSpace.x3)
            } else {
                kindContent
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

        @ViewBuilder private var kindContent: some View {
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

    static func of(_ entry: ClipboardEntry, limit: Int) -> ClipboardSnippet {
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
        guard !ClipboardSecretDisplay.conceals(entry), !entry.hasExpired(at: Date()) else { return NSItemProvider() }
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
        !entry.pinboardIDs.contains(board) && !entry.hasExpired(at: now) && !ClipboardSecretDisplay.conceals(entry)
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
