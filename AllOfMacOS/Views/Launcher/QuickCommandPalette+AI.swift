import AOMCore
import AppKit
import SwiftUI

extension QuickCommandPalette {
    // MARK: AI (6.9)

    /// Opens Ask AI (if needed) and sends the question.
    func askAI(_ question: String, quoting: Bool = false) {
        if ai.isRunning {
            if navigation.current != .ai { push(.ai); query = question }
            screens.show("Still answering — ⌘. stops it")
            return
        }
        if navigation.current != .ai { push(.ai) }
        query = ""
        ai.ask(question, quoting: quoting)
    }

    /// Opening the composer is not consent to send a search to a model.
    func draftAI() {
        let draft = query
        push(.ai)
        query = draft
    }

    func nextModel() {
        let ready = AOMAIConfig.pickerModels().filter(\.ready).flatMap { group in
            group.models.map { AOMAIModelRef(provider: group.provider, model: $0.id) }
        }
        guard !ready.isEmpty else { return }
        let index = ready.firstIndex(of: ai.model).map { ($0 + 1) % ready.count } ?? 0
        ai.model = ready[index]
        screens.show("Model: \(ai.model.title)")
    }

    /// ⌘J: an agent continues in Terminal; a model's chat opens in AI Chat.
    func continueChat() {
        if let agent = ai.agent {
            // 9.3.1: the launcher closed all the same when nothing had opened.
            guard ai.continueInTerminal() else {
                screens.show(agent == .dsh ? "Couldn't open DeepSeek Harness" : "Couldn't open it in Terminal")
                return
            }
            if host == .launcher { AOMLauncherController.shared.dismiss(restoringFocus: false) }
        } else if host == .launcher {
            AOMLauncherController.shared.dismiss(restoringFocus: false) { AOMAIChatWindowController.shared.show() }
        } else {
            close()
            AOMAIChatWindowController.shared.show()
        }
    }

    var frontAppForAI: NSRunningApplication? {
        host == .launcher ? AOMLauncherController.shared.frontApp : PaletteSession.previousApp()
    }

    private func runAICommand(_ command: PaletteAICommand) {
        let front = frontAppForAI
        Task { @MainActor in
            let selection = command.needsSelection ? await PaletteAICommand.selectedText(in: front) : nil
            // A selection-only command has no reason to read the clipboard.
            let clipboard = command.template.contains("{clipboard}") ? NSPasteboard.general.string(forType: .string) : nil
            guard let prompt = PaletteAICommand.fill(command.template, selection: selection, clipboard: clipboard) else {
                screens.show(command.needsSelection ? "Select some text in \(front?.localizedName ?? "an app") first" : "The clipboard has no text")
                if navigation.current != .ai { push(.ai) }
                return
            }
            askAI(prompt, quoting: true)
        }
    }

    func aiCommandItem(_ command: PaletteAICommand) -> PaletteItem {
        var item = PaletteItem(id: command.id, title: command.title,
                               subtitle: command.needsSelection ? "The text selected in the front app · \(ai.model.title)"
                                                                : "The text on the clipboard · \(ai.model.title)",
                               icon: command.symbol, section: .commands,
                               primary: PaletteAction(title: "Ask", symbol: AOMSymbol.ask, effect: .stay) { runAICommand(command) })
        item.aliases = command.aliases
        item.group = "AI commands"
        return item
    }

    private func pasteAnswer() {
        guard let answer = ai.lastAnswer else { return }
        let target = frontAppForAI
        let write = {
            let board = NSPasteboard.general
            board.clearContents()
            return board.setString(answer, forType: .string)
        }
        guard host == .launcher, let target, AXIsProcessTrusted() else {
            // 9.3.1: in a HUD. The launcher has closed by now, and with it the
            // line that said so.
            GestureHUD.shared.show(title: write() ? "Answer Copied" : "Couldn't Copy the Answer")
            return
        }
        AOMLauncherController.shared.dismiss(restoringFocus: true) {
            guard write() else {
                GestureHUD.shared.show(title: "Couldn't Copy", detail: "The answer wasn't pasted.")
                return
            }
            Self.paste(into: target)
        }
    }

    /// The Ask AI screen: with a conversation, one row carrying its actions
    /// (the transcript is drawn instead of the list); without, the AI
    /// commands, recent chats, the model picker and AI Chat.
    /// 7.3: searching for a module that is off finds a row that turns it on.
    func moduleTurnOnRow(_ module: AOMModuleSwitch) -> PaletteItem {
        var row = PaletteItem(id: "module.on.\(module.rawValue)", title: "Turn On \(module.title)",
                              subtitle: "Off in Settings › Modules · \(module.detail)", icon: module.symbol, section: .commands,
                              primary: PaletteAction(title: "Turn On", symbol: "power", effect: .stay) {
                                  AOMModuleSwitches.shared.set(module, on: true)
                                  screens.show("\(module.title) is on")
                                  sourcesChanged()
                              },
                              secondaries: [PaletteAction(title: "Open Modules Settings", symbol: "gearshape") { AOMSettingsLink.open(.modules) }])
        row.keywords = "\(module.title) \(module.detail) module 모듈 켜기 turn on"
        row.aliases = [module.title.lowercased()]
        return row
    }

    /// 7.3: the conversation's one-line scope bar — records for the next
    /// question, where it goes, Choose Records… (⌘⇧M), and Include Earlier
    /// Turns while turns are held back.
    var aiScopeBar: some View {
        let parsed = AOMAIRecordScope.parse(trimmed, lastFolders: Array(ai.recentFolders.prefix(1)))
        let scope = parsed.scope.union(ai.pendingScope)
        let effective = AOMAIRecordsMode.effective(scope, egress: ai.egress, mode: .current, onDeviceReadsMac: AOMAIRecordsMode.onDeviceReadsMac)
        let reads = effective.isEmpty ? (scope.attachesAnything ? scope.attachments.map(\.title).joined(separator: ", ") : "No records") : effective.summary
        return HStack(spacing: 8) {
            Image(systemName: effective.isEmpty ? "tray" : "tray.full")
                .foregroundStyle(AOMCraftColor.inkSecondary)
                .accessibilityHidden(true)
            Text("Next question: \(reads)")
                .aomText(AOMFont.callout.weight(.medium), AOMCraftColor.ink)
                .lineLimit(1).truncationMode(.middle)
            Text(ai.egress.leavesMac ? "· leaves this Mac" : "· stays on this Mac")
                .aomText(AOMFont.caption, AOMCraftColor.inkSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if ai.heldTurns > 0 {
                Button("Include \(ai.heldTurns) Earlier Turn\(ai.heldTurns == 1 ? "" : "s")") { ai.includeEarlierTurns() }
                    .controlSize(.small)
                    .help("Kept on this Mac since you switched to \(ai.model.provider.title); sends them next")
            }
            Button("Choose Records…") { push(.aiRecords) }
                .controlSize(.small)
                .help("What the next question may read (⌘⇧M)")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Next question reads \(reads)")
    }

    /// 7.3: the rows that say what the next question shares — its records
    /// (typed @ mentions and the Records screen's choices), where it goes,
    /// and earlier turns held back after a switch of provider.
    private func aiScopeRows() -> [PaletteItem] {
        var rows: [PaletteItem] = []
        let parsed = AOMAIRecordScope.parse(trimmed, lastFolders: Array(ai.recentFolders.prefix(1)))
        let scope = parsed.scope.union(ai.pendingScope)
        let egress = ai.egress
        let effective = AOMAIRecordsMode.effective(scope, egress: egress, mode: .current, onDeviceReadsMac: AOMAIRecordsMode.onDeviceReadsMac)
        let reads = effective.isEmpty ? (scope.attachesAnything ? scope.attachments.map(\.title).joined(separator: ", ") + " only" : "No records")
            : "Reads " + effective.summary
        let destination: String
        switch egress {
        case .onDevice: destination = "Stays on this Mac"
        case .loopbackProxy: destination = "Leaves this Mac via the Local Proxy"
        case .external(let host): destination = "Sent to \(host)"
        case .agent(let processor): destination = "\(ai.model.provider.title) reads with its own access, answered by \(processor)"
        }
        var subtitle = effective.isEmpty && !scope.attachesAnything
            ? "\(destination) · type @wiki @mac @files @clip @window @screen, or ↩"
            : destination
        if AOMAIRecordsMode.current == .never, !scope.isEmpty {
            subtitle = "Records are off in Settings › AI & Agents, so nothing is read"
        } else if !effective.isEmpty, !ai.model.provider.takesRecordTools {
            subtitle = ai.model.provider.isAgent ? "\(ai.model.provider.title) reads with its own read-only access instead"
                : "\(ai.model.provider.title) can't read records; only @clip goes with it"
        }
        var records = screenRow("ai.records", reads, subtitle,
                                icon: effective.isEmpty ? "tray" : "tray.full", group: "Next question",
                                primary: PaletteAction(title: "Choose Records…", symbol: "tray.full", effect: .push(.aiRecords)) {},
                                secondaries: [
                                    PaletteAction(title: "Use Last Question's Records", symbol: "arrow.uturn.backward", effect: .stay) { ai.reuseLastScope() },
                                    PaletteAction(title: "Clear Records", symbol: "xmark.circle", effect: .stay) { ai.clearPendingScope() },
                                ])
        records.shortcut = "⌘⇧M"
        rows.append(records)
        if ai.heldTurns > 0 {
            rows.append(screenRow("ai.heldturns", "\(ai.heldTurns) earlier turn\(ai.heldTurns == 1 ? "" : "s") stay on this Mac",
                                  "You switched to \(ai.model.provider.title); they go with the next question only if you include them",
                                  icon: "lock.rectangle.stack", group: "Next question",
                                  primary: PaletteAction(title: "Include Earlier Turns", symbol: "arrow.up.forward", effect: .stay) { ai.includeEarlierTurns() },
                                  secondaries: [PaletteAction(title: "New Chat", symbol: "square.and.pencil", effect: .stay) { ai.newChat() }]))
        }
        return rows
    }

    /// 7.3: the Records screen — ↩ adds or removes a source for the next
    /// question; @mac's three are listed first, the ones that hold other
    /// AIs' chats, shell history, SSH or a folder need a choice of their own.
    func aiRecordItems() -> [PaletteItem] {
        var rows: [PaletteItem] = []
        let pending = ai.pendingScope
        // @mac's three first, then the ones that need a choice of their own.
        let listed = AOMAIRecordSource.allCases.filter { $0 != .files && !$0.isAttachment }
        let ordered = listed.filter { !$0.isSensitive } + listed.filter(\.isSensitive) + AOMAIRecordSource.allCases.filter(\.isAttachment)
        for source in ordered {
            let on = pending.sources.contains(source)
            var row = screenRow("airec.\(source.rawValue)", source.title, "\(source.mention) · \(source.detail)", icon: source.symbol,
                                group: source.isAttachment ? "Attach Once" : source.isSensitive ? "Ask each time" : "@mac",
                                primary: PaletteAction(title: on ? "Remove" : "Add", symbol: on ? "minus.circle" : "plus.circle", effect: .stay) {
                                    ai.toggle(source)
                                }).chosen(on, as: "Added")
            row.keywords = source.mention
            rows.append(row)
        }
        for folder in pending.folders {
            rows.append(screenRow("airec.folder.\(folder)", (folder as NSString).abbreviatingWithTildeInPath, "@files · read-only, this folder and its subfolders",
                                icon: "folder", group: "Folders",
                                primary: PaletteAction(title: "Remove", symbol: "minus.circle", effect: .stay) {
                                    ai.pendingScope.folders.removeAll { $0 == folder }
                                    if ai.pendingScope.folders.isEmpty { ai.pendingScope.sources.remove(.files) }
                                }).chosen(true, as: "Added"))
        }
        for folder in ai.recentFolders.prefix(5) where !pending.folders.contains(folder) {
            rows.append(screenRow("airec.recent.\(folder)", (folder as NSString).abbreviatingWithTildeInPath, "@files · chosen before",
                                  icon: "folder", group: "Folders",
                                  primary: PaletteAction(title: "Add", symbol: "plus.circle", effect: .stay) { ai.addFolder(URL(fileURLWithPath: folder)) }))
        }
        if !ai.lastScope.isEmpty || ai.lastScope.attachesAnything {
            var reuse = screenRow("airec.reuse", "Use the Last Question's Records", ai.lastScope.summary, icon: "arrow.uturn.backward",
                                  group: "Again", primary: PaletteAction(title: "Add", effect: .stay) { ai.reuseLastScope() })
            reuse.shortcut = "⌘⇧M"
            rows.insert(reuse, at: 0)
        }
        rows.append(screenRow("airec.choosefolder", "Choose a Folder…", "@files · only what is inside it may be read", icon: "folder.badge.plus",
                              group: "Folders", primary: PaletteAction(title: "Choose…", effect: .stay) { chooseAIFolder() }))
        if !pending.isEmpty || pending.attachesAnything {
            rows.append(screenRow("airec.clear", "Clear All", "The next question reads nothing", icon: "xmark.circle", group: "Done",
                                  primary: PaletteAction(title: "Clear", effect: .stay) { ai.clearPendingScope() }))
        }
        rows.append(screenRow("airec.done", "Done", pending.summary == "Nothing" ? "Nothing chosen" : "Next question reads \(pending.summary)",
                              icon: "checkmark.circle", group: "Done", primary: PaletteAction(title: "Done", effect: .stay) { pop() }))
        return rows
    }

    private func chooseAIFolder() {
        guard !PresetManager.isUIPreview else { return }
        let panel = AOMFilePicker.open(files: false, folders: true, multiple: false,
                                       message: "Ask AI may read this folder (read-only) for the next question.", prompt: "Allow")
        AOMOverlayActivation.begin(panel) { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { ai.addFolder(url) }
        }
    }

    func aiItems() -> [PaletteItem] {
        if !ai.messages.isEmpty {
            let pasteTitle = frontAppForAI.map { "Paste to \($0.localizedName ?? "App")" } ?? "Copy Answer"
            var secondaries = [
                PaletteAction(title: "Copy Answer", symbol: "doc.on.doc", effect: .stay) {
                    if let answer = ai.lastAnswer { copyToClipboard(answer, announce: "Answer") }
                },
                PaletteAction(title: "Ask Again", symbol: "arrow.clockwise", effect: .stay) { ai.regenerate() },
                ai.agent != nil
                    ? PaletteAction(title: "Continue in Terminal", symbol: "terminal", effect: .stay) { continueChat() }
                    : PaletteAction(title: "Open in AI Chat", symbol: "bubble.left.and.bubble.right", effect: .stay) { continueChat() },
                PaletteAction(title: "Choose Model…", symbol: "cpu", effect: .push(.aiModels)) {},
                // 7.3: the scope and held turns, also from ⌘K during a conversation.
                PaletteAction(title: "Choose Records…", symbol: "tray.full", effect: .push(.aiRecords)) {},
                PaletteAction(title: "New Chat", symbol: "square.and.pencil", effect: .stay) { ai.newChat() },
            ]
            if ai.heldTurns > 0 {
                secondaries.insert(PaletteAction(title: "Include \(ai.heldTurns) Earlier Turn\(ai.heldTurns == 1 ? "" : "s")", symbol: "arrow.up.forward", effect: .stay) {
                    ai.includeEarlierTurns()
                }, at: 0)
            }
            if ai.isRunning {
                secondaries.insert(PaletteAction(title: "Stop", symbol: "stop.circle", effect: .stay) { ai.cancel() }, at: 0)
            }
            // 7.53.6 (Astra 7.53.5 review): a question that ended without an
            // answer offers Ask Again and its question back, never the
            // answer to an earlier one.
            let failed = ai.latestTurnFailed
            if failed {
                secondaries.removeAll { $0.title == "Copy Answer" || $0.title == "Ask Again" }
                if let question = ai.lastQuestion {
                    secondaries.insert(PaletteAction(title: "Edit Question", symbol: "pencil", effect: .stay) {
                        query = question
                    }, at: 0)
                }
            }
            let title = ai.lastAnswer.map { String($0.prefix(80)) }
                ?? (failed ? "No answer to the last question" : "Waiting for the answer…")
            var answer = PaletteItem(id: "ai.answer", title: title,
                                subtitle: ai.model.title, icon: failed ? "exclamationmark.bubble" : AOMSymbol.ask, section: .commands,
                                primary: ai.isRunning
                                    ? PaletteAction(title: "Stop", symbol: "stop.circle", effect: .stay) { ai.cancel() }
                                    : failed
                                    ? PaletteAction(title: "Ask Again", symbol: "arrow.clockwise", effect: .stay) { ai.regenerate() }
                                    : PaletteAction(title: pasteTitle, symbol: "doc.on.clipboard") { pasteAnswer() },
                                secondaries: secondaries, secondaryLimit: .max)
            answer.sendText = ai.isRunning ? nil : ai.lastAnswer
            return [answer] + (ai.isRunning ? [] : aiScopeRows())
        }
        var items: [PaletteItem] = []
        if isSearching {
            let question = trimmed
            var ask = screenRow("ai.ask", "Ask \(ai.model.title)", "“\(question)”", icon: AOMSymbol.ask, group: "Ask",
                                primary: PaletteAction(title: "Ask", symbol: AOMSymbol.ask, effect: .stay) { askAI(question) })
            ask.accessory = "↩"
            items.append(ask)
        }
        items += aiScopeRows()
        items += PaletteAICommand.all.map(aiCommandItem)
        for record in AOMAIChatHistory.shared.records.prefix(4) {
            var row = screenRow("aichat.\(record.id.uuidString)", record.title,
                                [AOMRelativeTime.string(record.date), record.model.flatMap(AOMAIModelRef.init(key:))?.title]
                                    .compactMap { $0 }.aomMetaLine(),
                                icon: "bubble.left.and.text.bubble.right", group: "Recent chats",
                                primary: PaletteAction(title: "Continue Chat", symbol: "arrow.uturn.forward", effect: .stay) {
                                    ai.load(record)
                                })
            row.identity = AOMIdentity(symbol: "bubble.left.and.text.bubble.right", color: AOMColor.accent)
            items.append(row)
        }
        var models = screenRow("ai.models", "Choose Model…", "\(ai.model.title) · \(ai.model.provider.title)", icon: "cpu",
                               group: "AI", primary: PaletteAction(title: "Choose", effect: .push(.aiModels)) {})
        models.shortcut = "⌘P"
        items.append(models)
        var chat = screenRow("ai.chatwindow", "Open AI Chat", "The conversation in a window, with your earlier chats",
                             icon: "bubble.left.and.bubble.right", group: "AI",
                             primary: PaletteAction(title: "Open", effect: .stay) { continueChat() })
        chat.shortcut = "⌘J"
        items.append(chat)
        items.append(screenRow("ai.settings", "AI Settings…", "Keys, local proxy, Ollama, Claude Code and Codex",
                               icon: "gearshape", group: "AI",
                               primary: PaletteAction(title: "Open Settings", effect: .stay) { AOMSettingsLink.open(AOMSettingsLink.aiProviders) }))
        return items
    }

    /// 7.0: every model, ready ones first; ↩ uses it and goes back to Ask AI.
    func aiModelItems() -> [PaletteItem] {
        AOMAIConfig.pickerModels().flatMap { group in
            group.models.map { option -> PaletteItem in
                let ref = AOMAIModelRef(provider: group.provider, model: option.id)
                var row = screenRow("aimodel.\(ref.key)", option.title, option.detail, icon: group.provider.resolvedSymbol,
                                    group: group.ready ? group.provider.title : "\(group.provider.title) — set up in Settings",
                                    primary: group.ready
                                        ? PaletteAction(title: "Use \(option.title)", effect: .stay) { ai.model = ref; pop() }
                                        : PaletteAction(title: "Set Up…", effect: .stay) { AOMSettingsLink.open(AOMSettingsLink.aiProviders) })
                    .chosen(ref == ai.model, as: "In Use")
                row.identity = AOMIdentity(symbol: group.provider.resolvedSymbol, color: group.provider.tint)
                row.keywords = group.provider.title
                return row
            }
        }
    }

    func confirm(_ question: PaletteConfirmation) {
        confirmation = question
        push(.confirm)
    }

    /// The confirmation's two rows: Cancel first (selected), then the action.
    func confirmationItems() -> [PaletteItem] {
        guard let question = confirmation else { return [] }
        var cancel = PaletteItem(id: "confirm.cancel", title: "Cancel", subtitle: "Go back without changing anything",
                                 icon: "arrow.uturn.backward", section: .commands,
                                 primary: PaletteAction(title: "Cancel", effect: .stay) { pop() })
        cancel.group = question.title
        var accept = PaletteItem(id: "confirm.accept", title: question.confirmTitle, subtitle: question.message,
                                 icon: question.symbol, section: .commands,
                                 primary: PaletteAction(title: question.confirmTitle, effect: .stay,
                                                        isDestructive: question.destructive) { acceptConfirmation() })
        accept.group = question.title
        return [cancel, accept]
    }

    private func acceptConfirmation() {
        guard let question = confirmation else { return }
        confirmation = nil
        switch question.after {
        case .pop:
            pop()
            question.run()
        case .close(let restoresFocus):
            guard host == .launcher else { close(); question.run(); return }
            AOMLauncherController.shared.dismiss(restoringFocus: restoresFocus) { question.run() }
        }
    }
}
