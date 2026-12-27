import AOMCore
import AppKit
import SwiftUI

// AOM 7.2: the launcher's new screens and keys.
//
// Codex's 7.2 patch (2026-11-21, ~/Documents/Codex/2026-11-21/new-chat-2)
// opened Homebrew, Network Info, VPN, Spotlight and the folder-rule preview
// inside the launcher by embedding their System Tools sheets: segmented
// pickers, Back buttons and lists the keyboard couldn't reach (its own UI
// check failed on Esc, Services and Network Info). Here each is a screen of
// launcher rows — ↑↓, ↩, ⌘K, esc, the same footer — and the Oracle report
// 05 (DeepSeek, 2026-11-21) adds emoji, recent searches, clipboard filters,
// ⌘1…⌘9, row density, command hotkeys, snippets, script commands, Send To,
// calendar and contacts, and file browsing. What was adopted or not and why:
// docs/design-7.2-launcher.md.

extension QuickCommandPalette {
    // MARK: Keys

    /// A plain Tab in the ready root search opens a draft, never a model
    /// request: what is typed comes along, and an empty search opens an empty
    /// draft (7.53.2, Raycast's Quick AI; Astra's review). Only Return sends.
    /// Modified Tab, composition, Actions and native keyboard navigation keep
    /// their usual focus chain.
    enum RootTabAction: Equatable {
        case focus, draft, consumeRepeat
    }

    static func rootTabAction(query: String, atRoot: Bool, fieldFocused: Bool, actionsVisible: Bool,
                              nativeNavigation: Bool, modifiers: NSEvent.ModifierFlags,
                              composing: Bool, isRepeat: Bool) -> RootTabAction {
        guard atRoot, fieldFocused, !actionsVisible, !nativeNavigation, !composing,
              modifiers.intersection([.shift, .command, .control, .option, .function]).isEmpty
        else { return .focus }
        return isRepeat ? .consumeRepeat : .draft
    }

    /// Share eligibility with the visible keycap. PaletteNavigationKeys also
    /// passes marked text through before any local shortcut is dispatched.
    func rootTabAction(for event: NSEvent? = nil) -> RootTabAction {
        let nativeNavigation = NSApp.isFullKeyboardAccessEnabled
            || NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled
        return Self.rootTabAction(query: query, atRoot: navigation.isRoot, fieldFocused: isFieldFocused,
                                  actionsVisible: showsActions, nativeNavigation: nativeNavigation,
                                  modifiers: event?.modifierFlags ?? [],
                                  composing: ((event?.window ?? NSApp.keyWindow)?.firstResponder as? NSTextView)?.hasMarkedText() == true,
                                  isRepeat: event?.isARepeat == true)
    }

    /// The launcher's own keys (PaletteNavigationKeys); true when used.
    func handleKey(_ event: NSEvent, items: [PaletteItem], selected: PaletteItem?) -> Bool {
        let mods = event.modifierFlags.intersection([.shift, .command, .control, .option, .function])
        if inlineActionEditor?.kind == .hotkey { return handleInlineHotkey(event) }
        if inlineActionEditor?.kind.isText == true {
            if event.keyCode == 53, mods.isEmpty, !event.isARepeat { finishInlineActionEditor(); return true }
            return false
        }
        // 8.15 (E17): ⌘Y, or Space from the list, opens Quick Look on the
        // row's file; Space or Escape closes it before anything else.
        if let look = LauncherQuickLook.key(code: event.keyCode, command: mods == .command,
                                            otherModifiers: !mods.subtracting(.command).isEmpty,
                                            fieldFocused: isFieldFocused, showing: LauncherQuickLook.shared.isShowing,
                                            hasPreview: selected?.previewURL != nil), !showsActions {
            if !event.isARepeat {
                if look == .close { LauncherQuickLook.shared.close() } else { LauncherQuickLook.shared.toggle(selected?.previewURL) }
            }
            return true
        }
        if navigation.current == .tool(.pasteStack) {
            let editor = event.window?.firstResponder as? NSTextView
            let editingText = editor.map { !isFieldFocused || !$0.string.isEmpty } ?? false
            if let key = ClipboardStackKey.action(code: event.keyCode, modifiers: mods, query: query,
                                                  actionsOpen: showsActions, composing: editor?.hasMarkedText() == true,
                                                  editorCanUndo: editor?.undoManager?.canUndo == true, editingText: editingText) {
                let state = ClipboardPanelController.shared.state
                if key == .putBack {
                    guard let receipt = state.stackReceipt, receipt.available(in: clipboardStore.entries) else { return false }
                    if !event.isARepeat { state.putBack(receipt, in: clipboardStore.entries) }
                } else {
                    let order = state.stackOrder
                    guard let selected, let row = order.rows(in: clipboardStore.entries).first(where: {
                        $0.paletteID == selected.id
                    }) else { return false }
                    if !event.isARepeat { moveStackRow(key == .up ? .up : .down, position: row.position, order: order) }
                }
                return true
            }
        }
        if event.keyCode == 48, navigation.isRoot, !showsActions,
           mods == .control || mods == [.control, .shift] {
            guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
            if !event.isARepeat { selectScope(searchScope.next(backward: mods.contains(.shift))) }
            return true
        }
        // 7.11: ⌘[ goes back a screen even though the search field has the
        // cursor — the Back gesture (and mouse button) sends ⌘[ (user report).
        if event.keyCode == 33, mods == .command, navigation.current != .hotkeyFinder, navigation.depth > 0 {
            if !event.isARepeat {
                if showsActions { actionEscape() }
                // 7.12 (Codex UX-1): in a snippet's questions ⌘[ goes to the previous one first.
                else if case .snippetArguments = navigation.current, snippetFormBack() {}
                else { pop() }
            }
            return true
        }
        // 7.3: Find a Shortcut — any key combination is looked up, nothing is set.
        if navigation.current == .hotkeyFinder {
            if event.keyCode == 53, mods.isEmpty { if !event.isARepeat { pop() }; return true }
            if !event.isARepeat, [54, 55, 56, 58, 59, 60, 61, 62, 63].contains(event.keyCode) == false {
                PaletteHotkeyFinder.shared.shortcut = Self.pressedKeys(event.keyCode, mods)
                sourcesChanged()
            }
            return true
        }
        // Recording a hotkey: the next key is the hotkey, whatever it is.
        if case .hotkey(let itemID, let title) = navigation.current {
            if event.keyCode == 53, mods.isEmpty { if !event.isARepeat { pop() }; return true }
            if !event.isARepeat { recordHotkey(Self.pressedKeys(event.keyCode, mods), itemID: itemID, title: title) }
            return true
        }
        if event.keyCode == 53, mods.isEmpty, !navigation.isRoot || showsActions {
            // 7.53.2: Esc first withdraws a pending Kill Process question; the screen stays.
            if !event.isARepeat {
                if showsActions { actionEscape() }
                else if screens.killConfirmation.armed != nil { screens.cancelForceQuit() }
                else { pop() }
            }
            return true
        }
        if event.keyCode == 48, navigation.isRoot {
            switch rootTabAction(for: event) {
            case .draft: draftAI(); return true
            case .consumeRepeat: return true
            case .focus: return false
            }
        }
        if event.keyCode == 48, !navigation.isRoot, isFieldFocused, !showsActions, mods.isEmpty || mods == .shift,
           // 9.6.2: they go from control to control with it.
           !NSWorkspace.shared.isVoiceOverEnabled, !NSWorkspace.shared.isSwitchControlEnabled {
            guard !event.isARepeat else { return true }
            let backwards = mods == .shift
            if navigation.current == .ai { guard !backwards else { return false }; nextModel(); return true }
            if navigation.current == .clipboard { cycleClipboardFilter(backwards: backwards); return true }
            if case .tool(.brew(let tab, _))? = navigation.current { cycleBrewTab(from: tab, backwards: backwards); return true }
            return false
        }
        // 7.3: ⌘⇧M opens Records for the Next Question (there, it adds the
        // last question's records); ⌘⇧0 clears them.
        if navigation.current == .ai || navigation.current == .aiRecords, mods == [.command, .shift], [46, 29].contains(event.keyCode) {
            guard !event.isARepeat else { return true }
            if event.keyCode == 29 { ai.clearPendingScope(); screens.show("Records cleared") }
            else if navigation.current == .ai { push(.aiRecords) }
            else { ai.reuseLastScope(); screens.show("Records: \(ai.pendingScope.summary)") }
            return true
        }
        // ⌥↩: Send To (LaunchBar's Instant Send).
        if [36, 76].contains(event.keyCode), mods == .option, let selected, selected.canSend {
            guard !showsActions || !presentedActions(for: selected).isEmpty else { actionTarget = nil; return true }
            if !event.isARepeat, let payload = sendPayload(for: selected) {
                actionTarget = nil
                openSendTo(payload, from: selected)
            }
            return true
        }
        // 9.3.1: a row with nothing to send says so. The key went on to the
        // field, which took ⌥↩ as a line break in the search.
        if [36, 76].contains(event.keyCode), mods == .option, navigation.isRoot {
            if !event.isARepeat, !showsActions, let selected { screens.report(.failure, "“\(selected.title)” has no text to send") }
            return true
        }
        // ⌘- and ⌘=: row density.
        if [27, 24].contains(event.keyCode), mods == .command || mods == [.command, .shift] {
            if !event.isARepeat {
                AOMLauncherDensity.step(event.keyCode == 24 ? 1 : -1)
                screens.show("Rows: \(AOMLauncherDensity.current.title)")
                generation &+= 1
            }
            return true
        }
        // 9.0-f (Tahoe Spotlight): ⌘0–⌘5 pick a scope chip from the keyboard.
        if mods == .command, let digit = AOMLauncherScopeKey.digit(keyCode: event.keyCode),
           navigation.isRoot, !showsActions, let scope = SearchScope.forDigit(digit) {
            if !event.isARepeat { selectScope(scope) }
            return true
        }
        // ⌥1…⌥9 (⌘ before 9.0, ⌃ until 9.2, which are macOS's own keys to
        // switch desktops): the row with that number, at once.
        if mods == Self.quickRunModifier, let digit = Self.quickRunDigit(event.keyCode), quickRunAllowed, !showsActions {
            guard !event.isARepeat, items.indices.contains(digit - 1) else { return true }
            let item = items[digit - 1]
            showsQuickRunHints = false
            selectedID = item.id
            perform(item.primary, of: item)
            return true
        }
        // 7.69 (Ghidra spec #1, as menew): ⌃N and ⌃P move like ↓ and ↑.
        if mods == .control, [45, 35].contains(event.keyCode) {
            if let editor = event.window?.firstResponder as? NSTextView,
               !editor.isFieldEditor || (!isFieldFocused && !showsActions) { return false }
            // 9.3.1: like ↓ also where it opens the collapsed launcher.
            if isCollapsed {
                if event.keyCode == 45 { compactOpened = true }
                return true
            }
            moveSelection(event.keyCode == 45 ? 1 : -1, in: items, selected: selected)
            return true
        }
        return false
    }

    /// Pure: the combination as its keys say it. macOS marks the arrows, Home,
    /// End, Page Up and Down, Help and Forward Delete with fn whether it is
    /// held or not; Find a Shortcut looked ⌃⌥← up as "⌃⌥fn←" (9.3.1).
    static func pressedKeys(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags) -> KeyboardShortcut {
        let marked: Set<UInt16> = [114, 115, 116, 117, 119, 121, 123, 124, 125, 126]
        return KeyboardShortcut(keyCode: code, modifiers: marked.contains(code) ? modifiers.subtracting(.function) : modifiers)
    }

    /// Pure: 1…9 for the number row's key codes.
    static func quickRunDigit(_ keyCode: UInt16) -> Int? {
        [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9][keyCode]
    }

    var quickRunAllowed: Bool {
        guard !showsActions else { return false }
        return navigation.current.map(\.allowsQuickRun) ?? true
    }

    static let quickRunModifier: NSEvent.ModifierFlags = .option

    /// Hidden with ⌥ still down (a launcher shortcut with ⌥ does that), the
    /// release goes to another app: the hints came up, or stayed, and the next
    /// opening showed them with no key held (9.3.1).
    func forgetQuickRunHints() {
        commandDownTicket &+= 1
        if showsQuickRunHints { showsQuickRunHints = false }
    }

    /// ⌥ held for 0.35 s shows the ⌥1…⌥9 hints; any other key or release hides them.
    func commandFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        commandDownTicket &+= 1
        let ticket = commandDownTicket
        guard flags.intersection([.command, .option, .control, .shift]) == Self.quickRunModifier, quickRunAllowed else {
            if showsQuickRunHints { showsQuickRunHints = false }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if commandDownTicket == ticket { showsQuickRunHints = true }
        }
    }

    // MARK: Actions every row may add

    /// The Actions panel (⌘K): the row's own actions, then Send To… and the hotkey.
    func panelActions(_ item: PaletteItem) -> [PaletteAction] {
        var actions = item.actions
        if let url = item.previewURL {
            actions.append(PaletteAction(title: "Quick Look", symbol: "eye", effect: .stay) {
                LauncherQuickLook.shared.show(url)
            })
        }
        let inSendTo: Bool = { if case .sendTo? = navigation.current { return true }; return false }()
        if !inSendTo, let payload = sendPayload(for: item) {
            actions.append(PaletteAction(title: "Send To…", symbol: "paperplane", effect: .push(.sendTo(payload)),
                                         panelGroup: .share) {})
        }
        if item.hotkeyable, navigation.isRoot {
            let hotkeyTitle = hotkeys.binding(for: item.id).map { "Change Hotkey (\($0.display))…" } ?? "Set Hotkey…"
            actions.append(PaletteAction(title: hotkeyTitle, symbol: "keyboard", effect: .stay,
                                         panelGroup: .configure, inlineEditor: .hotkey) {})
            if Self.canHaveAlias(item) {
                let title = aliasStore.aliases[item.id].map { "Change Alias (\($0))…" } ?? "Set Alias…"
                actions.append(PaletteAction(title: title, symbol: "textformat", effect: .stay,
                                             panelGroup: .configure, inlineEditor: .alias) {})
                let quick = quickKeys.key(for: item.id).map { "Change Quick Key (\($0))…" } ?? "Set Quick Key…"
                actions.append(PaletteAction(title: quick, symbol: "keyboard.badge.ellipsis", effect: .stay,
                                             panelGroup: .configure, inlineEditor: .quickKey) {})
            }
        }
        actions += favoriteActions(for: item)
        return actions
    }

    func sendPayload(for item: PaletteItem) -> PaletteSendPayload? {
        guard item.canSend else { return nil }
        if let target = item.latestFile, !recentFiles.contains(target) { return nil }
        if let clip = LauncherClipboardSend(item) { return clip.route }
        guard let text = item.sendText else { return nil }
        return PaletteSendPayload(text: text, title: item.title)
    }

    /// Both ⌥↩ and the redesigned Actions panel enter through the same gate.
    func openSendTo(_ payload: PaletteSendPayload, from item: PaletteItem) {
        guard payload == sendPayload(for: item) else { return }
        let ticket = LauncherClipboardSend(item)
        if payload.clipboardEntry != nil {
            guard let ticket, payload == ticket.route, ticket.resolve(in: clipboardStore) != nil else {
                screens.show(LauncherClipboardSend.unavailable)
                return
            }
        }
        sendingClip = ticket
        push(.sendTo(payload))
    }

    func visibleSendPayload(_ route: PaletteSendPayload) -> PaletteSendPayload? {
        guard route.clipboardEntry != nil else { return route }
        guard let sendingClip, sendingClip.route == route else { return nil }
        return sendingClip.resolve(in: clipboardStore)
    }

    /// Root rows that may get a hotkey: commands, screens, apps, Settings
    /// pages, quicklinks, snippets and scripts (not files, menus or text).
    static func canHaveHotkey(_ item: PaletteItem) -> Bool {
        guard item.placement == .ranked, !item.isDimmed else { return false }
        switch item.section {
        case .commands, .navigation, .applications, .quicklinks, .snippets, .scripts: return !item.id.hasPrefix("menu.")
        default: return false
        }
    }

    func withHotkey(_ item: PaletteItem) -> PaletteItem {
        guard Self.canHaveHotkey(item) else { return item }
        var item = item
        item.hotkeyable = true
        if Self.canHaveAlias(item) { item.userAlias = aliasStore.aliases[item.id] }
        if item.shortcut == nil, let binding = hotkeys.binding(for: item.id) { item.shortcut = binding.display }
        return item
    }

    func recordHotkey(_ shortcut: KeyboardShortcut, itemID: String, title: String) {
        hotkeys.resume()
        do {
            let binding = try hotkeys.set(shortcut, for: itemID, title: title, triggers: appState.currentPreset.triggers)
            pop()
            screens.show("“\(title)” · \(binding.display) from any app")
        } catch {
            hotkeys.suspend()
            screens.show("\(shortcut.displayString): \(error.localizedDescription)")
        }
    }

    /// A launcher hotkey's row: the rows that exist without a search first,
    /// then those its title finds. A row that closes the launcher runs
    /// without the panel ever showing; a screen shows it.
    func runHotkeyItem(_ binding: PaletteHotkey) {
        DispatchQueue.main.async {
            if let item = results.first(where: { $0.id == binding.itemID }) { runFromHotkey(item); return }
            query = binding.title
            DispatchQueue.main.async {
                if let item = results.first(where: { $0.id == binding.itemID }) {
                    runFromHotkey(item)
                } else {
                    AOMLauncherController.shared.reveal()
                    screens.show("“\(binding.title)” isn't available right now")
                }
            }
        }
    }

    private func runFromHotkey(_ item: PaletteItem) {
        query = ""
        if item.primary.effect != .close { AOMLauncherController.shared.reveal() }
        perform(item.primary, of: item)
    }

    // MARK: Lifetime

    func enter72(_ route: PaletteRoute) {
        switch route {
        case .tool(.brew(let tab, let term)):
            brew.launcherConfirm = { title, message, button, destructive, proceed in
                confirm(PaletteConfirmation(title: title, message: message, confirmTitle: button,
                                            symbol: destructive ? "trash.fill" : "mug.fill", destructive: destructive, run: proceed))
            }
            if tab == .search, !term.isEmpty { DispatchQueue.main.async { query = term } }
        case .tool(.files(let term)):
            if !term.isEmpty { DispatchQueue.main.async { query = term } }
        case .tool(.network): data.loadNetwork()
        case .tool(.vpn):
            vpn.refreshForTiles()
            vpn.startLive()
        case .folder(let url): data.browse(url)
        case .rulePreview(let id): data.previewRule(id)
        case .scripts: data.loadScripts()
        case .schedule: schedule.load()
        case .contacts: contacts.load()
        case .hotkey: hotkeys.suspend()
        default: break
        }
    }

    func leave72(_ route: PaletteRoute) {
        switch route {
        // 7.3: going back from the form leaves the typed text as it was.
        case .snippetArguments: PaletteSnippetForm.shared.cancel()
        case .tool(.brew):
            let stillBrew = navigation.frames.contains { if case .tool(.brew) = $0.route { return true }; return false }
            if !stillBrew { brew.launcherConfirm = nil }
        case .tool(.vpn): vpn.stopLive()
        case .tool(.files): data.resetFiles()
        case .hotkey: hotkeys.resume()
        default: break
        }
    }

    func end72() {
        data.end()
        contacts.reset()
        brew.launcherConfirm = nil
        holdScreen(false)
    }

    /// What a screen holds or follows only while it is seen (9.3.1). Hidden
    /// for a minute and a half as it was left, Set Hotkey kept every launcher
    /// hotkey off, and VPN went on asking Tailscale. Only what this launcher
    /// itself held is let go: at the end of any launcher, the hotkeys came
    /// back while Settings recorded one, and System Tools' VPN sheet stood still.
    func holdScreen(_ seen: Bool) {
        for frame in navigation.frames {
            switch frame.route {
            case .tool(.vpn): if seen { vpn.startLive() } else { vpn.stopLive() }
            case .hotkey: if seen { hotkeys.suspend() } else { hotkeys.resume() }
            default: break
            }
        }
    }

    /// What follows a "/" at the start, where every name on the disk is known.
    var slashedName: String? {
        navigation.isRoot && query.hasPrefix("/") && AOMExtras.isOn(.fileNames) ? String(query.dropFirst()) : nil
    }

    func queryChanged72() {
        switch navigation.current {
        case .tool(.files)?:
            data.searchFiles(query)
        case .tool(.brew(.search, _))?:
            let term = LauncherTool.packageQuery(trimmed)
            // Opening the screen with a term already searches for it.
            guard term != brew.searchText else { return }
            brew.searchText = term
            guard Homebrew.isValidSearchText(term) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                guard brew.searchText == term, isBrewSearchScreen else { return }
                brew.whenIdle { if brew.searchText == term { brew.search() } }
            }
        case nil:
            // 9.5: "/" and a name, and only files are looked for.
            if let name = slashedName { data.searchFiles(name) } else if data.fileStatus != .idle { data.resetFiles() }
            // People and events join the root search once access was given.
            if searchScope == .all, isSearching, contacts.people == nil, contacts.access == .granted { DispatchQueue.main.async { contacts.load() } }
        default:
            break
        }
    }

    /// Read when the launcher opens: cheap, and only what access allows.
    func appear72() {
        // A script's own hotkey looks for its row right away.
        data.loadScripts(atOnce: runItem?.itemID.hasPrefix("script.") == true)
        if schedule.access == .granted, schedule.loadedAt.map({ Date().timeIntervalSince($0) > 300 }) ?? true { schedule.load() }
    }

    var isBrewScreen: Bool {
        if case .tool(.brew)? = navigation.current { return true }
        return false
    }

    var isBrewSearchScreen: Bool {
        if case .tool(.brew(.search, _))? = navigation.current { return true }
        return false
    }

    // MARK: Text into the app in front

    /// Types `text` into the app that was in front (the launcher has gone
    /// by then); without Accessibility, copies it and says so. Long text is
    /// pasted instead of typed. 9.3.1: then what was on the clipboard comes
    /// back, as after a typed text or a snippet with placeholders; a long one
    /// took its place for good. If the paste can't go out, the text stays for ⌘V.
    func insertIntoFrontApp(_ text: String, announce: String) {
        let target = host == .launcher ? AOMLauncherController.shared.frontApp : PaletteSession.previousApp()
        guard AXIsProcessTrusted(), let target else {
            copyToClipboard(text, announce: announce)
            return
        }
        if text.count > 600 {
            let board = NSPasteboard.general
            let before = PasteboardSnapshot.whole()
            let release: (() -> Void)? = before == nil ? nil : TextActionPasteboard.holdHistory()
            board.clearContents()
            guard board.setString(text, forType: .string) else {
                before?.restore(to: board)
                release?()
                GestureHUD.shared.show(title: "Couldn't Copy", detail: "The text wasn't pasted.")
                return
            }
            let written = board.changeCount
            Self.paste(into: target) { sent in
                guard sent, let before else { release?(); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    if board.changeCount == written { before.restore(to: board) }
                    release?()
                }
            }
        } else {
            guard !target.isTerminated, !AOMLauncherController.shared.isVisible,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else {
                GestureHUD.shared.show(title: "Input Cancelled", detail: "The original app is no longer in front.")
                return
            }
            ActionExecutor.typeReplacementText(text) { typed in
                if !typed { DispatchQueue.main.async { copyToClipboard(text, announce: "Couldn't type it — copied instead") } }
            }
        }
    }

    // MARK: Recent searches (report 05 §3-D)

    func recentQueryItems() -> [PaletteItem] {
        guard !isSearching, navigation.isRoot else { return [] }
        return PaletteRecentQueryStore.shared.value.recent(limit: 4).map { entry in
            PaletteItem(id: "recent.\(entry.text)", title: entry.text, subtitle: AOMRelativeTime.string(entry.date),
                        icon: "clock.arrow.circlepath", section: .recent,
                        primary: PaletteAction(title: "Search Again", symbol: "magnifyingglass", effect: .stay) {
                            query = entry.text
                            isFieldFocused = true
                        },
                        secondaries: [
                            PaletteAction(title: "Remove from Recent Searches", symbol: "xmark", effect: .stay) {
                                PaletteRecentQueryStore.shared.remove(entry.text)
                            },
                            PaletteAction(title: "Clear Recent Searches", symbol: "trash", effect: .stay, isDestructive: true) {
                                PaletteRecentQueryStore.shared.clear()
                            },
                        ])
        }
    }

    // MARK: Emoji (report 05 §3-A)

    /// ":fire" in the root search: the matches first, pinned.
    func emojiRootItems() -> [PaletteItem] {
        guard isSearching, trimmed.hasPrefix(":"), PaletteEmojiIndex.needle(trimmed).count >= 2 else { return [] }
        return PaletteEmojiIndex.matches(trimmed, in: PaletteEmojiIndex.all(), limit: 6).map { emoji in
            var row = emojiRow(emoji, group: nil)
            row.placement = .pinned
            return row
        }
    }

    func emojiItems() -> [PaletteItem] {
        let all = PaletteEmojiIndex.all()
        guard isSearching else {
            let recent = PaletteRecentEmoji.all
            return PaletteEmojiIndex.browsing(recent: recent, in: all).map { emoji in
                emojiRow(emoji, group: recent.contains(emoji.glyph) ? "Recently used" : "Frequently used")
            }
        }
        return PaletteEmojiIndex.matches(trimmed, in: all, limit: 80).map { emojiRow($0, group: nil) }
    }

    func emojiRow(_ emoji: PaletteEmoji, group: String?) -> PaletteItem {
        var row = screenRow("emoji.\(emoji.glyph)", emoji.displayName,
                            [emoji.otherName, emoji.codePoints].compactMap { $0 }.aomMetaLine(), icon: "face.smiling", group: group,
                            section: .emoji,
                            primary: PaletteAction(title: "Type Emoji", symbol: "keyboard") {
                                PaletteRecentEmoji.record(emoji.glyph)
                                insertIntoFrontApp(emoji.glyph, announce: emoji.glyph)
                            },
                            secondaries: [
                                PaletteAction(title: "Copy Emoji", symbol: "doc.on.doc") {
                                    PaletteRecentEmoji.record(emoji.glyph)
                                    copyToClipboard(emoji.glyph, announce: emoji.glyph)
                                },
                                PaletteAction(title: "Copy Code Point", symbol: "number") { copyToClipboard(emoji.codePoints, announce: emoji.codePoints) },
                                PaletteAction(title: "Copy Name", symbol: "textformat") { copyToClipboard(emoji.name, announce: emoji.name) },
                            ])
        row.glyph = emoji.glyph
        row.sendText = emoji.glyph
        return row
    }

    // MARK: Symbols (7.23)

    func symbolItems() -> [PaletteItem] {
        guard isSearching else {
            let (recent, rest) = PaletteSymbols.split(recent: PaletteRecentSymbols.all)
            return recent.map { symbolRow($0, group: "Recently used") } + rest.map { symbolRow($0, group: $0.category.title) }
        }
        return PaletteSymbols.matches(trimmed).map { symbolRow($0, group: nil) }
    }

    func symbolRow(_ symbol: PaletteSymbol, group: String?) -> PaletteItem {
        var row = screenRow("symbol.\(symbol.glyph)", symbol.name, "\(symbol.category.title) · \(symbol.codePoint)",
                            icon: "function", group: group, section: .emoji,
                            primary: PaletteAction(title: "Type Symbol", symbol: "keyboard") {
                                PaletteRecentSymbols.record(symbol.glyph)
                                insertIntoFrontApp(symbol.glyph, announce: symbol.glyph)
                            },
                            secondaries: [
                                PaletteAction(title: "Copy Symbol", symbol: "doc.on.doc") {
                                    PaletteRecentSymbols.record(symbol.glyph)
                                    copyToClipboard(symbol.glyph, announce: symbol.glyph)
                                },
                                PaletteAction(title: "Copy Code Point", symbol: "number") { copyToClipboard(symbol.codePoint, announce: symbol.codePoint) },
                            ])
        row.glyph = symbol.glyph
        row.sendText = symbol.glyph
        return row
    }

    // MARK: Clipboard filters (report 05 §3-E)

    static let clipboardFilters: [ClipboardEntry.Kind?] = [nil] + ClipboardEntry.Kind.allCases.map { $0 }

    func cycleClipboardFilter(backwards: Bool) {
        let filters = Self.clipboardFilters
        let index = filters.firstIndex(of: clipboardFilter) ?? 0
        setClipboardFilter(filters[(index + (backwards ? filters.count - 1 : 1)) % filters.count])
    }

    func setClipboardFilter(_ kind: ClipboardEntry.Kind?) {
        actionTarget = nil
        clipboardFilter = kind
        selectedID = nil
        generation &+= 1
        isFieldFocused = true
    }

    static func filterTitle(_ kind: ClipboardEntry.Kind?) -> String {
        switch kind {
        case nil: return "All"
        case .text?: return "Text"
        case .link?: return "Links"
        case .image?: return "Images"
        case .file?: return "Files"
        case .color?: return "Colors"
        }
    }

    /// Preserve the same filter and Tab behaviour on smaller displays.
    /// Six fixed-width capsules used to squeeze the last actions out.
    func clipboardFilterBar(width: CGFloat) -> some View {
        HStack(spacing: AOMSpace.x1) {
            if width < 600 {
                Menu {
                    ForEach(Self.clipboardFilters.indices, id: \.self) { index in
                        let kind = Self.clipboardFilters[index]
                        Button {
                            setClipboardFilter(kind)
                        } label: {
                            if kind == clipboardFilter {
                                Label(Self.filterTitle(kind), systemImage: "checkmark")
                            } else { Text(Self.filterTitle(kind)) }
                        }
                    }
                } label: {
                    Label(Self.filterTitle(clipboardFilter), systemImage: "line.3.horizontal.decrease.circle")
                }
                .fixedSize()
                .accessibilityLabel("Clipboard filter")
                .accessibilityValue(Self.filterTitle(clipboardFilter))
            } else {
                ForEach(Self.clipboardFilters.indices, id: \.self) { index in
                    let kind = Self.clipboardFilters[index]
                    let on = kind == clipboardFilter
                    Button { setClipboardFilter(kind) } label: {
                        Text(Self.filterTitle(kind))
                            .aomText(AOMFont.callout.weight(on ? .semibold : .regular), on ? AOMCraftColor.ink : AOMColor.textGuide)
                            .padding(.horizontal, AOMSpace.x2)
                            .frame(height: AOMSpace.x6)
                            .background(on ? launcherSelection : .clear,
                                        in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show \(Self.filterTitle(kind))")
                    .accessibilityAddTraits(.aomSelected(on))
                }
            }
            Spacer(minLength: 0)
            Text("⇥ next filter").aomText(AOMFont.caption, AOMColor.textGuide)
        }
        .padding(.horizontal, AOMSpace.x4)
        .frame(height: 36)
    }
}
