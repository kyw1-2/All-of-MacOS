import AOMCore
import AppKit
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
    static let lockReason = "Saved history waits for the login Keychain"
    static let lockRetryTimes = "AOM asks again on unlock, wake or when you open it"

    var title: String {
        switch self {
        case .loading: return "Unlocking Clipboard History"
        case .keychainUnavailable: return "Clipboard History Is Locked"
        case .unreadableArchive: return "Clipboard History Can't Be Read"
        case .empty: return "Your Clipboard Is Empty"
        }
    }

    var systemImage: String {
        switch self {
        case .loading: return "lock"
        case .keychainUnavailable: return "lock.trianglebadge.exclamationmark"
        case .unreadableArchive: return "exclamationmark.triangle"
        case .empty: return "doc.on.clipboard"
        }
    }

    var message: String {
        switch self {
        case .loading:
            return "If macOS asks for your login keychain password, choose Always Allow."
        case .keychainUnavailable:
            return "Your saved history and pinboards are still there, waiting for the login Keychain to unlock them. Nothing has been deleted or overwritten. AOM asks again when you wake or unlock the Mac or open the clipboard; choose Try Again to ask now, then Always Allow. New copies are kept until then."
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
        case .loading: return "If macOS asks for your login keychain password, choose Always Allow."
        case .keychainUnavailable: return "Saved history waits for the login Keychain. AOM asks again on unlock or wake."
        case .unreadableArchive: return "The history file can't be read. It is kept unchanged; recover it in Clipboard Settings."
        case .empty(let paused):
            return paused ? "Clipboard history is paused. Resume it from the ⋯ menu (⌘T)."
                : "Copy text, links, images or files to keep them here."
        }
    }
}

/// Clipboard library: the full, searchable history and pinboards in the main
/// window (the ⇧⌘V shelf is the quick-paste surface). Native search field,
/// segmented type filter, pinboard chips and an adaptive card grid whose
/// image thumbnails decode off the main thread.
struct ClipboardStudioView: View {
    @ObservedObject private var store = ClipboardStore.shared
    @StateObject private var search = ClipboardPanelState()
    // 7.34 (DESIGN.md, Paste): Clipboard is a board of cards by default;
    // the list + detail layout stays one click away in the toolbar menu.
    @AppStorage("AOMClipboardGridLayout") private var gridLayout = true
    @State private var target = AOMActionTarget<UUID>()
    @Environment(\.aomPageActivity) private var pageActivity
    @FocusState private var galleryFocused: Bool
    @State private var boardCounts: [UUID: Int] = [:]
    @State private var pinnedCount = 0
    @State private var sources: [ClipboardStore.AppSource] = []
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var showingSettings = false
    @State private var showingNewBoardSheet = false
    @State private var showingEraseConfirmation = false
    @State private var showingRecoverConfirmation = false
    @State private var newBoardName = ""
    @State private var newBoardColor = "blue"
    /// A pinboard awaiting the same delete-items-too choice as the shelf.
    @State private var boardPendingDeletion: ClipboardPinboard?
    @StateObject private var toast = AOMToastModel()
    /// List + detail (design-3.4.0 b.2): the list column's width.
    @AppStorage("AOMClipboardListWidth") private var listWidth: Double = 320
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
    @State private var renamingID: UUID?
    @State private var renameText = ""
    @State private var renameGeneration = AOMFocusGeneration()
    @FocusState private var renameFocused: Bool
    /// Characters, words and lines (or pixels) for the detail, read off the
    /// main thread by the preview cache.
    @State private var detailSummary: [UUID: String] = [:]
    /// The history revision `boardCounts` was counted from.
    @State private var boardCountsRevision: Int?
    /// 7.40.2: Edit › Find… (⌘F) focuses the search through this.
    @State private var findRequest = false

    private let boardColors = ["blue", "purple", "pink", "red", "orange", "yellow", "green", "gray"]

    private var filteredEntries: [ClipboardEntry] {
        search.displayedResults(in: store)
    }

    /// 7.40.1: search by words or by meaning, as on the shelf.
    private var meaningSwitch: some View {
        let on = ClipboardPanelState.asksForMeaning(search.query)
        return Button {
            search.query = ClipboardPanelState.togglingMeaning(search.query)
        } label: {
            Label(on ? "Meaning On" : "Search by Meaning", systemImage: on ? "checkmark.circle.fill" : "sparkle.magnifyingglass")
                .foregroundStyle(on ? AOMColor.accent : AOMColor.textSecondary)
        }
        .help(on ? "Searching by meaning; click to match words" : "Search by meaning")
        .accessibilityLabel("Search by meaning")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.aomIf(on, .isSelected))
    }


    private var subtitle: String {
        let count = store.entries.count
        let pinned = pinnedCount
        var parts = ["\(count.formatted()) item\(count == 1 ? "" : "s")", "\(store.boards.count) pinboard\(store.boards.count == 1 ? "" : "s")"]
        if pinned > 0 { parts.append("\(pinned.formatted()) pinned") }
        if store.paused && store.pauseRemainingSeconds > 0 {
            let minutes = max(1, Int((Double(store.pauseRemainingSeconds) / 60).rounded(.up)))
            parts.append("resumes in \(minutes) min")
        }
        return AOMMeta.phrase(parts)
    }

    /// d.9: whether history is being saved, what it holds, and the same
    /// switch as the Workspace tile (off pauses until resumed).
    private var historyStatus: AOMStatus {
        if store.storageStatus != .ok { return AOMStatus("Not saving", tone: .warning, symbol: "lock") }
        if store.isLoading { return AOMStatus("Loading", tone: .neutral) }
        return store.paused ? AOMStatus("Paused", tone: .neutral, symbol: "pause.fill")
            : AOMStatus("On", tone: .success, symbol: "checkmark")
    }

    private var header: some View {
        AOMPageHeader("History", subtitle: subtitle,
                      status: historyStatus,
                      help: "AOM keeps what you copy, encrypted on this Mac, so you can search it and paste it again. Pinboards keep items past the history limit. Open the shelf with \(ClipboardShortcuts.shared.shortcut(for: .history)?.displayString ?? "its shortcut") to paste without leaving your app.",
                      active: !store.paused) {
            Button {
                ClipboardPanelController.shared.show()
            } label: {
                HStack(spacing: AOMSpace.x2) {
                    Label("Open Shelf", systemImage: "rectangle.bottomthird.inset.filled")
                    if let shortcut = ClipboardShortcuts.shared.shortcut(for: .history) {
                        AOMShortcutKeys(shortcut: shortcut)
                    }
                }
            }
            .buttonStyle(AOMSoftButtonStyle())
            .help("Browse and paste recent copies")
            Toggle("Save clipboard history", isOn: Binding(get: { !store.paused },
                                                           set: { $0 ? store.resume() : store.pause() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .help(store.paused ? "Resume clipboard history" : "Stop saving what you copy until you resume")
                .accessibilityLabel("Save clipboard history")
        }
    }

    // 7.38: the page's column is a method of its own; as one chain the body
    // took 0.23 s to type-check.
    private func pageColumn(_ entries: [ClipboardEntry], pending: Bool, state: ClipboardEmptyContent) -> some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, AOMSpace.pageMargin)
                .padding(.top, AOMSpace.pageTop)
                .padding(.bottom, AOMSpace.x2)
            filterBar(count: pending ? nil : entries.count)
            AOMDivider()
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
                if pending {
                    AOMDelayedProgress {
                        HStack(spacing: AOMSpace.x2) {
                            ProgressView().controlSize(.small)
                            Text("Searching clipboard…").font(AOMFont.callout)
                        }
                        .padding(AOMSpace.pageMargin)
                    }
                } else if entries.isEmpty {
                    emptyLibrary(state)
                } else {
                    library(entries)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    }

    var body: some View {
        let entries = filteredEntries
        let pending = search.isSearchPending
        let state = ClipboardEmptyContent.resolve(isLoading: store.isLoading, storage: store.storageStatus, paused: store.paused)
        pageColumn(entries, pending: pending, state: state)
        .aomPane()
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { findRequest = true })
        .aomPageToolbar {
            toolbarContent
            // 7.40.1: the shelf's By Meaning switch on the library's toolbar
            // too; it writes the same "~" the field understands.
            ToolbarItem(placement: .primaryAction) { meaningSwitch }
            AOMToolbarSearchItem(text: $search.query, prompt: "Search text, links and files", focusRequest: $findRequest)
        }
        // Pinboard counts follow the history while the page is selected and on
        // screen, and catch up on return if the history changed meanwhile.
        .aomVisibleTask(id: store.revision) {
            let revision = store.revision
            guard revision != boardCountsRevision else { return }
            let entries = store.entries
            let counts = await Task.detached(priority: .userInitiated) {
                var counts: [UUID: Int] = [:]
                var pinned = 0
                for entry in entries where !entry.pinboardIDs.isEmpty {
                    pinned += 1
                    for id in entry.pinboardIDs { counts[id, default: 0] += 1 }
                }
                return (byBoard: counts, pinned: pinned, sources: ClipboardStore.AppSource.collect(from: entries))
            }.value
            guard !Task.isCancelled, store.revision == revision else { return }
            boardCounts = counts.byBoard
            pinnedCount = counts.pinned
            sources = counts.sources
            boardCountsRevision = revision
        }
        .sheet(isPresented: $showingSettings) {
            ModuleSettingsSheet("Clipboard Settings", done: { showingSettings = false }) {
                ClipboardSettingsView()
            }
        }
        .onChange(of: search.displayedIDs) { _, ids in reconcileSelection(ids, pending: pending) }
        .onChange(of: pending) { _, pending in reconcileSelection(search.displayedIDs, pending: pending) }
        .onChange(of: target.selected) { _, id in if renamingID != id { cancelRename() } }
        .onChange(of: gridLayout) { _, _ in cancelRename() }
        .onChange(of: store.boards.map(\.id)) { _, ids in
            if let board = search.board, !ids.contains(board) { search.board = nil; target.selected = nil }
        }
        .aomPageLifecycle(onActivate: {
            store.retryLockedStorage()
            let live = filteredEntries
            reconcileSelection(live.map(\.id), pending: search.isSearchPending)
        }, onDeactivate: { cancelRename() })
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .task {
            guard AOMWorkbenchPreviewData.enabled else { return }
            await store.ready()
            guard !Task.isCancelled, store.entries.isEmpty else { return }
            let samples = AOMWorkbenchPreviewData.clipboard()
            store.seedWorkbenchPreview(entries: samples.entries, boards: samples.boards)
        }
#endif
        .sheet(isPresented: $showingNewBoardSheet) { newBoardSheet }
        .onChange(of: search.board) { _, board in savedBoard = board?.uuidString ?? "" }
        .onChange(of: search.kind) { _, kind in savedKind = kind?.rawValue ?? "" }
        .sheet(isPresented: $showingNewTextSheet) { newTextSheet }
        .onAppear {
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
        .confirmationDialog("Delete “\(boardPendingDeletion?.name ?? "")”?", isPresented: Binding(
            get: { boardPendingDeletion != nil }, set: { if !$0 { boardPendingDeletion = nil } })) {
            let only = boardPendingDeletion.map { store.itemsOnlyOnBoard($0.id) } ?? 0
            Button(only == 0 ? "Delete Pinboard" : "Delete Pinboard and \(only) Item\(only == 1 ? "" : "s")", role: .destructive) {
                deletePendingBoard(deletingItems: true)
            }
            if only > 0 {
                Button("Delete Pinboard, Keep Items") { deletePendingBoard(deletingItems: false) }
            }
            Button("Cancel", role: .cancel) { boardPendingDeletion = nil }
        } message: {
            Text(ClipboardBoardDeletionCopy.message(onlyHere: boardPendingDeletion.map { store.itemsOnlyOnBoard($0.id) } ?? 0))
        }
        .confirmationDialog("Erase clipboard history?", isPresented: $showingEraseConfirmation) {
            Button("Erase History", role: .destructive) {
                store.eraseHistory()
                showToast("History erased · pinned items kept")
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text(ClipboardEraseCopy.message(unpinned: store.entries.filter { $0.pinboardIDs.isEmpty }.count)) }
        .confirmationDialog("Recover clipboard storage?", isPresented: $showingRecoverConfirmation) {
            Button("Archive Unreadable File and Resume", role: .destructive) { Task { await store.recoverStorage() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The unreadable file is renamed and kept; AOM then starts a new history file.") }
        .aomToast(toast)
        // 6.0: the selected item and what can be done to it, in the action bar.
        .aomBarContext(id: clipboardBarKey) { clipboardBarContext() }
    }

    /// What the bar's clipboard context depends on: the item and its pins.
    private var clipboardBarKey: String {
        guard let entry = liveEntry() else { return "" }
        let id = entry.id
        // 7.16 (GPT V03): the boards' names and order too — the bar lists them.
        let boards = store.boards.prefix(4).map { $0.id.uuidString + $0.name }.joined(separator: "|")
        return id.uuidString + entry.pinboardIDs.map(\.uuidString).sorted().joined() + entry.title + "#" + boards
    }

    /// 7.16 (GPT V03): the bar's buttons find the item and the board again
    /// by id when pressed; one deleted or renamed meanwhile isn't acted on
    /// through a stale copy.
    private func liveEntry(expecting id: UUID? = nil, addressedTo row: UUID? = nil) -> ClipboardEntry? {
        guard pageActivity.isActive, search.board.map({ id in store.boards.contains { $0.id == id } }) != false else { return nil }
        // Refresh against the current query/revision *before* inspecting pending.
        // This also blocks a shortcut in the same turn as a query change.
        let visible = filteredEntries
        return target.resolve(in: visible, pending: search.isSearchPending, id: \.id,
                              addressedTo: row, expecting: id)
    }

    private func clipboardBarContext() -> AOMBarContext? {
        guard let entry = liveEntry() else { return nil }
        let hue = AOMModule.clipboard.hue
        let id = entry.id
        var actions = [
            AOMBarAction(id: "clip.copy", title: "Copy", identity: AOMIdentity(symbol: "doc.on.doc", color: hue),
                         run: { copy(expecting: id) }, key: SwiftUI.KeyboardShortcut(.return, modifiers: .command)),
            AOMBarAction(id: "clip.plain", title: "Copy as Plain Text", identity: AOMIdentity(symbol: "textformat", color: hue),
                         run: { copy(expecting: id, plainText: true) }),
            AOMBarAction(id: "clip.rename", title: "Rename", identity: AOMIdentity(symbol: "pencil", color: hue),
                         run: { if let now = liveEntry(expecting: id) { beginRename(now) } })
        ]
        for board in store.boards.prefix(4) {
            let pinned = entry.pinboardIDs.contains(board.id)
            let boardID = board.id
            actions.append(AOMBarAction(id: "clip.pin.\(board.id)", title: pinned ? "Unpin from \(board.name)" : "Pin to \(board.name)",
                                        identity: AOMIdentity(symbol: pinned ? "pin.slash" : "pin", color: hue),
                                        run: {
                                            guard let now = liveEntry(expecting: id) else { return }
                                            togglePin(now, boardID: boardID)
                                        }))
        }
        actions.append(AOMBarAction(id: "clip.delete", title: "Delete", identity: AOMIdentity(symbol: "trash", color: AOMColor.danger),
                                    run: { if let now = liveEntry(expecting: id) { delete(now) } }))
        let title = ClipboardSecretDisplay.title(entry).trimmingCharacters(in: .whitespacesAndNewlines)
        return AOMBarContext(title: title.isEmpty ? "Selected item" : String(title.prefix(60)), actions: actions)
    }

    /// The retry or recovery for a storage problem, on the same screen that
    /// reports it (until 3.3.1 they lived only in Clipboard Settings).
    @ViewBuilder
    private func storageActions(_ state: ClipboardEmptyContent) -> some View {
        switch state {
        case .keychainUnavailable:
            Button("Try Again") { Task { await store.recoverStorage() } }
                .buttonStyle(AOMPrimaryButtonStyle())
        case .unreadableArchive:
            HStack(spacing: AOMSpace.x2) {
                Button("Recover Storage…") { showingRecoverConfirmation = true }
                    .buttonStyle(AOMPrimaryButtonStyle())
                Button("Clipboard Settings…") { showingSettings = true }
            }
        case .loading, .empty:
            EmptyView()
        }
    }

    // MARK: - Library (list + detail like Mail and Notes; Paste's cards for the gallery)

    private func gallery(_ entries: [ClipboardEntry]) -> some View {
        GeometryReader { geometry in
            let gap = AOMSpace.x6
            let width = geometry.size.width - 2 * AOMSpace.pageMargin
            let layout = ClipboardBoardCursor.layout(width: width, gap: gap)
            let columns = layout.columns
            let column = GridItem(.fixed(layout.side), spacing: gap)
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: column, count: columns), spacing: gap) {
                            ForEach(entries) { entry in libraryCard(entry, side: layout.side).id(entry.id) }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, AOMSpace.pageMargin)
                        .padding(.vertical, AOMSpace.x4)
                    }
                    ClipboardKeyHints()
                        .padding(.bottom, AOMSpace.x2)
                }
                .background(AOMPageTint())
                .focusable()
                .focusEffectDisabled()
                .focused($galleryFocused)
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .escape]) { press in
                    guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty,
                          pageActivity.isActive else { return .ignored }
                    if press.key == .escape {
                        guard target.selected != nil else { return .ignored }
                        target.selected = nil
                        return .handled
                    }
                    let current = filteredEntries
                    guard !search.isSearchPending,
                          let index = ClipboardBoardCursor.destination(press.key,
                            from: target.selected.flatMap { search.displayedIDs.firstIndex(of: $0) },
                            count: current.count, columns: columns, rtl: layoutDirection == .rightToLeft)
                    else { return .ignored }
                    let id = current[index].id
                    target.selected = id
                    proxy.scrollTo(id)
                    return .handled
                }
                .onKeyPress(.return) { copyFromSelection() }
                .onKeyPress(characters: .init(charactersIn: "c")) { press in copyFromSelection(press) }
                .aomPageDeleteCommand { if let entry = liveEntry() { delete(entry) } }
                .accessibilityLabel("Clipboard items")
            }
        }
    }

    private func library(_ entries: [ClipboardEntry]) -> some View {
        Group {
            if gridLayout {
                gallery(entries)
            } else {
                let previewID = target.preview(in: search.displayedIDs, autoHighlight: !isNarrowed)
                // The list + detail template (b.2). Workbench 2: `AOMListDetail`
                // draws plain columns now (no `.inspector` inset under the
                // header), and keeps the detail at its minimum in a narrow
                // window by drawing the list narrower than its stored width.
                AOMListDetail(listWidth: $listWidth, showsInspector: $showsInspector, narrowInspector: .inDetail,
                              onArrangementChange: { inspectorBeside = $0.showsInspectorBeside }) {
                    AOMListColumn(rows: {
                        List(selection: $target.selected) {
                            ForEach(entries) { entry in
                                libraryRow(entry)
                                    .listRowBackground(target.selected == nil && previewID == entry.id
                                                       ? AOMColor.track : Color.clear)
                            }
                        }
                        // Plain rows with hairlines: alternating fills also striped
                        // the empty space under a short history.
                        .listStyle(.inset(alternatesRowBackgrounds: false))
                        .scrollContentBackground(.hidden)
                        // Two-line rows (title over source and time), as Mail.
                        .environment(\.defaultMinListRowHeight, AOMSize.listRowDouble)
                        .onKeyPress(.return) { copyFromSelection() }
                        .onKeyPress(characters: .init(charactersIn: "c")) { press in copyFromSelection(press) }
                        .aomPageDeleteCommand { if let entry = liveEntry() { delete(entry) } }
                        .accessibilityLabel("Clipboard items")
                    }, footer: {
                        AOMAddRemoveBar(addLabel: "New Text Item", add: {
                            newText = ""
                            showingNewTextSheet = true
                        }, removeLabel: "Delete Item", remove: liveEntry().map { entry in
                            { if let now = liveEntry(expecting: entry.id) { delete(now) } }
                        }) {
                            Button("New Pinboard…") { presentNewBoard() }
                            Button("Open Shelf") { ClipboardPanelController.shared.show() }
                            Divider()
                            Button("Erase History…", role: .destructive) { showingEraseConfirmation = true }
                                .disabled(!store.entries.contains { $0.pinboardIDs.isEmpty })
                        }
                    })
                } detail: {
                    Group {
                        if let entry = entries.first(where: { $0.id == previewID }) {
                            detailPane(entry)
                        } else {
                            Label("Select an item to preview it.", systemImage: "doc.on.clipboard")
                                .font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
                                .padding(AOMSpace.pageMargin)
                        }
                    }
                } inspector: {
                    inspector(entries.first(where: { $0.id == previewID }))
                }
                .aomListDetailSelection(target.selected)
            }
        }
    }

    /// Whether a search or filter (not the board, which is a place) narrows the library.
    private var isNarrowed: Bool {
        !search.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || search.kind != nil
            || search.source != nil || search.recentDays != 0
    }

    private func reconcileSelection(_ ids: [UUID], pending: Bool) {
        var next = target
        next.reconcile(in: ids, pending: pending)
        if next != target { target = next }
        if let renamingID, pending || !ids.contains(renamingID) { cancelRename() }
    }

    private func copyFromSelection(_ press: KeyPress? = nil) -> KeyPress.Result {
        if let press, press.modifiers != .command { return .ignored }
        guard let entry = liveEntry() else { return .ignored }
        copy(expecting: entry.id)
        return .handled
    }

    /// 7.40.2: the shared empty state (symbol, title, sentence, one action),
    /// as the ⇧⌘V shelf has; a search with no match is the system's search
    /// state. It was one grey line with the explanation behind an ⓘ.
    @ViewBuilder
    private func emptyLibrary(_ state: ClipboardEmptyContent) -> some View {
        if store.entries.isEmpty {
            AOMEmptyState(state.title, systemImage: state.systemImage, message: state.message) {
                if case .empty(paused: true) = state {
                    Button("Resume History") { store.resume() }.buttonStyle(AOMPrimaryButtonStyle())
                } else {
                    storageActions(state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !search.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView.search(text: search.query)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isNarrowed {
            ContentUnavailableView.search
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

    /// Two lines per item, like a Mail or Notes list: the title in Body over
    /// the source and the time in Callout. Hierarchical styles turn white on
    /// selection.
    private func libraryRow(_ entry: ClipboardEntry) -> some View {
        let detail = [entry.kind.displayName, Self.listSource(entry), AOMRelativeTime.string(entry.lastCopiedAt)]
            .compactMap { $0 }.aomMetaLine()
        return HStack(spacing: AOMSpace.x2) {
            Group {
                if entry.kind == .color, let hex = entry.text {
                    Circle().fill(Color(hex: hex))
                        .overlay(Circle().strokeBorder(AOMColor.hairline, lineWidth: 0.5))
                        .frame(width: AOMIcon.row - AOMSpace.x1, height: AOMIcon.row - AOMSpace.x1)
                } else {
                    Image(systemName: ClipboardSecretDisplay.conceals(entry) ? "lock" : entry.kind.symbol)
                        .font(AOMFont.body)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: AOMIcon.row)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(ClipboardSecretDisplay.title(entry))
                    .font(AOMFont.body)
                    .lineLimit(1)
                    // 7.21 (HIG Lists and tables): a link or file keeps its
                    // beginning and its end ("developer.apple.com/…/sidebars").
                    .truncationMode(entry.kind == .link || entry.kind == .file ? .middle : .tail)
                Text(detail)
                    .font(AOMFont.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x1)
            if !entry.pinboardIDs.isEmpty {
                Image(systemName: "pin.fill").font(AOMFont.caption).foregroundStyle(.secondary)
                    .accessibilityLabel("Pinned")
            }
        }
        .padding(.vertical, AOMSpace.x0_5)
        .frame(minHeight: AOMSize.rowDetail - AOMSpace.x2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .help(ClipboardSecretDisplay.title(entry))
        .tag(entry.id)
        .simultaneousGesture(TapGesture(count: 2).onEnded { copy(addressedTo: entry.id) })
        .onDrag { liveEntry(addressedTo: entry.id).map(ClipboardStudioDrag.provider(for:)) ?? NSItemProvider() }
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

    /// Flat, no shortcuts, unavailable items hidden (b.4).
    @ViewBuilder private func entryMenu(_ entry: ClipboardEntry, fromRow: Bool = true) -> some View {
        let expected = fromRow ? nil : entry.id
        let addressed = fromRow ? entry.id : nil
        let resolve: () -> ClipboardEntry? = { liveEntry(expecting: expected, addressedTo: addressed) }
        Button("Copy") { copy(expecting: expected, addressedTo: addressed) }
        if entry.kind == .text || entry.kind == .link {
            Button("Copy as Plain Text") { copy(expecting: expected, addressedTo: addressed, plainText: true) }
        }
        if entry.kind == .link {
            Button("Open Link") { openLink(resolve()) }
        }
        if !entry.fileURLs.isEmpty {
            Button("Show in Finder") {
                if let files = resolve()?.fileURLs, !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
            }
        }
        if !gridLayout {
            Button("Rename") { if let now = resolve() { beginRename(now) } }
        }
        if !store.boards.isEmpty {
            Menu("Pinboards") {
                ForEach(store.boards) { board in
                    Button(entry.pinboardIDs.contains(board.id) ? "Unpin from \(board.name)" : "Pin to \(board.name)") {
                        if let now = resolve() { togglePin(now, boardID: board.id) }
                    }
                }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { if let now = resolve() { delete(now) } }
    }

    private func openLink(_ entry: ClipboardEntry?) {
        guard let entry, entry.kind == .link, let text = entry.text,
              let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        NSWorkspace.shared.open(url)
    }

    /// The selected item, readable (design-3.4.0 b.2 detail): its title
    /// (click to rename), what it is and where it came from, the actions, the
    /// content made for its kind, then the details.
    private func detailPane(_ entry: ClipboardEntry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                detailHeader(entry)
                ClipboardStudioCard.Preview(entry: entry, large: true, onOpenLink: { openLink(liveEntry(expecting: entry.id)) })
                    .frame(maxWidth: .infinity,
                           minHeight: entry.kind == .text || entry.kind == .link ? AOMSize.textPreviewMinHeight : AOMSize.tileMin,
                           alignment: .topLeading)
                    .padding(entry.kind == .image || entry.kind == .color ? 0 : AOMSpace.x4)
                    .background(AOMColor.surface, in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                    .onDrag { liveEntry(expecting: entry.id).map(ClipboardStudioDrag.provider(for:)) ?? NSItemProvider() }
                // In the inspector when it is beside the preview (D15).
                if !(showsInspector && inspectorBeside) {
                    AOMSection("Details") {
                        ForEach(details(entry)) { row in detailRow(row.label, row.value) }
                    }
                }
            }
            .padding(AOMSpace.pageMargin)
            .frame(maxWidth: AOMSize.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(AOMPageTint())
        .id(entry.id)
        .task(id: entry.contentVersion) {
            let content = await ClipboardPreviewCache.shared.content(for: entry)
            guard !Task.isCancelled else { return }
            detailSummary[entry.id] = content.summary
        }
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
         DetailRow(label: "Contents", value: detailSummary[entry.id] ?? "…"),
         DetailRow(label: "Pinboards", value: pinboardNames(entry) ?? "None")]
    }

    /// The trailing inspector: the selected item's details as aligned
    /// label/value rows (AOMInspectorRow), nothing when no item is selected.
    @ViewBuilder private func inspector(_ entry: ClipboardEntry?) -> some View {
        AOMInspector {
            if let entry {
                AOMInspectorSection("Details", showsDivider: false) {
                    ForEach(details(entry)) { row in
                        AOMInspectorRow(row.label) {
                            Text(row.value).monospacedDigit().textSelection(.enabled)
                        }
                    }
                }
                AOMInspectorSection("Source") {
                    AOMInspectorRow("App", text: entry.sourceName ?? "Unknown app")
                    if let bundle = entry.sourceBundleID, !bundle.isEmpty {
                        AOMInspectorRow("Bundle ID") { Text(bundle).textSelection(.enabled) }
                    }
                }
            } else {
                AOMInspectorSection("Details", showsDivider: false) {
                    Text("Select an item to see where it came from and what it holds.")
                        .font(AOMFont.callout)
                        .foregroundStyle(AOMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        AOMSettingRow(title) {
            Text(value)
                .font(AOMFont.body)
                .foregroundStyle(AOMColor.textSecondary)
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
        HStack(alignment: .center, spacing: AOMSpace.x3) {
            Group {
                if let icon = AppMetadataCache.shared.icon(for: entry.sourceBundleID) {
                    Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
                } else {
                    AOMModuleBadge(symbol: entry.kind.symbol, size: AOMIcon.tileBadge)
                }
            }
            .frame(width: AOMIcon.tileBadge, height: AOMIcon.tileBadge)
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
                    Text(ClipboardSecretDisplay.title(entry))
                        .font(AOMFont.title)
                        .foregroundStyle(AOMColor.text)
                        .lineLimit(2)
                        .contentShape(Rectangle())
                        .onTapGesture { beginRename(entry) }
                        .help("Click to rename")
                        .accessibilityLabel("Title, \(ClipboardSecretDisplay.title(entry))")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { beginRename(entry) }
                }
                Text([entry.kind.displayName, entry.sourceName, AOMRelativeTime.string(entry.lastCopiedAt)]
                        .compactMap { $0 }.aomMetaLine())
                    .font(AOMFont.callout)
                    .foregroundStyle(AOMColor.textSecondary)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x2)
            // The section's one prominent action (design-336 b.6).
            // 7.19: pressing Copy on the item you are looking at is an explicit
            // choice of that item, so it works on an auto-highlighted preview too
            // (it still resolves the live, visible row by id).
            Button { copy(addressedTo: entry.id) } label: { Label("Copy", systemImage: "doc.on.doc") }
                .buttonStyle(AOMPrimaryButtonStyle())
                .disabled(liveEntry(addressedTo: entry.id) == nil)
                .aomShortcut("c", modifiers: [.command, .shift])
                .help("Copy this item (⇧⌘C, or press Return in the list)")
            Menu {
                entryMenu(entry, fromRow: true)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .tint(AOMColor.textSecondary)
            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
            .disabled(liveEntry(addressedTo: entry.id) == nil)
            .help("More actions for this item")
            .accessibilityLabel("More actions")
        }
    }

    private func beginRename(_ entry: ClipboardEntry) {
        guard !gridLayout else { return }
        target.selected = entry.id
        renameText = entry.title
        renamingID = entry.id
        renameGeneration.invalidate()
    }

    private func cancelRename() {
        guard renamingID != nil else { return }
        renamingID = nil
        renameGeneration.invalidate()
        renameFocused = false
    }

    private func commitRename(_ id: UUID) {
        guard renamingID == id else { return }
        let entry = liveEntry(expecting: id)
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        cancelRename()
        guard let entry, !trimmed.isEmpty, trimmed != entry.title else { return }
        store.rename(entryID: id, title: trimmed)
        toast.show("Renamed to “\(trimmed.prefix(40))”")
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
        ClipboardStudioCard(entry: entry, cardSide: side, isSelected: target.selected == entry.id,
            keyboardHere: galleryFocused, boards: store.boards,
            onCopy: { copy(addressedTo: entry.id) }, onTogglePin: { board in
                if let now = liveEntry(addressedTo: entry.id) { togglePin(now, boardID: board.id) }
            }, onDelete: { if let now = liveEntry(addressedTo: entry.id) { delete(now) } })
            .onTapGesture {
                guard liveEntry(addressedTo: entry.id) != nil else { return }
                target.selected = entry.id
                galleryFocused = true
                if NSApp.currentEvent?.clickCount == 2 { copy(addressedTo: entry.id) }
            }
            .accessibilityAddTraits(.aomSelected(target.selected == entry.id))
            .accessibilityAction(named: Text("Select Item")) {
                if liveEntry(addressedTo: entry.id) != nil { target.selected = entry.id; galleryFocused = true }
            }
            .onDrag {
                guard let current = liveEntry(addressedTo: entry.id) else { return NSItemProvider() }
                return ClipboardStudioDrag.provider(for: current)
            }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            Menu {
                Picker("Layout", selection: $gridLayout) {
                    Label("List", systemImage: "list.bullet").tag(false)
                    Label("Gallery", systemImage: "square.grid.2x2").tag(true)
                }
                if !gridLayout {
                    Button(showsInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing") {
                        withAnimation(AOMMotion.panel) { showsInspector.toggle() }
                    }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                }
                Divider()
                Button("Open Shelf", systemImage: "rectangle.bottomthird.inset.filled") { ClipboardPanelController.shared.show() }
                // "History", the page's own word for it; "Recording" is the
                // screen recorder's (Capture, the status menu).
                if store.paused && !store.entries.isEmpty {
                    Button("Resume History") {
                        store.resume()
                        showToast("Clipboard history resumed")
                    }
                } else {
                    Menu("Pause History") {
                        Button("For 5 Minutes") { store.pause(for: 300) }
                        Button("For 15 Minutes") { store.pause(for: 900) }
                        Button("For 1 Hour") { store.pause(for: 3600) }
                        Divider()
                        Button("Until Resumed") { store.pause() }
                    }
                }
                Divider()
                // Erase never touches pinned items (the old "Clear All History"
                // deleted pinboard items too, without asking).
                Button("Erase History…", role: .destructive) { showingEraseConfirmation = true }
                    .disabled(!store.entries.contains { $0.pinboardIDs.isEmpty })
                Divider()
                Button("Clipboard Settings…") { showingSettings = true }
            } label: {
                Label("View", systemImage: "slider.horizontal.3")
            }
            .help("Clipboard layout, inspector and history options")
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

    // MARK: - Filter bar (pinboards and kinds — this page's own navigation)

    /// Board navigation and content type are independent. Keep the type names
    /// visible and the New Pinboard action outside the scrolling board list.
    private func filterBar(count: Int?) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x2) {
                pinboardsBar
                sourceAndDateMenu
                Button { presentNewBoard() } label: {
                    Label("New Pinboard", systemImage: "plus")
                }
                .controlSize(.small)
                .fixedSize()
                .help("Create a pinboard")
            }
            HStack(spacing: AOMSpace.x2) {
                AOMScopeBar(items: Self.typeFilters, selection: $search.kind,
                            accessibilityLabel: "Clipboard type filter", wrapsLabels: true)
                if isNarrowed {
                    if let count {
                        Text(count == 1 ? "1 match" : "\(count.formatted()) matches")
                            .font(AOMFont.caption.monospacedDigit())
                            .foregroundStyle(AOMColor.textGuide)
                            .fixedSize()
                    }
                    Button("Clear Filters") { search.clearLibraryFilters() }
                        .controlSize(.small)
                        .fixedSize()
                        .help("Clear the search and filters, keeping the current pinboard")
                }
            }
        }
        .padding(.horizontal, AOMSpace.pageMargin)
        .padding(.bottom, AOMSpace.x2)
    }

    /// These choices use the shelf's source keys and calendar boundaries.
    /// The label keeps a narrowed scope visible when the menu closes.
    private var sourceAndDateMenu: some View {
        let app = search.source.map { value in
            sources.first(where: { $0.filterValue == value })?.name ?? AOMAppDisplayName.name(value)
        }
        let date = search.recentDays == 0 ? nil : ClipboardPanelState.dateFilterTitle(search.recentDays)
        let title = [app, date].compactMap { $0 }.aomMetaLine()
        return Menu {
            Picker("Date", selection: $search.recentDays) {
                Text("Any Time").tag(0)
                ForEach(ClipboardPanelState.dateFilters, id: \.code) { filter in
                    Text(filter.title).tag(filter.code)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Picker("App", selection: $search.source) {
                Text("All Apps").tag(String?.none)
                ForEach(sources) { source in
                    Text(source.name).tag(Optional(source.filterValue))
                }
            }
            .pickerStyle(.menu)
        } label: {
            Label(title.isEmpty ? "App and Date" : title, systemImage: "line.3.horizontal.decrease.circle")
                .lineLimit(1)
        }
        .controlSize(.small)
        .frame(maxWidth: title.isEmpty ? 126 : 200)
        .help(title.isEmpty ? "Filter by app and date" : title)
    }

    private static let typeFilters: [AOMScopeItem<ClipboardEntry.Kind?>] =
        [AOMScopeItem<ClipboardEntry.Kind?>(id: nil, title: "All Types", symbol: "line.3.horizontal.decrease")]
        + ClipboardEntry.Kind.allCases.map { AOMScopeItem(id: Optional($0), title: $0.displayName, symbol: $0.symbol) }

    private var pinboardsBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: AOMSpace.x2) {
                    filterChip("All Items", count: store.entries.count, symbol: "tray.full", selected: search.board == nil) {
                        search.board = nil
                    }
                    .id("all")
                    ForEach(store.boards) { board in
                        let count = boardCounts[board.id] ?? 0
                        filterChip(board.name, count: count, symbol: "pin", dot: clipboardBoardColor(board.color),
                                   selected: search.board == board.id) {
                            search.board = search.board == board.id ? nil : board.id
                        }
                        .id(board.id.uuidString)
                        .contextMenu {
                            Button("Delete Pinboard…", role: .destructive) { boardPendingDeletion = board }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: search.board, initial: true) { _, id in
                proxy.scrollTo(id?.uuidString ?? "all")
            }
            .onChange(of: store.boards.map(\.id)) { _, _ in
                if let id = search.board { proxy.scrollTo(id.uuidString) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 7.32.3: the count sits beside the name in guide ink, as in
    /// the scope bars elsewhere ("All 12"), not as "Name · 12"; the selected
    /// chip is marked by its plate, so its text stays the label colour.
    private func filterChip(_ title: String, count: Int? = nil, symbol: String, dot: Color? = nil, selected: Bool,
                            action: @escaping () -> Void) -> some View {
        let spoken = count.map { "\(title), \($0)" } ?? title
        return Button(action: action) {
            HStack(spacing: AOMSpace.x1) {
                // A pinboard is its colour dot and name (Paste); other chips keep their symbol.
                if let dot {
                    Circle().fill(dot).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(title).lineLimit(1)
                } else {
                    Label(title, systemImage: symbol)
                        .lineLimit(1)
                }
                if let count {
                    Text("\(count)").monospacedDigit().foregroundStyle(AOMColor.textGuide)
                }
            }
            .font(AOMFont.callout.weight(.medium))
            .foregroundStyle(selected ? AOMColor.text : AOMColor.textGuide)
            .padding(.horizontal, AOMSpace.x2)
            .frame(height: AOMFeatureSize.chip)
            .background(selected ? AOMColor.surface : AOMColor.track,
                        in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.aomSelected(selected))
        .help(spoken)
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
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
                Spacer()
                Button("Cancel") { showingNewTextSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    let text = newText
                    showingNewTextSheet = false
                    if let entry = store.createTextItem(text) {
                        target.selected = entry.id
                        showToast("Added “\(ClipboardSecretDisplay.title(entry).prefix(40))”")
                    } else {
                        toast.show("Couldn't add the text because history can't be saved right now", tone: .danger)
                    }
                }
                .buttonStyle(AOMPrimaryButtonStyle())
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
                                .fill(colorForBoard(colorName))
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
                    _ = store.createBoard(name: trimmed, color: newBoardColor)
                    showingNewBoardSheet = false
                    showToast("Created pinboard “\(trimmed)”")
                }
                .buttonStyle(AOMPrimaryButtonStyle())
                .disabled(newBoardName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: AOMFeatureSize.sheetCompact)
    }

    // MARK: - Helpers

    private func copy(expecting id: UUID? = nil, addressedTo row: UUID? = nil, plainText: Bool = false) {
        Task {
            guard let entry = liveEntry(expecting: id, addressedTo: row) else { return }
            do {
                _ = try await store.writeAsync(entryIDs: [entry.id], plainText: plainText, playSound: true)
                showToast("Copied “\(ClipboardSecretDisplay.title(entry).prefix(40))”")
            } catch { toast.show("Couldn't copy because \(error.localizedDescription)", tone: .danger) }
        }
    }

    private func togglePin(_ entry: ClipboardEntry, boardID: UUID) {
        guard let board = store.boards.first(where: { $0.id == boardID }) else { return }
        if entry.pinboardIDs.contains(board.id) {
            if store.unpin(entryID: entry.id, boardID: board.id) {
                showToast("Unpinned from \(board.name). It was older than the history limit, so it was deleted; Undo Delete restores it")
            } else {
                showToast("Unpinned from \(board.name)")
            }
        } else {
            let moves = store.settings.onePinboardPerItem && !entry.pinboardIDs.isEmpty
            store.pin(entryID: entry.id, boardID: board.id)
            showToast(moves ? "Moved to \(board.name)" : "Pinned to \(board.name)")
        }
    }

    private func showToast(_ message: String) { toast.show(message) }

    private func deletePendingBoard(deletingItems: Bool) {
        guard let board = boardPendingDeletion else { return }
        if search.board == board.id { search.board = nil }
        let deleted = store.deleteBoard(id: board.id, deletingItems: deletingItems)
        boardPendingDeletion = nil
        toast.show(deleted > 0 ? "Deleted \(board.name) and \(deleted) item\(deleted == 1 ? "" : "s")" : "Deleted \(board.name)",
                   action: { _ = store.undoDeletion() })
    }

    private func colorForBoard(_ name: String) -> Color { clipboardBoardColor(name) }
}

/// The grid and its keyboard share the exact same pitch, even after a resize.
enum ClipboardBoardCursor {
    /// Fit a third column in the minimum window while keeping full-size
    /// previews on a wider canvas. Keyboard navigation uses this same grid.
    static func layout(width: CGFloat, gap: CGFloat) -> (columns: Int, side: CGFloat) {
        let count = columns(width: width, side: 204, gap: gap)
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
            hint("return", "Copy")
            hint("delete.backward", "Delete")
        }
        .font(AOMFont.caption)
        .foregroundStyle(AOMColor.textGuide)
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Arrow keys select. Return copies. Delete removes.")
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

// MARK: - Clipboard Studio Card

private struct ClipboardStudioCard: View {
    let entry: ClipboardEntry
    let cardSide: CGFloat
    @State private var isHovered = false
    @State private var characters: (version: UUID, count: Int)?
    let isSelected: Bool
    /// False while the search field has the keyboard: the selection greys.
    let keyboardHere: Bool
    let boards: [ClipboardPinboard]
    let onCopy: () -> Void
    let onTogglePin: (ClipboardPinboard) -> Void
    let onDelete: () -> Void
    @Environment(\.self) private var environment
    private var appIcon: NSImage? { AppMetadataCache.shared.icon(for: entry.sourceBundleID) }

    /// 7.46 (Paste's card, PASTE-UIUX-SPEC §1): a square object, a header in the
    /// source app's colour with the type and the time, the content as the body,
    /// and a quiet footer that turns into the quick actions on hover.
    nonisolated static let side: CGFloat = 232
    static let headerHeight: CGFloat = 52
    static let footerHeight: CGFloat = 34
    /// The source app's icon, large in the header as Paste draws it.
    static let iconSide: CGFloat = 28

    /// The source app's colour, with black or white ink, whichever reads on it.
    private var header: (fill: Color, ink: Color) {
        let fill = AppMetadataCache.shared.bannerColor(for: entry.sourceBundleID, name: entry.sourceName)
        let resolved = fill.resolve(in: environment)
        let ns = NSColor(srgbRed: CGFloat(resolved.red), green: CGFloat(resolved.green), blue: CGFloat(resolved.blue), alpha: 1)
        return (fill, AOMSwatchContrast.prefersBlack(ns) ? .black : .white)
    }

    private var pinned: [ClipboardPinboard] { boards.filter { entry.pinboardIDs.contains($0.id) } }

    /// The quiet line under the content: what the item is, in numbers or words.
    private var metadata: String {
        if ClipboardSecretDisplay.conceals(entry) { return "Hidden" }
        switch entry.kind {
        case .text:
            guard let characters, characters.version == entry.contentVersion else { return entry.kind.displayName }
            let count = characters.count
            return count == 1 ? "1 character" : "\(count.formatted()) characters"
        case .file:
            let count = entry.fileURLs.count
            return count == 1 ? "1 file" : "\(count) files"
        case .link:
            return URL(string: entry.text ?? "")?.host ?? "Link"
        case .color:
            return (entry.text ?? "").uppercased()
        case .image:
            return "Image"
        }
    }

    var body: some View {
        let tint = header
        VStack(alignment: .leading, spacing: 0) {
            headerStrip(tint)
            Preview(entry: entry)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AOMColor.sunken)
                .clipped()
            footer
        }
        .frame(width: cardSide, height: cardSide)
        // The selection ring and the hover lift come from the object card (7.46).
        .aomObjectCard(selected: isSelected, dimSelection: !keyboardHere, radius: AOMRadius.object)
        .contentShape(RoundedRectangle(cornerRadius: AOMRadius.object, style: .continuous))
        .contextMenu {
            Button("Copy", action: onCopy)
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
        .aomVisibleTask(id: entry.contentVersion) {
            guard entry.kind == .text else { return }
            let content = await ClipboardPreviewCache.shared.content(for: entry)
            guard !Task.isCancelled else { return }
            characters = (entry.contentVersion, content.characterCount ?? entry.previewText.count)
        }
        .aomAnimation(.quick, value: isHovered)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(entry.kind.displayName): \(ClipboardSecretDisplay.title(entry))")
        .accessibilityAction(named: "Copy", onCopy)
    }

    private func headerStrip(_ tint: (fill: Color, ink: Color)) -> some View {
        HStack(alignment: .center, spacing: AOMSpace.x2) {
            VStack(alignment: .leading, spacing: 0) {
                Text([entry.kind.displayName, entry.sourceName].compactMap { $0 }.aomMetaLine())
                    .font(AOMFont.callout.weight(.semibold))
                    .lineLimit(1)
                Text(AOMRelativeTime.string(entry.lastCopiedAt))
                    .font(AOMFont.caption)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: AOMSpace.x1)
            if let appIcon {
                Image(nsImage: appIcon).resizable().interpolation(.high)
                    .frame(width: Self.iconSide, height: Self.iconSide)
                    .help(entry.sourceName ?? "Source App")
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(tint.ink)
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: Self.headerHeight)
        .frame(maxWidth: .infinity)
        .background(tint.fill)
    }

    /// The footer: the metadata at rest; Copy, Pin and Delete while hovered
    /// (the same three the context menu holds). Pinboards are dots at the end.
    private var footer: some View {
        HStack(spacing: AOMSpace.x2) {
            if isHovered {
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
                Text(metadata)
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textGuide)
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
        .foregroundStyle(AOMColor.textSecondary)
        .font(AOMFont.callout)
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: Self.footerHeight)
        .frame(maxWidth: .infinity)
    }

    fileprivate static func isLikelyCode(_ text: String) -> Bool {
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
        @Environment(\.aomPageActivity) private var pageActivity
        @State private var decoded: (revision: UUID, thumbnail: ClipboardThumbnailCache.Preview)?
        private var thumbnail: ClipboardThumbnailCache.Preview? {
            decoded?.revision == entry.contentVersion ? decoded?.thumbnail : nil
        }

        var body: some View {
            content
                .aomVisibleTask(id: entry.contentVersion) {
                    guard entry.kind == .image, let data = entry.imageData, thumbnail == nil,
                          let result = await ClipboardThumbnailCache.shared.cancellablePreview(
                              id: entry.id, revision: entry.contentVersion, data: data),
                          !Task.isCancelled, pageActivity.isActive else { return }
                    decoded = (entry.contentVersion, result)
                }
        }

        /// 7.22: the item revealed in this preview; a different item is
        /// concealed again.
        @State private var revealedID: UUID?

        @ViewBuilder private var content: some View {
            if revealedID != entry.id, ClipboardSecretDisplay.conceals(entry) {
                ClipboardConcealedContent(compact: !large, length: entry.text?.prefix(24).count) { revealedID = entry.id }
                    .padding(large ? 0 : AOMSpace.x3)
            } else {
                kindContent
            }
        }

        @ViewBuilder private var kindContent: some View {
            switch entry.kind {
            case .color:
                let hex = entry.text ?? "#000000"
                Rectangle().fill(Color(hex: hex))
                    .frame(minHeight: large ? AOMSize.tileMin : nil)
                    .overlay {
                        Text(hex.uppercased())
                            .font(AOMFont.mono.weight(.semibold))
                            .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x0_5)
                            .aomMediaBadge(radius: AOMRadius.panel)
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
                    Label(URL(string: entry.text ?? "")?.host ?? "Link", systemImage: "safari")
                        .font(AOMFont.callout.weight(.semibold))
                        .foregroundStyle(.tint)
                        .lineLimit(1)
                    Text(entry.text ?? "")
                        .font(large ? AOMFont.body : AOMFont.caption)
                        .foregroundStyle(AOMColor.textSecondary)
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
                    if let url = entry.fileURLs.first {
                        let side = large ? AOMFeatureSize.fileIconLarge : AOMFeatureSize.fileIcon
                        Image(nsImage: AppMetadataCache.shared.fileIcon(for: url)).resizable().scaledToFit()
                            .frame(width: side, height: side)
                    } else {
                        Image(systemName: "doc.fill").font(AOMFont.hero.weight(.regular)).foregroundStyle(AOMColor.textSecondary)
                    }
                    Text(entry.fileURLs.count > 1 ? "\(entry.fileURLs.first?.lastPathComponent ?? "") +\(entry.fileURLs.count - 1)"
                         : entry.fileURLs.first?.lastPathComponent ?? "File")
                        .font(AOMFont.caption.weight(.medium))
                        .foregroundStyle(AOMColor.text)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                }
                .padding(AOMSpace.x2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .text:
                let full = large ? (entry.text ?? entry.previewText) : entry.previewText
                let text = String(full.prefix(large ? 16000 : 600))
                let code = ClipboardStudioCard.isLikelyCode(text)
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    Text(code ? ClipboardCodeHighlighter.attributed(text) : AttributedString(text))
                        .font(code ? (large ? AOMFont.body : AOMFont.callout).monospaced() : (large ? AOMFont.body : AOMFont.callout))
                        .foregroundStyle(AOMColor.text)
                        .lineLimit(large ? nil : 5)
                        .textSelection(.enabled)
                        // A card's text fades out at its foot instead of cutting off (Paste).
                        .mask {
                            if large {
                                Rectangle()
                            } else {
                                LinearGradient(stops: [.init(color: .black, location: 0.72), .init(color: .clear, location: 1)],
                                               startPoint: .top, endPoint: .bottom)
                            }
                        }
                    if large, full.count > 16000 {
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

/// Dragging an item out of the library: its files, its link or its text,
/// the way the shelf hands them to other apps (#100).
@MainActor
enum ClipboardStudioDrag {
    static func provider(for entry: ClipboardEntry) -> NSItemProvider {
        guard !ClipboardSecretDisplay.conceals(entry) else { return NSItemProvider() }
        if let url = entry.fileURLs.first {
            return NSItemProvider(object: url as NSURL)
        }
        if entry.kind == .image, let data = entry.imageData, let image = NSImage(data: data) {
            return NSItemProvider(object: image)
        }
        if entry.kind == .link, let url = URL(string: (entry.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) {
            return NSItemProvider(object: url as NSURL)
        }
        return NSItemProvider(object: (entry.text ?? entry.title) as NSString)
    }
}

private extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue:  Double(b) / 255,
            opacity: Double(a) / 255
        )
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
                .font(AOMFont.callout.weight(.medium))
                .foregroundStyle(AOMColor.warningText)
            Text(ClipboardEmptyContent.lockRetryTimes)
                .font(AOMFont.caption)
                .foregroundStyle(AOMColor.textSecondary)
        }
        .lineLimit(wrap ? nil : 1)
        .fixedSize(horizontal: false, vertical: wrap)
        .accessibilityElement(children: .combine)
        // 7.36 (Codex Clipboard P1): VoiceOver can try again from the notice.
        .accessibilityActions {
            if !store.isLoading {
                Button("Try Again") { Task { await store.recoverStorage() } }
            }
        }
    }

    @ViewBuilder private var action: some View {
        if store.isLoading {
            HStack(spacing: AOMSpace.x1) {
                ProgressView().controlSize(.small)
                Text("Answer the Keychain prompt")
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textSecondary)
            }
        } else {
            Button("Try Again") { Task { await store.recoverStorage() } }
                .controlSize(compact ? .small : .regular)
                .help("Ask macOS for the key now, then choose Always Allow")
        }
    }
}
