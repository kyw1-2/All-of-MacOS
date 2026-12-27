import AOMCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import QuickLookUI

@MainActor
struct ClipboardPanelView: View {
    @ObservedObject var store: ClipboardStore
    @ObservedObject var state: ClipboardPanelState
    let controller: ClipboardPanelController
    @FocusState private var searchFocused: Bool
    @State private var confirmRecovery = false
    @State private var boardPendingDeletion: ClipboardStore.BoardDeletionReview?
    /// The pinboard tab a card is being dragged over (design-3.4.0 #99).
    @State private var dropTargetTab: String?
    /// Link cards follow their switches without reopening the shelf.
    @ObservedObject var preferences = ClipboardPreferences.shared

    var entries: [ClipboardEntry] { state.displayedResults(in: store) }
    private var sources: [ClipboardStore.AppSource] { store.availableAppSources }

    var body: some View {
        let results = entries
        VStack(spacing: 0) {
            PastePanelResizeGrip()
                .frame(height: 4)
                .help("Drag to resize · Double-click to reset")
            headerBar
            // Active tokens stay in the search capsule; suggestions remain keyboard focusable below it.
            if state.searchExpanded {
                searchSuggestions
            }
            if store.storageStatus == .unreadableArchive {
                HStack(spacing: AOMSpace.x2) {
                    Label("History isn’t saving. The original file is unreadable.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(AOMColor.warningText)
                    Spacer()
                    Button("Recover Storage…") { confirmRecovery = true }
                        .confirmationDialog("Recover Clipboard Storage?", isPresented: $confirmRecovery, titleVisibility: .visible) {
                            Button("Archive Unreadable File and Resume", role: .destructive) {
                                Task { await store.recoverStorage() }
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("AOM keeps the unreadable file under a new name and starts a new history.")
                        }
                }
                .padding(.horizontal, Self.shelfInset)
                .padding(.bottom, AOMSpace.x1)
            } else if store.storageStatus == .transientFailure && (!entries.isEmpty || isFiltering || state.board != nil) {
                ClipboardLockNotice(store: store, compact: true)
                    .padding(.horizontal, Self.shelfInset)
                    .padding(.bottom, AOMSpace.x1)
            }
            carouselContent(results)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Messages float over the shelf instead of pushing the cards up, and
        // fade away on their own (Paste shows no permanent status row).
        .overlay(alignment: .bottom) {
            if !state.status.isEmpty {
                HStack(spacing: AOMSpace.x2) {
                    Text(state.status)
                        .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ClipboardStatus")
                    Button { state.status = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(AOMColor.textSecondary)
                    }.buttonStyle(.plain).help("Dismiss Message").accessibilityLabel("Dismiss Message")
                }
                .padding(.leading, AOMSpace.x4).padding(.trailing, AOMSpace.x2).frame(minHeight: AOMSize.rowSingle)
                // The shelf is already glass: the message is an opaque capsule (c.4).
                .aomInPanelCapsule()
                .padding(.bottom, AOMSpace.x3)
                .transition(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                            ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .aomAnimation(.standard, value: state.status)
        .task(id: state.status) {
            guard !state.status.isEmpty else { return }
            let shown = state.status
            // VoiceOver hears every message; longer ones stay long enough to
            // read (about three words a second, 3.5 to 8 seconds).
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: shown,
                                            .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            try? await Task.sleep(for: .seconds(ClipboardStatusTiming.seconds(for: shown)))
            if !Task.isCancelled, state.status == shown { state.status = "" }
        }
        .modifier(PastePanelBackground())
        .alert("Delete selected items?", isPresented: Binding(
            get: { !state.pendingDeletion.isEmpty },
            set: { if !$0 { state.pendingDeletion = [] } }
        )) {
            Button("Delete", role: .destructive) { controller.delete(state.pendingDeletion) }
            Button("Cancel", role: .cancel) { state.pendingDeletion = [] }
        } message: {
            Text("\(state.pendingDeletion.count) items will be removed from the history. You can undo with ⌘Z.")
        }
        .alert("Delete “\(boardPendingDeletion?.name ?? "")”?", isPresented: Binding(
            get: { boardPendingDeletion != nil },
            set: { if !$0 { boardPendingDeletion = nil } }
        ), presenting: boardPendingDeletion) { review in
            let only = review.onlyHere
            Button(only == 0 ? "Delete Pinboard" : "Delete Pinboard and \(only) Item\(only == 1 ? "" : "s")", role: .destructive) {
                deleteBoard(review, deletingItems: true)
            }
            if only > 0 {
                Button("Delete Pinboard, Keep Items") { deleteBoard(review, deletingItems: false) }
            }
            Button("Cancel", role: .cancel) { boardPendingDeletion = nil }
        } message: { review in
            Text(ClipboardBoardDeletionCopy.message(onlyHere: review.onlyHere))
        }
        // `--aom-clipboard-preview-open` (isolated previews only): opens the
        // first card's preview, so its title bar can be reviewed.
        .task {
            guard PresetManager.isUIPreview,
                  ProcessInfo.processInfo.arguments.contains("--aom-clipboard-preview-open") else { return }
            try? await Task.sleep(for: .seconds(2))
            if let first = entries.first { controller.openPreview(first) }
        }
        .onChange(of: state.searchFocusToken) { _, _ in
            withAnimation(AOMMotion.quick) {
                state.searchExpanded = true
            }
            DispatchQueue.main.async { searchFocused = true }
        }
        .onChange(of: searchFocused) { _, focused in state.searchFieldActive = focused }
        .onChange(of: state.searchFieldActive) { _, focused in searchFocused = focused }
        .onChange(of: state.searchExpanded) { _, expanded in if !expanded { searchFocused = false } }
        .onChange(of: state.focusedID) { _, id in
            if id != nil {
                // Card selection has priority over the old search cursor.
                searchFocused = false
                state.searchFieldActive = false
            }
        }
        .onChange(of: state.query) { _, _ in
            absorbChipTokens()
            state.clearSelection()
        }
        .onChange(of: state.kind) { _, _ in state.clearSelection() }
        .onChange(of: state.source) { _, _ in state.clearSelection() }
        .onChange(of: state.recentDays) { _, _ in state.clearSelection() }
        .onChange(of: state.displayedIDs) { _, ids in
            let visible = Set(ids)
            let selection = state.selected.intersection(visible)
            if state.selected != selection { state.selected = selection }
            if let id = state.focusedID, !visible.contains(id) { state.focusedID = nil }
            if let preview = state.preview, !visible.contains(preview.id) { state.preview = nil }
        }
        .aomSheet(item: Binding(
            get: { state.editor?.isTextEditor == false ? state.editor : nil },
            set: { if $0 == nil, state.editor?.isTextEditor == false { state.editor = nil } }
        )) { request in ClipboardEditorSheet(request: request, store: store) }
        .background(ClipboardTextEditorPresenter(request: $state.editor, store: store))
    }

    // MARK: - Paste-inspired search, horizontal pinboards and filters

    // Keep layout arithmetic outside the SwiftUI view-builder expression.
    private func pinboardScrollWidth(containerWidth: CGFloat) -> CGFloat {
        let boardsWidth = store.boards.reduce(CGFloat(170)) { total, board in
            total + min(CGFloat(190), CGFloat(board.name.count * 8 + 35))
        }
        let reserve = state.searchExpanded
            ? (ClipboardSearchQuery.filterTokens(in: state.query).isEmpty ? CGFloat(620) : CGFloat(810))
            : (containerWidth >= 780 ? CGFloat(380) : CGFloat(218))
        let available = containerWidth - reserve
        return max(CGFloat(90), min(CGFloat(560), min(available, boardsWidth)))
    }

    /// Deletes the pinboard awaiting confirmation; Undo Delete restores it.
    private func deleteBoard(_ board: ClipboardStore.BoardDeletionReview, deletingItems: Bool) {
        boardPendingDeletion = nil
        guard let deleted = store.deleteBoard(review: board, deletingItems: deletingItems)?.deleted else {
            state.status = "Pinboard changed. Nothing was deleted."
            return
        }
        if state.board == board.id { state.selectBoard(nil) }
        state.status = deleted > 0
            ? "Deleted “\(board.name)” and \(deleted) item\(deleted == 1 ? "" : "s"). Press ⌘Z to undo."
            : "Deleted “\(board.name)”. Press ⌘Z to undo."
    }

    /// Typed `type:`/`from:`/`board:` tokens become chip selections, so the
    /// chips and the query never disagree. Unknown apps or boards stay typed.
    /// While searches cover every list, a `board:` token stays in the query:
    /// it is the only way to narrow such a search to one pinboard.
    private func absorbChipTokens() {
        var query = state.query
        for filter in ClipboardSearchQuery.chipFilters(in: query) {
            switch filter.field {
            case "type":
                guard let kind = ClipboardSearchQuery.kind(named: filter.value) else { continue }
                state.kind = kind
            case "from":
                guard let source = sources.first(where: { $0.name.caseInsensitiveCompare(filter.value) == .orderedSame
                    || $0.bundleID?.caseInsensitiveCompare(filter.value) == .orderedSame }) else { continue }
                state.source = source.filterValue
            case "board":
                guard !store.settings.searchesAllLists,
                      let board = store.boards.first(where: { $0.name.caseInsensitiveCompare(filter.value) == .orderedSame }) else { continue }
                state.selectBoard(board.id)
            default: continue
            }
            query = ClipboardSearchQuery.removing(token: filter.token, from: query)
        }
        if query != state.query { state.query = query.isEmpty ? "" : query + " " }
    }

    /// The Filters popover's Pinboard choice. While searches cover every list
    /// it adds or removes a `board:` filter; otherwise it opens the pinboard.
    private func toggleBoardFilter(_ board: ClipboardPinboard) {
        guard store.settings.searchesAllLists, state.isSearching || state.searchExpanded else {
            state.selectBoard(state.board == board.id ? nil : board.id)
            return
        }
        let token = "board:\"\(board.name)\""
        if ClipboardSearchQuery.tokens(in: state.query).contains(token) {
            state.query = ClipboardSearchQuery.removing(token: token, from: state.query)
        } else {
            state.query = ClipboardSearchQuery.inserting(token: token, into: state.query)
        }
    }

    private func boardFilterSelected(_ board: ClipboardPinboard) -> Bool {
        guard store.settings.searchesAllLists, state.isSearching || state.searchExpanded else { return state.board == board.id }
        return ClipboardSearchQuery.tokens(in: state.query).contains("board:\"\(board.name)\"")
    }

    /// Paste-style filter chips under the search field: kind, date and the
    /// apps you copy from most. Selecting a chip and typing its token are the
    /// same filter.
    private var searchSuggestions: some View {
        ScrollView(.horizontal) {
            HStack(spacing: AOMSpace.x1) {
                ForEach(ClipboardEntry.Kind.allCases) { kind in
                    quickChip(kind.displayName, icon: symbol(kind), selected: state.kind == kind,
                              help: "Only \(kind.displayName.lowercased()) items (type:\(kind.rawValue))") {
                        state.kind = state.kind == kind ? nil : kind
                    }
                }
                Divider().frame(height: AOMSpace.x4)
                ForEach([1, -7, 30], id: \.self) { code in
                    quickChip(ClipboardPanelState.dateFilterTitle(code), icon: "calendar", selected: state.recentDays == code,
                              help: "Copied \(ClipboardPanelState.dateFilterTitle(code).lowercased())") {
                        state.recentDays = state.recentDays == code ? 0 : code
                    }
                }
                if state.recentDays != 0, ![1, -7, 30].contains(state.recentDays) {
                    quickChip(ClipboardPanelState.dateFilterTitle(state.recentDays), icon: "calendar", selected: true, help: "Date filter") {
                        state.recentDays = 0
                    }
                }
                if !sources.isEmpty { Divider().frame(height: AOMSpace.x4) }
                ForEach(chipSources) { source in
                    quickChip(source.name, icon: nil, appIcon: AppMetadataCache.shared.icon(for: source.bundleID),
                              selected: state.source == source.filterValue,
                              help: "Copied from \(source.name) (from:\"\(source.name)\")") {
                        state.source = state.source == source.filterValue ? nil : source.filterValue
                    }
                }
                ForEach(filterSuggestions, id: \.self) { token in
                    Button("+ " + token) { state.query = ClipboardSearchQuery.inserting(token: token, into: state.query); state.searchFocusToken = UUID() }
                        .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                }
                if state.query.isEmpty {
                    ForEach(state.recentSearches.prefix(3), id: \.self) { query in
                        Button(query) { state.query = query }.buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                    }
                }
            }.padding(.horizontal, AOMSpace.x6).padding(.bottom, AOMSpace.x1 + AOMSpace.x0_5)
        }.scrollIndicators(.never).frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
    }
    /// The three most-used apps, plus the selected one if it is not among them.
    private var chipSources: [ClipboardStore.AppSource] {
        var top = Array(sources.prefix(3))
        if let selected = state.source, !top.contains(where: { $0.filterValue == selected }),
           let source = sources.first(where: { $0.filterValue == selected }) { top.append(source) }
        return top
    }

    /// One filter under the search field: the shared filter chip, with a
    /// resting fill so it reads as a button on the glass shelf.
    private func quickChip(_ title: String, icon: String?, appIcon: NSImage? = nil, selected: Bool,
                           help: String, action: @escaping () -> Void) -> some View {
        AOMFilterChip(title, symbol: icon, appIcon: appIcon, selected: selected, filled: true, showsClear: true,
                      help: help, action: action)
    }
    /// Token completions, only while a token is being typed ("from:Sa…").
    private var filterSuggestions: [String] {
        let suffix = state.query.last?.isWhitespace == true ? "" : (ClipboardSearchQuery.editableText(in: state.query).split(separator: " ").last.map(String.init) ?? "")
        guard suffix.contains(":") else { return [] }
        let all = ClipboardEntry.Kind.allCases.map { "type:" + $0.rawValue }
            + store.availableAppSources.prefix(6).map { "from:\"" + $0.name + "\"" }
            + store.boards.prefix(6).map { "board:\"" + $0.name + "\"" }
        return Array(all.filter { !state.query.contains($0) && $0.localizedCaseInsensitiveContains(suffix) }.prefix(7))
    }

    private var shelfSearchButton: some View {
        Button { state.searchFocusToken = UUID() } label: {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "magnifyingglass")
                    .font(AOMFont.body.weight(.medium))
                if !state.searchExpanded {
                    Text("Search").font(AOMFont.body)
                    AOMKeycap(text: "⌘F")
                }
            }
            .foregroundStyle(searchFocused ? AOMColor.text : AOMColor.textGuide)
            .padding(.horizontal, state.searchExpanded ? AOMSpace.x1 : AOMSpace.x3)
            .frame(height: AOMSize.rowStandard)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Search Clipboard (⌘F)")
        .accessibilityLabel("Search Clipboard")
    }

    /// Queueing is explicit and does not start collecting future copies.
    /// A stale selection may not enqueue a different set of items.
    private var stackAction: some View {
        let selection = state.selected
        return Button {
            guard selection == state.selected, !state.isSearchPending else { return }
            if selection.isEmpty {
                controller.showStack(startCollecting: false)
            } else if Set(state.selectedIDs(in: store)) == selection {
                controller.enqueueSelection()
            }
        } label: {
            HStack(spacing: AOMSpace.x1) {
                Image(systemName: "square.stack")
                if selection.isEmpty {
                    Text("Paste Stack")
                    if !state.stack.isEmpty { Text(state.stack.count.formatted()).monospacedDigit() }
                } else {
                    Text("Queue \(selection.count)").monospacedDigit()
                }
            }
        }
        .buttonStyle(AOMSoftButtonStyle())
        .controlSize(.small)
        .fixedSize()
        .help(selection.isEmpty ? "Show Paste Stack" : "Add the selection to Paste Stack")
    }

    private var headerBar: some View {
        GeometryReader { geometry in
        HStack(spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x3) {
                HStack(spacing: AOMSpace.x2) {
                shelfSearchButton
                if state.searchExpanded {
                    if !ClipboardSearchQuery.filterTokens(in: state.query).isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: AOMSpace.x1) {
                                ForEach(ClipboardSearchQuery.filterTokens(in: state.query), id: \.self) { token in
                                    ClipboardSearchTokenChip(token: token, update: { edited in
                                        state.query = ClipboardSearchQuery.replacing(token: token, with: edited, in: state.query)
                                        state.searchFocusToken = UUID()
                                    }, remove: {
                                        state.query = ClipboardSearchQuery.removing(token: token, from: state.query)
                                        state.searchFocusToken = UUID()
                                    })
                                }
                            }
                        }.scrollIndicators(.never).frame(maxWidth: AOMFeatureSize.shelfTokenStrip)
                    }
                    TextField("Search Clipboard", text: Binding(
                        get: { ClipboardSearchQuery.editableText(in: state.query) },
                        set: { state.query = ClipboardSearchQuery.updatingEditableText($0, in: state.query) }))
                        .textFieldStyle(.plain).focusEffectDisabled()
                        .font(AOMFont.body)
                        .focused($searchFocused)
                        .frame(width: min(AOMFeatureSize.shelfSearchField.upperBound,
                                          max(AOMFeatureSize.shelfSearchField.lowerBound, geometry.size.width * 0.28)))
                        .accessibilityIdentifier("PasteStyleClipboardSearch")
                        .help("Search text, apps and image text; quotes, -word, from:, board:, type:")
                        .onSubmit {
                            state.rememberSearch()
                            searchFocused = false
                            // 9.3.1: also when the search is still running. Return
                            // pressed right after the last letter did nothing.
                            state.selectNeighbor(at: 0, in: store)
                        }
                    // 7.40 (design-7.39 §5.4, left open): searching by meaning is a
                    // switch you can see; it writes the "~" the field always understood.
                    Button {
                        state.query = ClipboardPanelState.togglingMeaning(state.query)
                        state.searchFocusToken = UUID()
                    } label: {
                        Image(systemName: "text.magnifyingglass")
                            .foregroundStyle(ClipboardPanelState.asksForMeaning(state.query) ? AOMColor.accent : AOMColor.textSecondary)
                            .frame(width: AOMIcon.hitArea - AOMSpace.x0_5, height: AOMIcon.hitArea)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(ClipboardPanelState.asksForMeaning(state.query) ? "Searching by meaning; click to match words"
                                                                         : "Search by meaning")
                    .accessibilityLabel("Search by meaning")
                    .accessibilityValue(ClipboardPanelState.asksForMeaning(state.query) ? "On" : "Off")
                    .accessibilityAddTraits(.aomIf(ClipboardPanelState.asksForMeaning(state.query), .isSelected))
                    if store.indexingImages {
                        ProgressView().controlSize(.mini).help("Indexing image text…")
                            .accessibilityLabel("Indexing image text")
                    }
                    if !state.query.isEmpty || hasFilters {
                        Text(resultsLabel)
                            .font(AOMFont.caption).monospacedDigit().foregroundStyle(AOMColor.textGuide).fixedSize()
                            // Not "0 results" while nobody knows yet.
                            .opacity(state.isSearchPending ? 0 : 1)
                            .help(state.searchesAllLists(in: store)
                                  ? "Search looks through Clipboard History and every pinboard. Add board:Name to search one pinboard."
                                  : "Results in the list on screen")
                    }
                    Button {
                        state.query = ""
                        state.searchExpanded = false
                        searchFocused = false
                    } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(AOMColor.textSecondary) }
                    .buttonStyle(.plain)
                    .help("Close Search")
                    .accessibilityLabel("Close Search")
                    Button { state.filtersExpanded.toggle() } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                            .foregroundStyle(hasFilters ? AOMColor.accent : AOMColor.textSecondary)
                            .frame(width: AOMIcon.hitArea - AOMSpace.x0_5, height: AOMIcon.hitArea)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Filters")
                    .accessibilityLabel("Filters")
                    .aomPopover(isPresented: $state.filtersExpanded, arrowEdge: .top) { filterPopover }
                }
                }
                .padding(.horizontal, state.searchExpanded ? AOMSpace.x2 : 0)
                .frame(height: AOMFeatureSize.barControlHeight + AOMSpace.x0_5)
                .background(state.searchExpanded ? AOMColor.object : AOMColor.sunken, in: Capsule())
                .overlay {
                    if searchFocused {
                        Capsule().strokeBorder(AOMColor.focusRing, lineWidth: 2).allowsHitTesting(false)
                    }
                }
                ScrollView(.horizontal) {
                    HStack(spacing: AOMSpace.x3) {
                        boardButton("Clipboard", color: AOMColor.textSecondary, icon: "clock.arrow.circlepath", id: nil)
                        ForEach(store.boards) { board in
                            boardButton(board.name, color: PasteClipboardPalette.board(board.color),
                                        icon: board.isLocked == true ? "lock.fill" : nil, id: board.id)
                                .contextMenu {
                                    // 8.9 (R-242): lock a pinboard behind Touch ID.
                                    if board.isLocked == true {
                                        Button("Lock Now") {
                                            store.relockBoards()
                                            if state.board == board.id { state.selectBoard(nil) }
                                        }
                                        Button("Remove Lock…") { Task { await ClipboardBoardLock.removeLock(board, in: store) } }
                                    } else {
                                        Button("Lock with Touch ID") {
                                            store.setBoardLocked(id: board.id, locked: true)
                                            if state.board == board.id { state.selectBoard(nil) }
                                        }
                                    }
                                    Divider()
                                    Button("Rename") {
                                        state.editor = .init(operation: .renameBoard(board.id), title: "Rename Pinboard", text: board.name)
                                    }
                                    Button("Delete…", role: .destructive) { boardPendingDeletion = store.reviewBoardDeletion(id: board.id) }
                                    Divider()
                                    ForEach(PasteClipboardPalette.boardColors, id: \.self) { color in
                                        Button { store.setBoardColor(id: board.id, color: color) } label: {
                                            Label {
                                                Text(color.capitalized)
                                            } icon: {
                                                Image(nsImage: PasteClipboardPalette.swatch(color, selected: board.color == color))
                                            }
                                        }
                                    }
                                }
                        }
                        // 7.34: while the saved history waits for its Keychain
                        // key its pinboards are missing; say so where they
                        // would be, with the way to unlock them.
                        if store.storageStatus == .transientFailure {
                            Button { Task { await store.retrySavingNow() } } label: {
                                Label("Pinboards locked", systemImage: "lock.fill")
                                    .aomText(AOMFont.callout.weight(.medium), AOMColor.warningText)
                            }
                            .buttonStyle(.plain)
                            .help("Try again to unlock your saved history and pinboards")
                            .accessibilityLabel("Unlock saved history and pinboards")
                        }
                        Button {
                            state.editor = .init(operation: .newBoard, title: "New Pinboard", text: "")
                        } label: {
                            Image(systemName: "plus").font(AOMFont.pageStatus.weight(.regular))
                                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Add Pinboard (⇧⌘N)")
                        .accessibilityLabel("Add Pinboard")
                    }
                    .padding(.horizontal, AOMSpace.x1)
                    .background(NativeScrollChrome(.hidden))
                }.scrollIndicators(.never)
                .frame(width: pinboardScrollWidth(containerWidth: geometry.size.width))
            }
            Spacer(minLength: 0)
            if !state.searchExpanded, geometry.size.width >= 780 {
                stackAction
            }
            Color.clear.frame(width: AOMSpace.x8, height: AOMIcon.hitArea).accessibilityHidden(true)
        }
        .overlay(alignment: .trailing) {
            Menu {
                Button("New Text Item") { state.editor = .init(operation: .newText, title: "New Text Item", text: "") }
                Button("New Pinboard…") { state.editor = .init(operation: .newBoard, title: "New Pinboard", text: "") }
                Divider()
                Button("Paste Stack") { controller.showStack() }
                Button("Add Selection to Paste Stack") { controller.enqueueSelection() }
                    .disabled(state.selected.isEmpty)
                Divider()
                Menu("Filters") {
                    compactTypeMenu
                    compactAppMenu
                    compactTimeMenu
                    if hasFilters {
                        Divider()
                        Button("Clear Filters") { state.clear(.filters) }
                    }
                }
                Button("Undo Delete") { controller.undoDelete() }.disabled(!store.canUndoDeletion)
                Button("Erase History…") { controller.confirmEraseHistory() }
                    .disabled(!store.entries.contains { $0.pinboardIDs.isEmpty })
                Divider()
                Button("Settings…") { controller.openSettings() }
                Divider()
                if store.paused {
                    Button("Resume Clipboard History") { controller.togglePause() }
                } else {
                    Menu("Pause Clipboard History") {
                        Button("For 5 Minutes") { controller.pause(for: 5) }
                        Button("For 15 Minutes") { controller.pause(for: 15) }
                        Button("For 1 Hour") { controller.pause(for: 60) }
                        Button("For 8 Hours") { controller.pause(for: 480) }
                        Divider()
                        Button("Until Resumed") { controller.pause(for: nil) }
                    }
                }
                Button("Close") { controller.hide() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(AOMFont.pageStatus)
                    .foregroundStyle(store.paused || state.kind != nil || state.source != nil || state.recentDays != 0 ? AOMColor.accent : AOMColor.text)
                    .frame(width: AOMIcon.hitArea + AOMSpace.x0_5, height: AOMIcon.hitArea + AOMSpace.x0_5)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Clipboard Options and Filters")
            .accessibilityLabel("Clipboard Options")
        }
        .padding(.horizontal, AOMSpace.x5)
        .frame(height: AOMSize.rowDetail)
        }
        .frame(height: AOMSize.rowDetail)
        .accessibilityIdentifier("PasteStyleClipboardToolbar")
    }

    // 7.38: the label is a method of its own; with it inline the button took
    // 0.24 s to type-check.
    private func boardLabel(_ name: String, color: Color, icon: String?, id: UUID?) -> some View {
        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            if let icon {
                Image(systemName: icon)
                    .aomText(AOMFont.caption, state.board == id ? AOMColor.text : AOMColor.textSecondary)
            } else {
                Circle().fill(color).frame(width: AOMFeatureSize.chipDot + AOMSpace.x1, height: AOMFeatureSize.chipDot + AOMSpace.x1)
            }
            if !state.searchExpanded || state.board == id {
                Text(name)
                    .font(state.board == id ? AOMFont.pageStatus : AOMFont.body)
                    .lineLimit(1)
                    .frame(maxWidth: 144)
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: AOMIcon.hitArea + AOMSpace.x0_5)
        .background(state.board == id
                    ? AOMColor.groupHover
                    : Color.clear,
                    in: Capsule())
        .foregroundStyle(state.board == id ? AOMColor.text : AOMColor.textGuide)
        .contentShape(Rectangle())
    }

    /// 8.16 (N08): hold a card over a closed, unlocked pinboard and it opens;
    /// drop on one of its cards to place it there. Letting go anywhere else
    /// returns to the board you were on.
    private func springTab(_ id: UUID?, key: String, name: String, targeted: Bool) {
        guard let id, store.isBoardOpen(id), !targeted || state.board != id else {
            state.spring.exit(key)
            return
        }
        let previous = state.board
        state.spring.targeted(key, targeted, sentence: AOMSpringLoading.sentence("pin to", name),
                              open: { state.selectBoard(id) }, revert: { state.selectBoard(previous) })
    }

    private func boardButton(_ name: String, color: Color, icon: String?, id: UUID?) -> some View {
        Button {
            // 8.9 (R-242): a locked pinboard opens after Touch ID.
            if let id, let board = store.boards.first(where: { $0.id == id }), !store.isBoardOpen(id) {
                Task { if await ClipboardBoardLock.unlock(board, in: store) { state.selectBoard(id) } }
            } else {
                state.selectBoard(id)
            }
        } label: {
            boardLabel(name, color: color, icon: icon, id: id)
        }
        .buttonStyle(.plain)
        .help(name)
        // The name stays readable to VoiceOver while search hides it.
        .accessibilityLabel(name)
        .aomDropTarget(dropTargetTab == (id?.uuidString ?? "history"), radius: (AOMIcon.hitArea + AOMSpace.x0_5) / 2)
        .modifier(ClipboardSpringTabFeedback(spring: state.spring, key: id?.uuidString ?? "history",
                                             sentence: AOMSpringLoading.sentence("pin to", name),
                                             radius: (AOMIcon.hitArea + AOMSpace.x0_5) / 2))
        .accessibilityIdentifier("PasteStylePinboard_\(id?.uuidString ?? "clipboard-history")")
        .accessibilityAddTraits(.aomSelected(state.board == id))
        .onDrag {
            let provider = NSItemProvider()
            if let id { provider.registerDataRepresentation(forTypeIdentifier: PasteClipboardDrag.boardType, visibility: .ownProcess) { done in done(Data(id.uuidString.utf8), nil); return nil } }
            return provider
        }
        .onDrop(of: [PasteClipboardDrag.entryType, PasteClipboardDrag.boardType], isTargeted: Binding(
            get: { dropTargetTab == (id?.uuidString ?? "history") },
            // History takes no drops, so it never lights up as a target.
            set: { targeted in
                let key = id?.uuidString ?? "history"
                if targeted, id != nil { dropTargetTab = key } else if dropTargetTab == key { dropTargetTab = nil }
                springTab(id, key: key, name: name, targeted: targeted)
            })) { providers in
            if let id, let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(PasteClipboardDrag.boardType) }) {
                provider.loadDataRepresentation(forTypeIdentifier: PasteClipboardDrag.boardType) { data, _ in
                    guard let data, let raw = String(data: data, encoding: .utf8), let moved = UUID(uuidString: raw) else { return }
                    Task { @MainActor in store.moveBoard(moved, before: id) }
                }
                return true
            }
            guard let id, let provider = providers.first(where: {
                $0.hasItemConformingToTypeIdentifier(PasteClipboardDrag.entryType)
            }) else { return false }
            state.spring.drop()
            // Paste: dragging a card from one pinboard onto another moves it;
            // holding ⌥ copies (a separate copy while each item stays on one
            // pinboard). Dragging out of History always adds.
            let sourceBoard = state.board
            let copies = NSEvent.modifierFlags.contains(.option)
            provider.loadDataRepresentation(forTypeIdentifier: PasteClipboardDrag.entryType) {
                data, _ in
                guard let data, let raw = String(data: data, encoding: .utf8),
                      let entryID = UUID(uuidString: raw) else { return }
                Task { @MainActor in
                    if copies {
                        store.copy(entryID: entryID, toBoard: id)
                    } else {
                        store.movePin(entryID: entryID, from: sourceBoard, to: id)
                    }
                }
            }
            return true
        }
    }

    private var hasFilters: Bool { state.hasFacetFilters }

    private var resultsLabel: String {
        let total = entries.count
        let count = total == 1 ? "1 result" : "\(total) results"
        return state.searchesAllLists(in: store) ? count + " in all lists" : count
    }

    private var filterPopover: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x1 + AOMSpace.x0_5), count: 3)
        return VStack(spacing: 0) {
            HStack {
                Text("Filters").aomText(AOMFont.headline, AOMColor.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Clear Filters") { state.clear(.filters) }
                    .buttonStyle(AOMSoftButtonStyle())
                    .disabled(!hasFilters)
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x2)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    filterSection("Type")
                    LazyVGrid(columns: columns, spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                        ForEach(ClipboardEntry.Kind.allCases) { kind in
                            filterChip(kind.displayName, icon: symbol(kind), selected: state.kind == kind) {
                                state.kind = state.kind == kind ? nil : kind
                            }
                        }
                    }
                    if !sources.isEmpty {
                        filterSection("App")
                        LazyVGrid(columns: columns, spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                            ForEach(sources) { source in
                                filterChip(source.name, icon: nil,
                                           appIcon: AppMetadataCache.shared.icon(for: source.bundleID),
                                           selected: state.source == source.filterValue) {
                                    state.source = state.source == source.filterValue ? nil : source.filterValue
                                }
                                .help("\(source.name) · \(source.count) saved clips")
                            }
                        }
                    }
                    if !store.boards.isEmpty {
                        filterSection("Pinboard")
                        LazyVGrid(columns: columns, spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                            ForEach(store.boards) { board in
                                filterChip(board.name, icon: nil, dot: PasteClipboardPalette.board(board.color),
                                           selected: boardFilterSelected(board)) {
                                    toggleBoardFilter(board)
                                }
                            }
                        }
                    }
                    filterSection("Date")
                    LazyVGrid(columns: columns, spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                        ForEach(ClipboardPanelState.dateFilters, id: \.code) { filter in
                            filterChip(filter.title, icon: "calendar", selected: state.recentDays == filter.code) {
                                state.recentDays = state.recentDays == filter.code ? 0 : filter.code
                            }
                        }
                    }
                }
                .padding(AOMSpace.rowInset)
            }
            .scrollIndicators(.aomQuiet)
        }
        .frame(width: AOMFeatureSize.shelfFilterPopover.width).frame(maxHeight: AOMFeatureSize.shelfFilterPopover.height)
    }

    private func filterSection(_ title: String) -> some View {
        Text(title).aomText(AOMFont.callout.weight(.semibold), AOMColor.textGuide)
            .padding(.top, AOMSpace.x1).accessibilityAddTraits(.isHeader)
    }

    /// A choice in the Filters popover grid: the shared filter chip, full
    /// width in its cell. Pinboards show their colour, apps their icon.
    private func filterChip(_ title: String, icon: String?, appIcon: NSImage? = nil, dot: Color? = nil,
                            selected: Bool, action: @escaping () -> Void) -> some View {
        AOMFilterChip(title, symbol: icon ?? (appIcon == nil && dot == nil ? "app" : nil), appIcon: appIcon, dot: dot,
                      selected: selected, filled: true, expands: true, action: action)
    }

    // MARK: - Filters in the overflow menu

    private var compactTypeMenu: some View {
        Menu("Type") {
            Button("All Types") { state.kind = nil }
            Divider()
            ForEach(ClipboardEntry.Kind.allCases) { kind in
                Button { state.kind = kind } label: {
                    HStack {
                        Text(kind.displayName)
                        if state.kind == kind { Image(systemName: "checkmark") }
                    }
                }
            }
        }
    }

    private var compactAppMenu: some View {
        Menu("App") {
            Button("All Apps") { state.source = nil }
            Divider()
            ForEach(sources) { source in
                Button { state.source = source.filterValue } label: {
                    HStack {
                        if let appIcon = AppMetadataCache.shared.icon(for: source.bundleID) {
                            Image(nsImage: appIcon).resizable().scaledToFit()
                                .frame(width: 16, height: 16).accessibilityHidden(true)
                        } else {
                            Image(systemName: "app")
                        }
                        Text(source.name)
                        if state.source == source.filterValue { Image(systemName: "checkmark") }
                    }
                }
            }
        }
    }

    private var compactTimeMenu: some View {
        Menu("Date") {
            Button("Any Time") { state.recentDays = 0 }
            Divider()
            ForEach(ClipboardPanelState.dateFilters, id: \.code) { filter in
                Button { state.recentDays = filter.code } label: {
                    HStack {
                        Text(filter.title)
                        if state.recentDays == filter.code { Image(systemName: "checkmark") }
                    }
                }
            }
        }
    }

    // MARK: - Resizable timeline / automatic compact mode

    /// Stable identity for reordering without an eager array of every clip and its index.
    private struct ShelfPosition: Identifiable {
        let index: Int
        let id: UUID
    }

    private func carouselContent(_ entries: [ClipboardEntry]) -> some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < AOMSize.clipCardRange.lowerBound + ClipboardPanelController.cardChrome
            let cardSide = ClipboardPanelController.cardSide(height: geometry.size.height, compact: compact)
            Group {
                if state.isSearchPending {
                    AOMDelayedProgress { ProgressView().controlSize(.small) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if entries.isEmpty {
                    // The shelf's empty state: ContentUnavailableView's anatomy
                    // (symbol, title, one sentence, at most one action) sized
                    // for a panel that can be shorter than its 40 pt glyph needs.
                    VStack(spacing: AOMSpace.x2) {
                        Image(systemName: emptySymbol)
                            .font(AOMFont.hero.weight(.regular))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(AOMColor.textSecondary)
                            .accessibilityHidden(true)
                        Text(store.isLoading ? "Loading Clipboard…" : emptyTitle)
                            .aomText(AOMFont.headline, AOMColor.text)
                        Text(emptyMessage)
                            .aomText(AOMFont.caption, AOMColor.textGuide)
                            .multilineTextAlignment(.center)
                        // One quiet action per state: fix a broken store, or
                        // resume recording; a merely empty history stays text-only.
                        if let relief = state.searchRelief, !store.isLoading, !needsStorageFirst {
                            Button(relief.title) { state.clear(relief) }
                                .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                        } else if let board = lockedBoard, !needsStorageFirst {
                            Button("Unlock…") { Task { _ = await ClipboardBoardLock.unlock(board, in: store) } }
                                .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                        } else if !store.isLoading && state.board == nil && !isFiltering {
                            if store.storageStatus == .transientFailure {
                                Button("Try Again") { Task { await store.retrySavingNow() } }
                                    .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                            } else if store.storageStatus != .ok {
                                Button("Open Clipboard Settings…") { controller.openSettings() }
                                    .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                            } else if store.paused {
                                Button("Resume") { controller.togglePause() }
                                    .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let positions = entries.indices.lazy.map { ShelfPosition(index: $0, id: entries[$0].id) }
                    let spacing: CGFloat = compact ? AOMSpace.x3 - AOMSpace.x0_5 : AOMSpace.x3 + AOMSpace.x0_5
                    let quickIDs = state.commandHeld ? state.quickPasteIDs(in: store) : []
                    let suggested = Set(state.suggestedIDs)
                    let boards = store.boards
                    let linkCards = preferences.networkPreviews && preferences.linkCards
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: spacing) {
                                ForEach(positions) { item in
                                    let index = item.index
                                    let entry = entries[index]
                                    ClipboardCardView(entry: entry,
                                                      compact: compact, side: cardSide,
                                                      isSelected: state.selected.contains(entry.id),
                                                      quickNumber: quickIDs.firstIndex(of: entry.id).map { $0 + 1 },
                                                      showsQuickNumber: state.commandHeld,
                                                      searchActive: state.searchFieldActive,
                                                      searchQuery: state.query,
                                                      isPreviewing: state.preview?.id == entry.id,
                                                      isSuggested: suggested.contains(entry.id),
                                                      boards: boards,
                                                      linkCards: linkCards,
                                                      store: store, state: state, controller: controller)
                                        .equatable()
                                        .id(entry.id)
                                        .modifier(ClipboardLegacyVisibilityProbe(id: entry.id))
                                }
                            }
                            .padding(.horizontal, Self.shelfInset)
                            .padding(.top, compact ? AOMSpace.x2 : AOMSpace.x3)
                            .padding(.bottom, compact ? AOMSpace.x3 : AOMSpace.x6)
                            .frame(minHeight: geometry.size.height, alignment: .center)
                            .background(NativeScrollChrome(.hidden))
                        }.scrollIndicators(.never)
                        .coordinateSpace(name: "clipboardViewport")
                        .modifier(ClipboardVisibleRangeTracker(
                            ids: state.displayedIDs, pitch: cardSide + spacing, side: cardSide,
                            inset: Self.shelfInset, viewportWidth: geometry.size.width, state: state))
                        .id(state.board?.uuidString ?? "clipboard-history")
                        .onChange(of: state.keyboardScrollTarget) { _, id in
                            guard let id else { return }
                            searchFocused = false
                            proxy.scrollTo(id)
                        }
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            // 9.3 (U8): in the space under the cards, which is there anyway.
            .overlay(alignment: .bottom) {
                if !compact, !entries.isEmpty, !state.isSearchPending {
                    AOMKeyHints(keyHints).padding(.bottom, AOMSpace.x0_5).allowsHitTesting(false)
                }
            }
        }
    }

    private var keyHints: [AOMKeyHint] {
        let plain = KeyboardShortcut(keyCode: 36, modifiers: preferences.plainModifier.flags).displayString
        return [.init(keys: "↩", title: "Paste"), .init(keys: plain, title: "Paste as Plain Text"),
                .init(keys: ClipboardConvertMenu.modifier.symbol + "↩", title: AOMVerb.pasteAs.title),
                .init(keys: "Space", title: AOMVerb.quickLook.title), .init(keys: "⌘C", title: "Copy"), .init(keys: "⌘F", title: "Search")]
    }

    static let shelfInset: CGFloat = 18

    private var isFiltering: Bool { !state.query.isEmpty || hasFilters }
    /// A storage failure is reported before "empty" (audit 2026-10-28 F08).
    private var storageContent: ClipboardEmptyContent {
        ClipboardEmptyContent.resolve(isLoading: store.isLoading, storage: store.storageStatus, paused: store.paused)
    }
    private var needsStorageFirst: Bool {
        store.entries.isEmpty && (store.isLoading || storageContent.isStorageProblem)
    }
    /// 9.3.1: the pinboard on screen when it is locked: ⌘← and ⌘→ come to it
    /// without asking, and it locks itself after a while. It was called empty.
    private var lockedBoard: ClipboardPinboard? {
        guard let id = state.board, !store.isBoardOpen(id) else { return nil }
        return store.boards.first { $0.id == id }
    }
    private var emptySymbol: String {
        if needsStorageFirst { return storageContent.systemImage }
        if isFiltering { return "magnifyingglass" }
        if lockedBoard != nil { return "lock" }
        return state.board == nil ? "clipboard" : "pin"
    }
    private var emptyTitle: String {
        if needsStorageFirst { return storageContent.title }
        if isFiltering { return "Nothing found" }
        if lockedBoard != nil { return "Pinboard is locked" }
        if state.board != nil { return "Pinboard is empty" }
        // Loading and storage problems say so; only a real empty history is "empty".
        if case .empty = storageContent { return "History is empty" }
        return storageContent.title
    }
    private var emptyMessage: String {
        if needsStorageFirst { return storageContent.compactMessage }
        if let relief = state.searchRelief { return relief.explanation }
        if lockedBoard != nil { return "Unlock it with Touch ID or your login password." }
        if state.board != nil { return "Drag items onto this Pinboard, or use Pin in a card's menu." }
        return storageContent.compactMessage
    }

    func symbol(_ kind: ClipboardEntry.Kind) -> String {
        switch kind { case .text: return "text.alignleft"; case .link: return "link"; case .image: return "photo"; case .file: return "doc"; case .color: return "paintpalette" }
    }

}


/// 8.16 (N08): the hold's outline and, once open, what a drop does.
struct ClipboardSpringTabFeedback: ViewModifier {
    @ObservedObject var spring: AOMSpringLoader
    let key: String
    let sentence: String
    var radius: CGFloat = AOMRadius.control

    func body(content: Content) -> some View {
        content.aomSpringFeedback(dwelling: spring.state.dwellingKey == key,
                                  open: spring.state.openKey == key && !spring.state.dropped,
                                  sentence: sentence, radius: radius)
    }
}
