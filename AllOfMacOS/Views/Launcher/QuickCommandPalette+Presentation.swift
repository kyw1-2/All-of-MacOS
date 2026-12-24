import AOMCore
import AppKit
import Combine
import SwiftUI

extension QuickCommandPalette {
    // MARK: Body

    // 7.38: the hidden key buttons are a method of their own; inline they
    // made the body take 0.26 s to type-check.
    @ViewBuilder
    private func hiddenKeyButtons(_ selected: PaletteItem?) -> some View {
        // ⌘K inside the palette opens the Actions panel (Raycast).
        if inlineActionEditor == nil {
            Button("Actions") { toggleActions(selected) }
                .keyboardShortcut("k", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
        // 6.9/7.0: Raycast's Quick AI keys on Ask AI.
        if navigation.current == .ai {
            Button("Continue") { continueChat() }
                .keyboardShortcut("j", modifiers: .command).opacity(0).accessibilityHidden(true)
            Button("New Chat") { ai.newChat(); query = "" }
                .keyboardShortcut("n", modifiers: .command).opacity(0).accessibilityHidden(true)
            Button("Ask Again") { ai.regenerate() }
                .keyboardShortcut("r", modifiers: .command).opacity(0).accessibilityHidden(true)
            Button("Stop") { ai.cancel() }
                .keyboardShortcut(".", modifiers: .command).opacity(0).accessibilityHidden(true)
        }
        if inlineActionEditor == nil, navigation.isRoot || navigation.current == .ai {
            Button("Choose Model") { push(.aiModels) }
                .keyboardShortcut("p", modifiers: .command).opacity(0).accessibilityHidden(true)
        }
        // An inline editor owns typing until it's saved or dismissed.
        if inlineActionEditor == nil {
            Button("Settings") { close(); openAOMSettings() }
                .keyboardShortcut(",", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    // 9.0: the body in four parts. As one chain of sixty modifiers it took the
    // compiler 15 s, and every source of rows was a view layer of its own.
    var body: some View {
        // Collapsed, no row is on screen, so none is what Return acts on, and
        // none is made (9.2).
        let items = isCollapsed ? [] : results
        let selected = isCollapsed ? nil : selection(in: items)
        let actions = presentedActions(for: selected)
        let size = host == .launcher ? AOMLauncherController.shared.panelSize
            : CGSize(width: AOMSize.paletteWidth, height: AOMFeatureSize.paletteHeight)
        // 7.36 (§15): the empty launcher is a small window of recent rows;
        // typing opens a ranked list. Its summary is opt-in.
        let height = Self.shownHeight(full: size.height, compact: isCompact, rowHeight: PaletteMetrics.rowHeight, collapsed: isCollapsed)
        let drawn = panel(items: items, selected: selected, actions: actions, size: size, height: height)
        let kept = editing(watching(drawn, selected: selected, actions: actions, height: height), selected: selected)
        return keys(kept, items: items, selected: selected)
            .aomSheet(isPresented: $editingQuicklinks) { PaletteQuicklinksEditor(store: quicklinks) }
            .aomSheet(isPresented: $editingLinkRouter) { PaletteLinkRouterSheet() }
    }

    private func panel(items: [PaletteItem], selected: PaletteItem?, actions: [PaletteAction],
                       size: CGSize, height: CGFloat) -> some View {
        ZStack {
            if host == .window {
                Color.black.opacity(0.18)
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                    .accessibilityHidden(true)
            }
            paletteContents(items: items, selected: selected, header: routeHeader, width: size.width, actions: actions)
                .frame(width: size.width, height: height)
                // 7.0: frosted — glass at the rim, a mostly opaque base under the
                // text, so nothing behind the launcher makes it hard to read.
                .aomLauncherSurface(radius: PaletteMetrics.panelRadius, inWindow: host == .window)
                // Fade and settle by 6 pt; content never scales (7.0 craft rules).
                .offset(y: settle)
                .opacity(appeared ? 1 : 0)
                .frame(width: size.width, height: host == .launcher ? height : size.height, alignment: .top)
                .background(alignment: .topLeading) { hiddenKeyButtons(selected) }
        }
        .background(PaletteNavigationKeys(handle: { event in
            // 7.69 (Ghidra spec #1, as Homerow): a held Return runs a row
            // once, on every screen; only a multi-line editor gets the repeats.
            if Self.blocksRepeatedReturn(code: event.keyCode, isRepeat: event.isARepeat,
                                         multiline: (event.window?.firstResponder as? NSTextView)?.isFieldEditor == false) { return true }
            return handleKey(event, items: items, selected: selected)
        }, flagsChanged: { flags in
            commandFlagsChanged(flags)
        }))
    }

    private var settle: CGFloat { appeared || Self.reducesMotion ? 0 : -6 }

    /// Opening, closing and everything that changes what is listed.
    private func watching(_ content: some View, selected: PaletteItem?, actions: [PaletteAction], height: CGFloat) -> some View {
        content
            .onChange(of: showsActions && actions.isEmpty) { _, invalid in
                if invalid { actionTarget = nil }
            }
            .onChange(of: selected?.previewURL) { _, url in LauncherQuickLook.shared.follow(url) }
            .onChange(of: height, initial: true) { _, height in
                if host == .launcher { AOMLauncherController.shared.fitContent(height) }
            }
            .onChange(of: isCollapsed) { _, collapsed in if !collapsed { readSources() } }
            .onAppear {
                appear()
                // 7.30: the launcher opens many times a day, so it appears at
                // once (HIG Motion: no motion on frequent interactions).
                appeared = true
            }
            .onDisappear {
                LauncherQuickLook.shared.close()
                finishInlineActionEditor(returnFocus: false)
                session.end()
                recentFiles.stop()
                screens.end()
                end72()
                PaletteDiffJob.shared.clear()
            }
            .modifier(PaletteRowWatcher(sources: { rowSources() }, changed: { sourcesChanged($0) }))
            // 7.11: kept while hidden — Kill Process stops reading processes, and
            // reads them again (and refreshes everything) when shown as it was.
            .onReceive(NotificationCenter.default.publisher(for: .aomLauncherVisibility)) { note in
                launcherVisibilityChanged(note)
            }
            // 7.53.6: the search never took the keys after the panel appeared.
            .onReceive(NotificationCenter.default.publisher(for: .aomLauncherTypingNotice)) { note in
                guard host == .launcher, let text = note.userInfo?["text"] as? String else { return }
                screens.show(text)
            }
            .onReceive(brew.toasts.$message.compactMap { $0 }) { text in tell(text, on: isBrewScreen) }
            .onReceive(vpn.toasts.$message.compactMap { $0 }) { text in tell(text, on: navigation.current == .tool(.vpn)) }
    }

    /// What Homebrew or the VPN says, as its screen's line. A view drawn again
    /// may be told the same once more: a line that is there already is left
    /// alone, since showing it draws the view again (9.3.1).
    private func tell(_ text: String, on screen: Bool) {
        if screen, screens.notice != text { screens.show(text) }
    }

    /// Every source of rows; hover and arrow keys reuse the cached list.
    private func rowSources() -> [AnyPublisher<PaletteRowSource, Never>] {
        func object<O: ObservableObject>(_ object: O, _ source: PaletteRowSource = .rows) -> AnyPublisher<PaletteRowSource, Never> {
            object.objectWillChange.map { _ in source }.eraseToAnyPublisher()
        }
        func value<P: Publisher>(_ value: P, _ source: PaletteRowSource = .rows) -> AnyPublisher<PaletteRowSource, Never>
        where P.Failure == Never {
            value.dropFirst().map { _ in source }.eraseToAnyPublisher()
        }
        func note(_ name: Notification.Name, _ source: PaletteRowSource = .rows) -> AnyPublisher<PaletteRowSource, Never> {
            NotificationCenter.default.publisher(for: name).map { _ in source }.eraseToAnyPublisher()
        }
        // 9.3.1: what comes in while the first letters are typed (menus,
        // bookmarks, files, people, events) is looked through with each letter
        // anyway. One after the other, each had the 400 rows that are kept
        // from letter to letter made again.
        let live = [
            object(recentFiles, .live), object(schedule, .live), object(contacts, .live), object(screens, .live), object(data, .live),
            value(session.$menu, .live), value(session.$bookmarks, .live), value(session.$safariAccess, .live),
        ]
        // Read as the launcher opens; Hold Battery Here names the level.
        let battery = HardwareCareModel.shared
        let level = battery.$power.map { $0?.percent }.removeDuplicates()
        let kept = [
            value(session.$target), value(session.$goneFolders), value(data.$scripts),
            value(level), value(battery.$nativeLimit.removeDuplicates()), value(battery.$dischargeTarget.removeDuplicates()),
        ]
        let others: [AnyPublisher<PaletteRowSource, Never>] = [
            object(clipboardStore), object(captureHistory), object(quicklinks),
            object(appState), object(hotkeys), object(aliasStore), object(quickKeys),
            object(KeepAwakeService.shared), object(GlobalHotKeyManager.shared),
            object(brew, .brew), object(brew.log, .brew), object(vpn, .vpn), object(ClipboardPanelController.shared.state, .pasteStack),
            object(PaletteAIChat.shared, .chat),
            PaletteCurrencyRates.shared.$rates.dropFirst().map { _ in PaletteRowSource.rows }.eraseToAnyPublisher(),
            PaletteCurrencyRates.shared.$failed.dropFirst().map { _ in PaletteRowSource.rows }.eraseToAnyPublisher(),
            ClipboardPreferences.shared.$concealSecrets.dropFirst().removeDuplicates().map { _ in PaletteRowSource.rows }.eraseToAnyPublisher(),
            PaletteUninstallFlow.recentDidChange.map { _ in PaletteRowSource.rows }.eraseToAnyPublisher(),
            // 7.37 (F3): installed apps join the rows when a scan lands.
            note(PaletteApplications.didRefresh), note(AOMAIConfig.didChange), note(.NSProcessInfoPowerStateDidChange, .power),
            // 9.2: the rows kept from letter to letter hear of these too.
            note(AOMTimers.didChange), note(FocusSession.didChange), object(SceneStore.shared), object(PaletteFolderFavorites.shared),
            object(TwoFactorVault.shared), object(FilesShelfStore.shared), object(savedSearches)
        ]
        return live + kept + others
    }

    /// A source that only one screen lists refreshes only that screen. They
    /// come together, after the changes have landed.
    private func sourcesChanged(_ sources: Set<PaletteRowSource>) {
        var remakes = sources.contains(.rows)
        var redraws = remakes || sources.contains(.live)
        if sources.contains(.pasteStack) { redraws = redraws || navigation.current == .tool(.pasteStack) }
        if sources.contains(.power), navigation.isRoot || navigation.current == .keepAwake { remakes = true }
        if sources.contains(.brew) { redraws = redraws || isBrewScreen }
        if sources.contains(.vpn) { redraws = redraws || navigation.current == .tool(.vpn) }
        if sources.contains(.chat) {
            // 7.0: only what the AI rows show; tokens are drawn by the transcript.
            let signature = Self.aiSignature(ai)
            if signature != aiSignature { aiSignature = signature; remakes = true }
        }
        if remakes { remakeRows() } else if redraws { generation &+= 1 }
    }

    /// The search, the selection and the Actions panel keep each other honest.
    private func editing(_ content: some View, selected: PaletteItem?) -> some View {
        content
            .onChange(of: actionTarget) { old, new in
                guard old != nil, new == nil else { return }
                finishInlineActionEditor(returnFocus: false)
                actionQuery = ""
                isActionSearchFocused = false
                if navigation.current?.isSearchable != false { isFieldFocused = true }
            }
            .onChange(of: isFieldFocused) { _, focused in
                guard focused, showsActions else { return }
                isFieldFocused = false
                if inlineActionEditor?.kind.isText == true { isAliasFieldFocused = true }
                else if inlineActionEditor == nil { isActionSearchFocused = true }
            }
            .onChange(of: actionQuery) { _, filter in
                guard showsActions else { return }
                let rows = LauncherActionPanel.rows(presentedActions(for: selection(in: results)), query: filter)
                actionIndex = LauncherActionPanel.selectedIndex(actionIndex, rows: rows) ?? -1
            }
            .onChange(of: selected?.id) { _, id in
                // 7.53.3 (Astra): the row under the selection is what ↩ acts on.
                // When it is no longer the one asked about (a refresh reordered
                // the list under an implicit first-row selection, the row left,
                // another was picked), the question is withdrawn.
                if let actionTarget, id != actionTarget.id { self.actionTarget = nil }
                if let armed = screens.killConfirmation.armed, armed != id { screens.cancelForceQuit() }
            }
            .onChange(of: query) { _, _ in queryChanged() }
    }

    private func queryChanged() {
        // 7.53.2: a new search drops a pending Kill Process question.
        screens.cancelForceQuit()
        // 8.11 (UX-01): typing returns the footer to its hint at once.
        screens.clearFeedback()
        // A popped screen gives its selected row back with its query.
        selectedID = pendingSelection
        pendingSelection = nil
        actionTarget = nil
        if navigation.isRoot && !isSearching { rootPreviewVisible = false }
        // A confirmation is answered, not searched.
        if navigation.current?.isSearchable == false, !query.isEmpty { query = "" }
        queryChanged72()
    }

    private func keys(_ content: some View, items: [PaletteItem], selected: PaletteItem?) -> some View {
        content
            .onExitCommand(perform: stepBack)
            .onKeyPress(.upArrow) { arrow(-1, in: items, selected: selected) }
            .onKeyPress(.downArrow) {
                // 9.0-f: ↓ opens a collapsed launcher onto its recent rows.
                if isCollapsed, inlineActionEditor == nil, !hasMarkedText { compactOpened = true; return .handled }
                return arrow(1, in: items, selected: selected)
            }
            .onKeyPress(.return, phases: .down) { press in returnPressed(press, selected: selected) }
    }

    private var hasMarkedText: Bool { (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true }

    private func arrow(_ step: Int, in items: [PaletteItem], selected: PaletteItem?) -> KeyPress.Result {
        guard inlineActionEditor == nil, !hasMarkedText else { return .ignored }
        moveSelection(step, in: items, selected: selected)
        return .handled
    }

    /// Esc goes back one level: the Actions panel, a pending Kill Process
    /// question (7.53.2), the scope, the screen (6.7), the query, the launcher.
    private func stepBack() {
        if showsActions { actionEscape(); return }
        if screens.killConfirmation.armed != nil { screens.cancelForceQuit(); return }
        if navigation.isRoot && !isSearching && searchScope != .all { selectScope(.all); return }
        switch PaletteSearch.escapeOutcome(query: query, depth: navigation.depth) {
        case .pop: pop()
        case .clearQuery: query = ""
        case .close: close()
        }
    }

    private func returnPressed(_ press: KeyPress, selected: PaletteItem?) -> KeyPress.Result {
        // AppKit owns all marked input. Even if it already cleared the
        // mark during this event, never run the ordinary Return path too.
        let window = NSApp.currentEvent?.window ?? NSApp.keyWindow
        if (window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return .ignored }
        if (window as? AOMLauncherPanel)?.composition.deliveringMarkedReturn == true { return .handled }
        if NSApp.currentEvent?.isARepeat == true { return .handled }
        if isCollapsed { compactOpened = true; return .handled }
        let modifiers = press.modifiers.intersection([.command, .shift, .control, .option])
        if inlineActionEditor != nil {
            guard isAliasFieldFocused, modifiers.isEmpty else { return .ignored }
            saveInlineActionEditor()
            return .handled
        }
        // Only a deliberate Return in the composer submits a question.
        // The Actions panel and keyboard-focused controls keep their Return.
        if navigation.current == .ai, !trimmed.isEmpty, !showsActions, !modifiers.contains(.command) {
            guard isFieldFocused, modifiers.isEmpty else { return .ignored }
            askAI(trimmed)
            return .handled
        }
        guard let item = selected else { return .handled }
        guard !showsActions || !presentedActions(for: item).isEmpty else {
            actionTarget = nil
            return .handled
        }
        // The keycaps in the Actions panel keep their meaning while
        // it is open. A missing secondary must never fall back to ↩.
        let action: PaletteAction?
        if modifiers == .command {
            action = item.secondaries.first
        } else if modifiers == .shift {
            action = item.shiftReturnAction
        } else if !modifiers.isEmpty {
            return .ignored
        } else if showsActions {
            chooseAction(at: actionIndex, target: actionTarget)
            return .handled
        } else {
            action = item.primary
        }
        if let action {
            actionTarget = nil
            perform(action, of: item)
        }
        return .handled
    }

    static func blocksRepeatedReturn(code: UInt16, isRepeat: Bool, multiline: Bool) -> Bool {
        isRepeat && !multiline && (code == 36 || code == 76)
    }

    /// Pure: what the AI rows depend on (not the streamed text).
    static func aiSignature(_ chat: PaletteAIChat) -> String {
        "\(chat.messages.count)|\(chat.isRunning)|\(chat.lastAnswer == nil)|\(chat.model.key)|\(chat.chatID)|\(chat.pendingScope.summary)|\(chat.historyStart)|\(chat.recentFolders.count)"
    }

    /// Compute this once per visible list. Rows must not look up the
    /// cached results, or construct a route cache key, to lay themselves out.
    private func showsDetails(width: CGFloat, previewAvailable: Bool) -> Bool {
        host == .launcher && width >= 600
            && (navigation.current == .clipboard || navigation.current == .windowLayouts || showsInfoDetail
                || (rootPreviewVisible && previewAvailable))
    }

    static func supportsRootPreview(width: CGFloat, first: Section?) -> Bool {
        width >= 600 && first != nil && first != .calculator
    }

    /// Actions fit the height already in use. The footer never moves.
    var isCompact: Bool {
        host == .launcher && navigation.isRoot && !isSearching && searchScope == .all
    }

    /// 9.0-f (Raycast's compact mode): the empty launcher is only the search
    /// line and the action bar until the first key or ↓.
    var isCollapsed: Bool {
        isCompact && compactLauncher && !compactOpened
    }

    /// Pure: the launcher's drawn height. Collapsed, the search line and the
    /// action bar; compact, the chips and six and a half rows (the half says
    /// there is more) between them.
    static func shownHeight(full: CGFloat, compact: Bool, rowHeight: CGFloat, collapsed: Bool = false) -> CGFloat {
        let rules: CGFloat = 1
        if collapsed {
            return min(full, (PaletteMetrics.launcherSearchHeight + rules + PaletteMetrics.actionBarHeight).rounded())
        }
        guard compact else { return full }
        let small = PaletteMetrics.launcherSearchHeight + AOMSize.launcherChipRow + rules * 2
            + rowHeight * 6.5 + PaletteMetrics.actionBarHeight
        return min(full, small.rounded())
    }

    private func paletteContents(items: [PaletteItem], selected: PaletteItem?, header: RouteHeader?,
                                 width: CGFloat, actions: [PaletteAction]) -> some View {
        let preview = navigation.isRoot && host == .launcher && isSearching
            && Self.supportsRootPreview(width: width, first: items.first?.section)
        let details = showsDetails(width: width, previewAvailable: preview)
        let inspector = Inspector.resolve(actions: !actions.isEmpty, details: details)
        let listing = LauncherActionPanel.Listing(actions, query: actionQuery)
        return VStack(spacing: 0) {
            // The original field (including its secure variant and AppKit
            // marker) keeps its identity. Never show two competing editors
            // or leave a hidden scope, AI or clear button interactive.
            searchField(count: items.count, width: width, previewAvailable: preview)
                .opacity(showsActions ? 0 : 1)
                .disabled(showsActions)
                .allowsHitTesting(!showsActions)
                .accessibilityHidden(showsActions)
                .overlay {
                    if inspector == .actions, let selected {
                        actionHeading(selected, width: width, matches: listing.rows.count)
                    }
                }
            AOMDivider()
            // 9.0-f: the scope chips sit right under the search line.
            if host == .launcher, navigation.isRoot, !showsActions, !isCollapsed {
                scopeChips(width: width)
                AOMDivider()
            }
            if navigation.current == .ai {
                if ai.messages.isEmpty {
                    AOMAIHomeHeader(chat: ai, frontApp: frontAppForAI?.localizedName)
                    if let notice = screens.notice { noticeLine(notice) }
                } else {
                    if let notice = screens.notice { noticeLine(notice) }
                    aiScopeBar
                }
                AOMDivider()
            } else {
                if navigation.current == .clipboard {
                    clipboardFilterBar(width: width)
                    AOMDivider()
                }
                if let header {
                    routeHeaderView(header, fills: items.isEmpty)
                        .task(id: sendingClip) {
                            // Clear visible content at expiry even without a
                            // key press or store trim. No periodic polling.
                            guard let expires = sendingClip?.intent.expires else { return }
                            let remaining = expires.timeIntervalSinceNow
                            if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
                            if !Task.isCancelled { sourcesChanged() }
                        }
                    if !items.isEmpty { AOMDivider() }
                } else if let notice = screens.notice {
                    noticeLine(notice)
                }
                if case .scriptOutput = navigation.current, let run = data.scriptRun {
                    scriptOutputView(run)
                    AOMDivider()
                }
            }
            if isCollapsed {
                // Nothing moves until the first key (compact mode).
            } else if !items.isEmpty || navigation.current == .ai {
                workbench(items: items, selected: selected, inspector: inspector, width: width, listing: listing)
            } else if header == nil {
                emptyState
            }
            actionBar(selected, listing: listing, width: width)
        }
    }

    /// A single uninterrupted left column keeps its identity and scroll
    /// position as the inspector opens. Actions borrow the preview's place.
    private func workbench(items: [PaletteItem], selected: PaletteItem?, inspector: Inspector,
                           width: CGFloat, listing: LauncherActionPanel.Listing) -> some View {
        let side = inspector.width(in: width)
        return HStack(spacing: 0) {
            if side < width {
                if navigation.current == .ai, !ai.messages.isEmpty {
                    AOMAITranscriptView(chat: ai) { copyToClipboard($0, announce: "Answer") }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    resultList(items, selected: selected, companion: side > 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .disabled(inlineActionEditor != nil)
                }
            }
            if side > 0 {
                if side < width { Divider() }
                if inspector == .actions, let selected {
                    actionPanel(selected, listing: listing)
                        .frame(width: side)
                } else {
                    detailPane(selected)
                        .frame(width: side)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func detailPane(_ item: PaletteItem?) -> some View {
        if navigation.current == .clipboard, let item,
           let id = UUID(uuidString: String(item.id.dropFirst("cliphistory.".count))),
           let entry = clipboardStore.entries.first(where: { $0.id == id }) {
            AOMLauncherClipDetail(entry: entry)
                .id(entry.contentVersion)
        } else if navigation.current == .windowLayouts, let item {
            AOMLauncherWindowDetail(layoutID: item.id, title: item.title, shortcut: item.shortcut)
        } else if let item, let path = item.sendText, item.id.hasPrefix("file.") || item.id.hasPrefix("ruleitem.") {
            LauncherFileDetail(url: URL(fileURLWithPath: path), image: item.image,
                               proposedChange: item.id.hasPrefix("ruleitem.") ? item.subtitle : nil)
                .id(path)
        } else if let item, let info = detailInfo(item) {
            AOMLauncherInfoDetail(info: info)
                .id(item.id)
        } else if navigation.isRoot, let item {
            if !item.isDimmed, item.primary.effect == .push(.windowLayouts) {
                let choices = LauncherLayoutChooser.choices(from: routeItems(.windowLayouts))
                LauncherLayoutChooser(title: item.title, choices: choices) { id in
                    guard !showsActions, navigation.isRoot,
                          (selectedID ?? results.first?.id) == item.id,
                          choices.contains(where: { $0.id == id }) else { return }
                    let hadQuery = !query.isEmpty
                    perform(item.primary, of: item)
                    guard navigation.current == .windowLayouts else { return }
                    if hadQuery { pendingSelection = id } else { selectedID = id }
                }
            } else if let target = Self.rootWindowTarget(item) {
                AOMWindowLayoutMiniPreview(normalizedTarget: target, title: item.title, shortcut: item.shortcut)
            } else {
                AOMLauncherInfoDetail(info: Self.rootSummary(item, kind: sectionTitle(item.section), query: trimmed))
                    .id(item.id)
            }
        } else {
            Color.clear
        }
    }

    /// A kept panel doesn't get another onAppear. Refresh its sources, but
    /// only ask for the keyboard on an actual presentation, never a redraw,
    /// Tab, scope change, IME update or return from an auxiliary window.
    private func launcherVisibilityChanged(_ note: Notification) {
        guard host == .launcher else { return }
        let visible = note.userInfo?["visible"] as? Bool ?? false
        let kept = note.userInfo?["kept"] as? Bool ?? false
        if (!visible || kept) && navigation.current == .killProcess {
            screens.watchProcesses(visible, keepingRows: true)
        }
        holdScreen(visible)
        guard visible else {
            compactOpened = false
            forgetQuickRunHints()
            finishInlineActionEditor(returnFocus: false)
            isFieldFocused = false
            isActionSearchFocused = false
            // 9.2 (re-review 06-27): kept for a while as it was left, but
            // nothing goes on reading for a launcher that nobody sees.
            session.end()
            recentFiles.stop()
            return
        }
        if showsActions { isActionSearchFocused = true }
        if kept {
            sourcesChanged()
            if !isCollapsed { readSources() }
        }
        guard let window = note.object as? AOMLauncherPanel, window.isKeyWindow, window.queryOwnsEditor else { return }
        guard LauncherKeyboardHandoff.canFocusQuery(
            searchable: navigation.current?.isSearchable != false, actions: showsActions,
            editing: (window.firstResponder as? NSTextView)?.hasMarkedText() == true,
            hasSheet: editingQuicklinks || editingLinkRouter || window.attachedSheet != nil || NSApp.modalWindow != nil
        ) else { return }
        isFieldFocused = true
    }

    private func appear() {
        isFieldFocused = true
        // One battery read per launcher open (its rows are found from the root search).
        HardwareCareModel.shared.refreshBattery()
        if let initialRoute, navigation.isRoot { push(initialRoute) }
        if let initialQuery, !initialQuery.isEmpty, navigation.isRoot { query = initialQuery }
        session.begin(frontApp: host == .launcher ? AOMLauncherController.shared.frontApp : nil)
        PaletteApplications.prewarm()
        if !isCollapsed { readSources() }
        appear72()
        if let runItem { runHotkeyItem(runItem) }
        guard PresetManager.isUIPreview else { return }
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.lastIndex(of: "--aom-preview-palette-query"), arguments.indices.contains(index + 1) {
            query = arguments[index + 1]
            rootPreviewVisible = arguments.contains("--aom-preview-palette-detail")
        }
        let now = Date()
        recentFiles.showSamples([
            PaletteFile(url: URL(fileURLWithPath: "/Users/Shared/Report draft.pages"), name: "Report draft.pages",
                        date: now.addingTimeInterval(-1800)),
            PaletteFile(url: URL(fileURLWithPath: "/Users/Shared/Lecture 7.pdf"), name: "Lecture 7.pdf",
                        date: now.addingTimeInterval(-7200)),
        ], download: PaletteFile(url: URL(fileURLWithPath: "/Users/Shared/Downloads/Syllabus.pdf"), name: "Syllabus.pdf",
                                 date: now.addingTimeInterval(-600)),
           screenshot: PaletteFile(url: URL(fileURLWithPath: "/Users/Shared/Screenshot 2026-10-31.png"),
                                   name: "Screenshot 2026-10-31.png", date: now.addingTimeInterval(-300)))
        // 6.7: `--aom-preview-palette-route killApps|uninstallApps|sound|clipboard|
        // windows|keepAwake|system|confirm|review:<app path>` opens a screen.
        if let index = arguments.lastIndex(of: "--aom-preview-palette-route"), arguments.indices.contains(index + 1) {
            let name = arguments[index + 1]
            let filter = arguments.lastIndex(of: "--aom-preview-palette-route-query").flatMap {
                arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                switch name {
                case "confirm":
                    push(.killApps)
                    confirmQuitAll(PaletteKillApps.entries().filter { !$0.isProtected }, keeping: session.target?.name ?? "Finder")
                case "clipDiff":
                    let texts = clipboardStore.visibleEntries().filter { $0.kind == .text }
                    if texts.count >= 2 { push(.clipboardDiff(texts[1].id, texts[0].id)) }
                case let review where review.hasPrefix("review:"):
                    push(.uninstallApps)
                    push(.uninstallReview(URL(fileURLWithPath: String(review.dropFirst("review:".count)))))
                default:
                    if name == "ai", let question = arguments.lastIndex(of: "--aom-preview-ai-question").flatMap({
                        arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }) {
                        askAI(question)
                        return
                    }
                    let routes: [String: PaletteRoute] = ["ai": .ai, "killApps": .killApps, "killProcess": .killProcess, "uninstallApps": .uninstallApps,
                                                          "sound": .soundDevices, "clipboard": .clipboard,
                                                          "windows": .windowLayouts, "keepAwake": .keepAwake, "system": .system]
                    if let route = routes[name] ?? Self.previewRoute72(name) { push(route) }
                }
                if let filter { query = filter }
            }
        }
        if arguments.contains("--aom-preview-quick-run-hints") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showsQuickRunHints = true }
        }
        // 9.0-f: previews of the empty launcher's rows open compact mode.
        if ["--aom-preview-quick-run-hints", "--aom-preview-launcher-favorites", "--aom-preview-launcher-open"]
            .contains(where: { arguments.contains($0) }) { compactOpened = true }
        if let index = arguments.lastIndex(of: "--aom-preview-launcher-scope"), arguments.indices.contains(index + 1),
           let scope = SearchScope(rawValue: arguments[index + 1]) { searchScope = scope }
        if let index = arguments.lastIndex(of: "--aom-preview-clipboard-filter"), arguments.indices.contains(index + 1) {
            clipboardFilter = ClipboardEntry.Kind(rawValue: arguments[index + 1])
        }
        if arguments.contains("--aom-preview-palette-actions") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if !showsActions { toggleActions(selection(in: results)) }
                if let index = arguments.lastIndex(of: "--aom-preview-action-query"), arguments.indices.contains(index + 1) {
                    actionQuery = arguments[index + 1]
                }
                if let index = arguments.lastIndex(of: "--aom-preview-action-editor"), arguments.indices.contains(index + 1),
                   let editor = LauncherActionPanel.Editor(rawValue: arguments[index + 1]),
                   let item = selection(in: results) {
                    beginInlineActionEditor(editor, item: item)
                }
            }
        }
        if arguments.contains("--aom-preview-quicklinks") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { editingQuicklinks = true }
        }
        if arguments.contains("--aom-preview-link-rules") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { editingLinkRouter = true }
        }
        if arguments.contains("--aom-preview-switcher") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                close()
                WindowSwitcherController.shared.showPreviewSample()
            }
        }
        if arguments.contains("--aom-preview-shortcut-sheet") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                close()
                PaletteShortcutSheet.shared.showPreviewSample()
            }
        }
    }

    /// What the rows are found in, besides AOM's own: the front app's menus,
    /// the bookmarks and the recent files.
    private func readSources() {
        session.readSources()
        recentFiles.start()
    }

    func hasAdditionalActions(_ item: PaletteItem?) -> Bool {
        guard let item, !item.isDimmed, navigation.current != .killProcess else { return false }
        if !item.secondaries.isEmpty || (navigation.isRoot && item.hotkeyable) { return true }
        if case .sendTo? = navigation.current { return false }
        return item.canSend
    }

    func toggleActions(_ item: PaletteItem?) {
        if showsActions { actionTarget = nil; return }
        guard let item, hasAdditionalActions(item) else { return }
        actionQuery = ""
        actionIndex = 0
        actionTarget = ActionTarget(item: item, actions: panelActions(item))
        isFieldFocused = false
        isActionSearchFocused = true
    }

    func moveSelection(_ offset: Int, in items: [PaletteItem], selected: PaletteItem?) {
        if showsActions {
            let actions = presentedActions(for: selected)
            guard !actions.isEmpty else { actionTarget = nil; return }
            actionIndex = LauncherActionPanel.move(actionIndex, by: offset,
                                                   rows: LauncherActionPanel.rows(actions, query: actionQuery)) ?? -1
            return
        }
        guard !items.isEmpty else { return }
        // A failure stays until the next key, this one too (9.3.1).
        if screens.feedback?.kind == .failure { screens.clearFeedback() }
        let current = items.firstIndex { $0.id == selected?.id } ?? 0
        selectedID = items[min(items.count - 1, max(0, current + offset))].id
    }

    // MARK: Screen header

    /// What a screen says above its rows: the question, the progress, the result.
    struct RouteHeader {
        var symbol: String
        var tint: Color
        var title: String
        var detail: String
        var busy = false
        var image: NSImage?
    }

    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private var routeHeader: RouteHeader? {
        switch navigation.current {
        case .confirm?:
            guard let question = confirmation else { return nil }
            return RouteHeader(symbol: question.symbol, tint: question.destructive ? AOMColor.danger : AOMColor.warning,
                               title: question.title, detail: question.message)
        case .uninstallReview?:
            guard let flow = screens.uninstall else { return nil }
            let icon = AOMIconCache.file(flow.app.path)
            switch flow.phase {
            case .checking:
                return RouteHeader(symbol: "magnifyingglass", tint: AOMModule.systemTools.hue, title: "Checking \(flow.name)…",
                                   detail: "Whether it may be removed and whether a copy is open.", busy: true, image: icon)
            case .needsQuit(let name):
                return RouteHeader(symbol: "xmark.circle", tint: AOMColor.warning, title: "Quit \(name) First?",
                                   detail: "\(name) is open. AOM asks it to quit the normal way (it can still ask to save), then lists what would move to the Trash. Nothing moves until you confirm.",
                                   image: icon)
            case .quitting(let name):
                return RouteHeader(symbol: "hourglass", tint: AOMColor.warning, title: "Waiting for \(name) to Quit…",
                                   detail: "If it asks about unsaved work, answer it in \(name). Nothing is moved meanwhile.", busy: true, image: icon)
            case .scanning:
                return RouteHeader(symbol: "magnifyingglass", tint: AOMModule.systemTools.hue, title: "Looking for \(flow.name)'s Leftovers…",
                                   detail: "~/Library: Application Support, Caches, Preferences, Containers, Saved State, Logs …", busy: true, image: icon)
            case .review:
                let count = flow.chosen.count
                let unread = flow.unreadable.isEmpty ? ""
                    : " Not checked (no access): \(flow.unreadable.joined(separator: ", "))."
                return RouteHeader(symbol: "trash", tint: AOMColor.danger, title: "Uninstall \(flow.name)",
                                   detail: (count == 0
                                       ? "Nothing selected. Return on a file selects it."
                                       : "\(count) of \(flow.candidates.count) selected, \(SystemStatus.size(flow.selectedSize)). Return on a file changes its selection; ⌘↩ opens the final confirmation. Name-only matches start unselected.")
                                       + unread,
                                   image: icon)
            case .moving:
                return RouteHeader(symbol: "trash", tint: AOMColor.danger, title: "Moving to the Trash…",
                                   detail: "\(flow.chosen.count) item\(flow.chosen.count == 1 ? "" : "s").", busy: true, image: icon)
            case .done(let outcome):
                return RouteHeader(symbol: outcome.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                   tint: outcome.failures.isEmpty ? AOMColor.success : AOMColor.warning,
                                   title: PaletteUninstallFlow.title(for: outcome, app: flow.app, name: flow.name),
                                   detail: outcome.summary + ".", image: icon)
            case .failed(let title, let detail):
                return RouteHeader(symbol: "exclamationmark.triangle.fill", tint: AOMColor.warning, title: title, detail: detail, image: icon)
            }
        case .browserTabs? where screens.browserTabs == nil:
            return RouteHeader(symbol: "square.on.square", tint: AOMBrand.graphite, title: "Reading Open Tabs…",
                               detail: "Each running browser is asked once; the first time, macOS asks to let AOM control it.", busy: true)
        case .browserTabs? where screens.browserTabs?.tabs.isEmpty == true && screens.browserTabs?.problems.isEmpty == true:
            return RouteHeader(symbol: "square.on.square", tint: AOMBrand.graphite, title: "No Open Tabs",
                               detail: "Safari, Chrome, Arc, Edge, Brave or Vivaldi, when one is running with a window open.")
        case .menuBarItems? where screens.menuBarItems == nil:
            return RouteHeader(symbol: "menubar.rectangle", tint: AOMBrand.graphite, title: "Reading the Menu Bar…",
                               detail: "Every app's menu bar icon, including those the notch hides.", busy: true)
        case .menuBarItems? where screens.menuBarItems?.isEmpty == true:
            return RouteHeader(symbol: "hand.raised", tint: AOMColor.warning, title: "No Menu Bar Items Found",
                               detail: AXIsProcessTrusted() ? "No app answered through Accessibility." : "Allow Accessibility for All of MacOS in System Settings › Privacy & Security to read other apps' menu bar items.")
        case .soundDevices? where screens.sound == nil:
            return RouteHeader(symbol: "hifispeaker.2", tint: AOMModule.audio.hue, title: "Reading Sound Devices…",
                               detail: "Outputs, inputs and the current volume.", busy: true)
        default:
            return routeHeader72
        }
    }

    private func routeHeaderView(_ header: RouteHeader, fills: Bool) -> some View {
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            // 7.46: no coloured tile in the content. An app's own icon stays;
            // otherwise the symbol is drawn in its hue, without a plate.
            ZStack(alignment: .bottomTrailing) {
                if let image = header.image {
                    Image(nsImage: image).resizable().interpolation(.high).frame(width: 40, height: 40)
                    Image(systemName: header.symbol)
                        .aomText(AOMFont.badge.weight(.bold), .white)
                        .frame(width: 18, height: 18)
                        .background(header.tint, in: Circle())
                        .offset(x: 4, y: 4)
                } else {
                    Image(systemName: header.symbol)
                        .aomText(AOMFont.pageTitle, header.tint)
                        .frame(width: 40, height: 40, alignment: .topLeading)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(spacing: AOMSpace.x2) {
                    Text(header.title).font(AOMFont.headline).foregroundStyle(AOMCraftColor.ink)
                    if header.busy { ProgressView().controlSize(.small) }
                }
                Text(header.detail)
                    .font(AOMFont.callout).foregroundStyle(AOMCraftColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let notice = screens.notice {
                    Text(notice).font(AOMFont.caption.weight(.medium)).foregroundStyle(AOMColor.accent)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AOMSpace.x4)
        .padding(.vertical, AOMSpace.x3)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    /// The result of an action that kept the screen ("Asked Safari to quit").
    private func noticeLine(_ text: String) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: "info.circle").foregroundStyle(AOMColor.accent).accessibilityHidden(true)
            Text(text).font(AOMFont.caption.weight(.medium)).foregroundStyle(AOMCraftColor.ink).lineLimit(1).help(text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AOMSpace.x4)
        .frame(height: 28)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// What a change of the launcher's rows came from: most refresh any list, some
/// only the screen that shows them. `live`: rows made with each letter, so the
/// ones kept from letter to letter stay (9.3.1).
enum PaletteRowSource { case rows, live, pasteStack, power, brew, vpn, chat }

/// The launcher's own models, made once for each launcher. It publishes
/// nothing: their changes come through `PaletteRowWatcher`.
@MainActor
final class PaletteModels: ObservableObject {
    let session = PaletteSession()
    let recentFiles = PaletteRecentFiles()
    let screens = PaletteRouteModels()
    /// 7.2: what the new screens load (files, folders, network, rules, scripts).
    let data = PaletteLauncherData()
}

/// All the sources as one subscription, made once for the launcher's life.
struct PaletteRowWatcher: ViewModifier {
    @StateObject private var signal: PaletteRowSignal
    let changed: (Set<PaletteRowSource>) -> Void

    init(sources: @escaping () -> [AnyPublisher<PaletteRowSource, Never>], changed: @escaping (Set<PaletteRowSource>) -> Void) {
        _signal = StateObject(wrappedValue: PaletteRowSignal(sources()))
        self.changed = changed
    }

    func body(content: Content) -> some View { content.onReceive(signal.changes, perform: changed) }
}

/// What changed, once per turn of the main loop, and not at all while the
/// launcher is hidden: what it missed comes when it is shown again.
@MainActor
final class PaletteRowSignal: ObservableObject {
    let changes = PassthroughSubject<Set<PaletteRowSource>, Never>()
    private var waiting: Set<PaletteRowSource> = []
    private var scheduled = false
    private var visible = true
    private var subscriptions: [AnyCancellable] = []

    init(_ sources: [AnyPublisher<PaletteRowSource, Never>],
         visibility: AnyPublisher<Bool, Never> = NotificationCenter.default.publisher(for: .aomLauncherVisibility)
            .map { $0.userInfo?["visible"] as? Bool ?? false }.eraseToAnyPublisher()) {
        subscriptions = [
            Publishers.MergeMany(sources).sink { [weak self] source in
                if Thread.isMainThread { MainActor.assumeIsolated { self?.note(source) } }
                else { DispatchQueue.main.async { self?.note(source) } }
            },
            visibility.sink { [weak self] visible in MainActor.assumeIsolated { self?.show(visible) } },
        ]
    }

    private func note(_ source: PaletteRowSource) {
        waiting.insert(source)
        schedule()
    }

    private func show(_ now: Bool) {
        visible = now
        schedule()
    }

    /// After the change lands (objectWillChange fires before it).
    private func schedule() {
        guard visible, !scheduled, !waiting.isEmpty else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            scheduled = false
            guard visible, !waiting.isEmpty else { return }
            let changed = waiting
            waiting = []
            changes.send(changed)
        }
    }
}
