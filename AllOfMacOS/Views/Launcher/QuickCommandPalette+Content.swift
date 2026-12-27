import AOMCore
import AppKit
import SwiftUI

extension QuickCommandPalette {
    // MARK: Snippets (report 05 §3-F)

    var snippets: [PaletteSnippets.Snippet] { PaletteSnippets.snippets(in: appState.currentPreset.triggers) }

    /// One of them, without sorting the others.
    func snippet(_ id: UUID) -> PaletteSnippets.Snippet? {
        appState.currentPreset.triggers.first { $0.id == id }.flatMap(PaletteSnippets.Snippet.init)
    }

    func snippetRow(_ snippet: PaletteSnippets.Snippet, group: String?, section: Section = .snippets) -> PaletteItem {
        // 7.3: a snippet with placeholders shows what it would insert now
        // (the snippet test), or what is wrong with it.
        // Its text is read once for both (9.2, re-review 07-12).
        let template = snippet.usesPlaceholders ? SnippetTemplate.parse(snippet.text) : nil
        let preview = template.map { PaletteSnippets.preview($0) } ?? .init(text: snippet.text)
        let fields = (try? template?.get()).map(SnippetTemplate.fields) ?? []
        // 9.5.9: one with a mistake opens where it is fixed; it closed the
        // launcher and typed nothing.
        let primary = preview.problem != nil
            ? PaletteAction(title: "Fix Snippet", symbol: "pencil") { editTrigger(snippet.id) }
            : !fields.isEmpty
            ? PaletteAction(title: "Fill In…", symbol: "keyboard", effect: .stay) {
                PaletteSnippetForm.shared.begin(.init(snippetID: snippet.id, fields: fields))
                push(.snippetArguments(snippet.id))
            }
            : PaletteAction(title: "Type Snippet", symbol: "keyboard") {
                if snippet.usesPlaceholders { insertSnippet(snippet, arguments: [:], erase: 0, targetPID: nil) }
                else { insertIntoFrontApp(snippet.text, announce: snippet.abbreviation) }
            }
        var row = screenRow("snippet.\(snippet.id.uuidString)", snippet.name, preview.line,
                            icon: preview.problem == nil ? "text.badge.plus" : "exclamationmark.triangle", group: group,
                            section: section,
                            primary: primary,
                            secondaries: [
                                PaletteAction(title: "Copy Text", symbol: "doc.on.doc") { copyToClipboard(snippet.text, announce: snippet.abbreviation) },
                                PaletteAction(title: "Edit in Automation", symbol: "pencil") { editTrigger(snippet.id) },
                                PaletteAction(title: "Delete Snippet…", symbol: "trash", effect: .stay, isDestructive: true) { confirmDelete(snippet) },
                            ],
                            accessory: snippet.abbreviation, dimmed: false)
        row.aliases = [snippet.abbreviation]
        row.keywords = snippet.text
        row.sendText = snippet.text
        return row
    }

    /// 7.3: one row per field; ↩ takes the field's text and goes to the
    /// next, the last one inserts the snippet. 7.5 (Codex F02): a choice
    /// lists its options and an optional section Include / Leave Out, the
    /// default first; typing narrows the options.
    func snippetArgumentItems(_ id: UUID) -> [PaletteItem] {
        guard let snippet = snippet(id), let request = PaletteSnippetForm.shared.request,
              request.snippetID == id, let field = request.currentField else {
            // 9.3.1: not dimmed, here and where no option matches: ↩ on a dimmed row does nothing.
            return [screenRow("snippetarg.gone", "This snippet isn't there any more", "Go back with esc", icon: "exclamationmark.triangle",
                              group: nil, primary: PaletteAction(title: "Back", effect: .stay) { pop() })]
        }
        let (number, total) = request.step
        let group = "\(snippet.abbreviation) · \(number) of \(total)"
        /// The row that answers the current field with `value`.
        func answerRow(_ key: String, _ title: String, value: String, icon: String, accessory: String? = nil) -> PaletteItem {
            var after = request
            after.answer(value)
            let isLast = after.isComplete
            let preview = PaletteSnippets.preview(snippet, arguments: after.values).line
            let action = isLast
                ? PaletteAction(title: "Insert", symbol: "keyboard") {
                    _ = PaletteSnippetForm.shared.submit(value)
                    if let done = PaletteSnippetForm.shared.finish() {
                        insertSnippet(snippet, arguments: done.values, erase: done.erase, targetPID: done.targetPID, typed: done.typed)
                    }
                }
                : PaletteAction(title: "Next", symbol: "arrow.right", effect: .stay) {
                    _ = PaletteSnippetForm.shared.submit(value)
                    // 7.12 (UX-1): a question visited before comes back with its draft.
                    query = PaletteSnippetForm.shared.request?.restoredText ?? ""
                    sourcesChanged()
                }
            var row = screenRow("snippetarg.\(request.index).\(key)", title, preview, icon: icon, group: group, primary: action)
            row.accessory = accessory.map { "\($0) · ↩ \(isLast ? "Insert" : "Next")" } ?? (isLast ? "↩ Insert" : "↩ Next")
            return row
        }
        // 7.12 (Codex UX-1): from the second question on, a Previous row (⌘[).
        let previousRow: [PaletteItem] = request.canGoBack ? {
            var row = screenRow("snippetarg.previous", "Previous Question", "Change an earlier answer; what you typed here is kept",
                                icon: "chevron.left", group: group,
                                primary: PaletteAction(title: "Previous", symbol: "chevron.left", effect: .stay) { _ = snippetFormBack() })
            row.accessory = "⌘["
            return [row]
        }() : []
        switch field.kind {
        case .text:
            let value = query
            return [answerRow("text", "\(field.name): \(value.isEmpty ? "…" : value)", value: value, icon: "character.cursor.ibeam")] + previousRow
        case .choice(let options, let defaultIndex):
            let ordered = [defaultIndex] + options.indices.filter { $0 != defaultIndex }
            let typed = query.trimmingCharacters(in: .whitespaces)
            let shown = ordered.filter { typed.isEmpty || options[$0].localizedCaseInsensitiveContains(typed) }
            guard !shown.isEmpty else {
                return [screenRow("snippetarg.none", "No option matches “\(typed)”", "\(field.name) has \(options.map { $0.isEmpty ? "(nothing)" : $0 }.joined(separator: ", "))",
                                  icon: "list.bullet", group: group, primary: PaletteAction(title: "Clear", effect: .stay) { query = ""; sourcesChanged() })]
            }
            return shown.map { index in
                answerRow("option\(index)", "\(field.name): \(options[index].isEmpty ? "(nothing)" : options[index])", value: options[index],
                          icon: "list.bullet", accessory: index == defaultIndex ? "Default" : nil)
            } + previousRow
        case .optional(let defaultOn):
            let include = answerRow("in", "Include “\(field.name)”", value: SnippetField.on, icon: "checkmark.square",
                                    accessory: defaultOn ? "Default" : nil)
            let leave = answerRow("out", "Leave Out “\(field.name)”", value: SnippetField.off, icon: "square",
                                  accessory: defaultOn ? nil : "Default")
            let rows = defaultOn ? [include, leave] : [leave, include]
            // Typing narrows the two rows; yes/no, on/off and 포함/제외 count too, and no match keeps both.
            let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
            guard !typed.isEmpty else { return rows + previousRow }
            let yes = ["y", "yes", "on", "in", "include", "포함", "넣기", "예", "네"].contains { $0.hasPrefix(typed) }
            let no = ["n", "no", "off", "out", "leave", "제외", "빼기", "아니오", "아니요"].contains { $0.hasPrefix(typed) }
            let narrowed = yes != no ? [yes ? include : leave] : rows.filter { $0.title.lowercased().contains(typed) }
            return (narrowed.isEmpty ? rows : narrowed) + previousRow
        }
    }

    /// 7.12 (UX-1): the previous question, its answer back in the field. False on the first.
    @discardableResult
    func snippetFormBack() -> Bool {
        guard PaletteSnippetForm.shared.back(draft: query) else { return false }
        query = PaletteSnippetForm.shared.request?.restoredText ?? ""
        sourcesChanged()
        return true
    }

    /// Renders and inserts a snippet with placeholders. From a typed
    /// abbreviation (`erase` > 0) the abbreviation is erased first, and only
    /// in the app it was typed in.
    func insertSnippet(_ snippet: PaletteSnippets.Snippet, arguments: [String: String], erase: Int, targetPID: pid_t?, typed: String = "") {
        guard case .success(let render) = SnippetTemplate.render(text: snippet.text, syntax: snippet.syntax,
                                                                 context: .init(arguments: arguments)) else {
            // 9.3.1: in a HUD; the launcher that would say it has closed.
            GestureHUD.shared.show(title: "Snippet Not Inserted", detail: "Its text has a mistake. Fix it in Automation.")
            return
        }
        // The launcher has already waited for the app to have the keys (9.5.3).
        let delay = host == .launcher ? 0.03 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let front = NSWorkspace.shared.frontmostApplication
            if let targetPID, front?.processIdentifier != targetPID {
                GestureHUD.shared.show(title: "Snippet Not Inserted", detail: "The app you typed in isn't in front any more; the text is as you left it.")
                return
            }
            // Checked before the abbreviation is erased, so a refusal leaves it as typed.
            if let refusal = SnippetInserter.refusal(for: render) {
                GestureHUD.shared.show(title: "Snippet Not Inserted", detail: refusal)
                return
            }
            guard erase > 0 else { insertRendered(render, into: front); return }
            // Backspaces go out off the main thread; the insert (and any caret
            // position it reads) waits until they have landed.
            DispatchQueue.global(qos: .userInitiated).async {
                TypedStringEngine.shared.erase(erase, in: front)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { insertRendered(render, into: front, typed: typed) }
            }
        }
    }

    /// `typed`: the abbreviation as it was typed, put back when the text
    /// can't go in after it was erased.
    private func insertRendered(_ render: SnippetRender, into front: NSRunningApplication?, typed: String = "") {
        SnippetInserter.insert(render, into: front) { inserted, note in
            if !inserted {
                if !typed.isEmpty { ActionExecutor.typeReplacementText(typed, into: front) }
                let board = NSPasteboard.general
                board.clearContents()
                board.setString(render.text, forType: .string)
                GestureHUD.shared.show(title: "Snippet Copied", detail: (note ?? "Couldn't insert it") + " — press ⌘V.")
            } else if let note {
                GestureHUD.shared.show(title: "Snippet", detail: note)
            }
        }
    }

    /// 9.2 (re-review 07-12, 07-13): the snippets' rows stay from letter to
    /// letter, and the clipboard is read once per copy.
    func snippetItems() -> [PaletteItem] {
        var items = fixedRows("snippets", hotkeys: false) {
            let available = snippets
            let group = "Snippets · \(available.count)"
            return available.map { snippetRow($0, group: group) }
        }
        if let clip = resultsCache.copiedText() {
            items.append(screenRow("snippets.fromClipboard", "New Snippet from Clipboard", String(clip.prefix(80)),
                                   icon: "doc.on.clipboard", group: "New",
                                   primary: PaletteAction(title: "Choose Keyword", effect: .push(.newSnippet(clip))) {}))
        }
        if isSearching {
            let text = trimmed
            items.append(screenRow("snippets.fromQuery", "New Snippet “\(text.prefix(40))”", "Save the text typed above",
                                   icon: "text.badge.plus", group: "New",
                                   primary: PaletteAction(title: "Choose Keyword", effect: .push(.newSnippet(text))) {}))
        }
        return items
    }

    /// 7.3: Find a Shortcut's rows — each use of the key pressed, where it
    /// applies, and the way to change it.
    func hotkeyFinderItems() -> [PaletteItem] {
        guard let shortcut = PaletteHotkeyFinder.shared.shortcut else {
            return [screenRow("hkfind.wait", "Press a key combination", "Such as ⌘⇧M or ⌃⌥←; AOM only looks it up", icon: "keyboard",
                              group: nil, primary: PaletteAction(title: "Waiting", effect: .stay) {}, dimmed: true)]
        }
        let usages = hotkeys.usages(of: shortcut, triggers: appState.currentPreset.triggers, groups: appState.currentPreset.activationGroups)
        let group = "\(shortcut.displayString) · \(usages.isEmpty ? "free" : "\(usages.count) use\(usages.count == 1 ? "" : "s")")"
        guard !usages.isEmpty else {
            return [screenRow("hkfind.free", "Nothing in AOM or Mission Control uses \(shortcut.displayString)", "Other apps may still use it inside their own windows",
                              icon: "checkmark.circle", group: group, primary: PaletteAction(title: "OK", effect: .stay) {})]
        }
        return usages.map { usage in
            let action: PaletteAction
            switch usage.kind {
            case .launcher: action = PaletteAction(title: "Change in Settings", effect: .stay) { AOMSettingsLink.open(AOMSettingsLink.launcherShortcut) }
            case .launcherRow(let itemID, let title): action = PaletteAction(title: "Change Hotkey", effect: .push(.hotkey(itemID: itemID, title: title))) {}
            case .aomShortcut: action = PaletteAction(title: "Open Shortcuts Settings", effect: .stay) { AOMSettingsLink.open(AOMSettingsLink.captureShortcuts) }
            case .automation(let id): action = PaletteAction(title: "Edit Automation", symbol: "pencil") { editTrigger(id) }
            case .macOS:
                action = PaletteAction(title: "Open Keyboard Shortcuts") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
                }
            }
            return screenRow("hkfind.\(usage.id)", usage.title, usage.scope + (usage.isEnabled ? "" : " · turned off"),
                             icon: usage.kind == .macOS ? "apple.logo" : "keyboard", group: group, primary: action, dimmed: !usage.isEnabled)
        }
    }

    /// 7.3: saved folder favorites; one whose folder moved or can't be read
    /// says so and lets the folder be chosen again.
    func folderFavoriteRows() -> [PaletteItem] {
        PaletteFolderFavorites.shared.items.map { favorite in
            guard !session.goneFolders.contains(favorite.path) else {
                return screenRow("favfolder.\(favorite.id.uuidString)", "Folder: \(favorite.name)",
                                 "\((favorite.path as NSString).abbreviatingWithTildeInPath) isn't there any more — ↩ chooses it again",
                                 icon: "folder.badge.questionmark", group: nil,
                                 primary: PaletteAction(title: "Choose Again…", effect: .stay) { relocateFavorite(favorite) },
                                 secondaries: [PaletteAction(title: "Remove Favorite", symbol: "trash", effect: .stay, isDestructive: true) {
                                     PaletteFolderFavorites.shared.remove(favorite.id)
                                 }])
            }
            var row = screenRow("favfolder.\(favorite.id.uuidString)", "Folder: \(favorite.name)",
                                (favorite.path as NSString).abbreviatingWithTildeInPath + (favorite.query.isEmpty ? "" : " · filter “\(favorite.query)”"),
                                icon: "star.square.on.square", group: nil,
                                primary: PaletteAction(title: "Open", effect: .stay) {
                                    push(.folder(favorite.url))
                                    query = favorite.query
                                },
                                secondaries: [PaletteAction(title: "Remove Favorite", symbol: "trash", effect: .stay, isDestructive: true) {
                                    PaletteFolderFavorites.shared.remove(favorite.id)
                                }])
            row.keywords = "folder favorite 폴더 즐겨찾기 " + favorite.path
            return row
        }
    }

    private func relocateFavorite(_ favorite: PaletteFolderFavorite) {
        guard !PresetManager.isUIPreview else { return }
        let panel = AOMFilePicker.open(files: false, folders: true, message: "Where is “\(favorite.name)” now?", prompt: "Use Folder")
        AOMOverlayActivation.begin(panel) { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { PaletteFolderFavorites.shared.relocate(favorite.id, to: url) }
        }
    }

    /// 7.3: Find a Shortcut from the root search.
    func finderRootItems() -> [PaletteItem] {
        var row = screenRow("finder.shortcut", "Find a Shortcut…", "Press a key combination to see what in AOM and macOS uses it",
                            icon: "keyboard.badge.eye", group: nil,
                            primary: PaletteAction(title: "Find", effect: .push(.hotkeyFinder)) {})
        row.aliases = ["shortcut", "hotkey", "단축키", "키 충돌", "conflict"]
        row.keywords = "shortcut hotkey keyboard conflict 단축키 충돌 사용처"
        return [row]
    }

    /// 7.3: scenes in the root search — ↩ runs one, ⌘↩ shows its plan in Window Tiling.
    func sceneRootItems() -> [PaletteItem] {
        SceneStore.shared.scenes.map { scene in
            var row = screenRow("scene.\(scene.id.uuidString)", "Scene: \(scene.name)",
                                ScenePlanner.steps(scene).map(\.title).joined(separator: " → "), icon: "theatermasks", group: nil,
                                primary: PaletteAction(title: "Run Scene", symbol: "play.fill") { SceneRunner.shared.run(scene) },
                                secondaries: [PaletteAction(title: "Edit Scenes…", symbol: "pencil") {
                                    appState.selectedMainTab = .snapping
                                    showAOM()
                                }])
            row.keywords = "scene 씬 작업 모드 workspace " + scene.name
            row.aliases = [scene.name.lowercased()]
            return row
        }
    }

    func snippetRootItems() -> [PaletteItem] {
        snippets.filter(\.isEnabled).map { snippetRow($0, group: nil) }
    }

    /// A snippet made from the clipboard stays literal text (code with braces).
    private func fromClipboard(_ text: String) -> Bool {
        NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) == text
    }

    func newSnippetItems(_ text: String) -> [PaletteItem] {
        let keyword = trimmed
        if keyword.isEmpty {
            return [screenRow("snippet.new.wait", "Type a keyword above", "Such as ;sig, @@mail or :addr", icon: "keyboard",
                              group: nil, primary: PaletteAction(title: "Waiting", effect: .stay) {}, dimmed: true)]
        }
        if let problem = PaletteSnippets.problem(with: keyword, existing: appState.currentPreset.triggers) {
            return [screenRow("snippet.new.problem", problem, "Change the keyword above", icon: "exclamationmark.triangle",
                              group: nil, primary: PaletteAction(title: "Change It", effect: .stay) {}, dimmed: true)]
        }
        return [screenRow("snippet.new.save", "Save Snippet “\(keyword)”", "Typing \(keyword) in any app types the text",
                          icon: "checkmark.circle.fill", group: nil,
                          primary: PaletteAction(title: "Save", symbol: "checkmark", effect: .stay) {
                              appState.addTrigger(PaletteSnippets.trigger(abbreviation: keyword, text: text,
                                                                          placeholders: !text.isEmpty && SnippetTemplate.hasPlaceholders(text) && !fromClipboard(text)))
                              pop()
                              screens.show("Saved — type \(keyword) anywhere to expand it")
                          })]
    }

    private func editTrigger(_ id: UUID) {
        guard let trigger = appState.currentPreset.triggers.first(where: { $0.id == id }) else { return }
        appState.selectedActivationGroupID = trigger.activationGroupID
        appState.selectedTrigger = trigger
        appState.selectedMainTab = .gestures
        showAOM()
    }

    private func confirmDelete(_ snippet: PaletteSnippets.Snippet) {
        confirm(PaletteConfirmation(title: "Delete “\(snippet.abbreviation)”?",
                                    message: "The snippet and its typed-string automation go; typing \(snippet.abbreviation) no longer expands.",
                                    confirmTitle: "Delete Snippet", symbol: "trash.fill") {
            if let trigger = appState.currentPreset.triggers.first(where: { $0.id == snippet.id }) { appState.removeTrigger(trigger) }
            screens.show("Deleted \(snippet.abbreviation)")
        })
    }

    // MARK: Script commands (report 05 §3-H)

    func scriptRow(_ script: PaletteScript, section: Section = .scripts, group: String?) -> PaletteItem {
        let trusted = data.approvedScripts.contains(script.id) && !script.needsConfirmation
        let effect: PaletteAction.Effect = script.argument != nil ? .push(.scriptArgument(script.id))
            : (!trusted || script.mode == .fullOutput) ? .stay : .close
        var row = screenRow(script.id, script.title, script.description ?? script.packageName ?? script.url.lastPathComponent,
                            icon: "terminal", group: group, section: section,
                            primary: PaletteAction(title: script.argument == nil ? "Run Script" : "Run Script…", symbol: "play", effect: effect) {
                                runScript(script, argument: nil)
                            },
                            secondaries: [
                                PaletteAction(title: "Open in TextEdit", symbol: "pencil") {
                                    NSWorkspace.shared.open([script.url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                                            configuration: NSWorkspace.OpenConfiguration())
                                },
                                PaletteAction(title: "Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([script.url]) },
                            ],
                            accessory: script.packageName)
        row.glyph = script.icon
        row.aliases = [script.title.lowercased()]
        return row
    }

    func scriptItems() -> [PaletteItem] {
        var items = data.scripts.map { scriptRow($0, group: "Script commands · \(data.scripts.count)") }
        items.append(screenRow("scripts.folder", "Open Script Commands Folder", (PaletteScripts.folder.path as NSString).abbreviatingWithTildeInPath,
                               icon: "folder", group: "More",
                               primary: PaletteAction(title: "Open") {
                                   try? FileManager.default.createDirectory(at: PaletteScripts.folder, withIntermediateDirectories: true)
                                   NSWorkspace.shared.open(PaletteScripts.folder)
                               }))
        items.append(screenRow("scripts.example", "Create an Example Script", "public-ip.sh, with the metadata a script command needs",
                               icon: "plus.square", group: "More",
                               primary: PaletteAction(title: "Create", effect: .stay) {
                                   do {
                                       let url = try PaletteScripts.createExample()
                                       data.loadScripts(atOnce: true)
                                       NSWorkspace.shared.activateFileViewerSelecting([url])
                                       screens.show("Created \(url.lastPathComponent)")
                                   } catch { screens.show("Couldn't create it: \(error.localizedDescription)") }
                               }))
        items.append(screenRow("scripts.reload", "Reload Scripts", "Read the folder again", icon: "arrow.clockwise", group: "More",
                               primary: PaletteAction(title: "Reload", effect: .stay) { data.loadScripts(atOnce: true); screens.show("\(data.scripts.count) script commands") }))
        return items
    }

    func scriptRootItems() -> [PaletteItem] { data.scripts.map { scriptRow($0, group: nil) } }

    /// 8.7 (from 8.5, Raycast's inline arguments): "<script title or alias> <argument>"
    /// is that run, pinned above the results like a quicklink search, so
    /// one Return runs it; the argument screen stays for a bare name.
    func scriptInlineArgumentItems() -> [PaletteItem] {
        guard isSearching, trimmed.contains(" ") else { return [] }
        let lowered = trimmed.lowercased()
        // 9.6.2: a script that asks for a password takes it on its own screen,
        // where it is hidden. Written here it stood in the row's title.
        for script in data.scripts where script.argument?.secure == false {
            let names = [script.title.lowercased()] + [aliasStore.aliases[script.id]?.lowercased()].compactMap { $0 }
            guard let name = names.first(where: { lowered.hasPrefix($0 + " ") }) else { continue }
            let argument = String(trimmed.dropFirst(name.count)).trimmingCharacters(in: .whitespaces)
            guard !argument.isEmpty else { continue }
            let asks = !data.approvedScripts.contains(script.id) || script.needsConfirmation || script.mode == .fullOutput
            return [PaletteItem(id: "script.run.\(script.id)", title: "Run \(script.title) with “\(argument)”",
                                subtitle: script.argument?.placeholder ?? "Argument", icon: "terminal", section: .scripts,
                                primary: PaletteAction(title: "Run Script", symbol: "play", effect: asks ? .stay : .close) {
                                    runScript(script, argument: argument)
                                },
                                placement: .pinned, accessory: script.packageName)]
        }
        return []
    }

    /// Asks once per script contents, then runs; full output stays in the
    /// launcher, the rest report in a HUD (and keep running after it closes).
    func runScript(_ script: PaletteScript, argument: String?) {
        if script.argument != nil, argument == nil {
            if navigation.current != .scriptArgument(script.id) { push(.scriptArgument(script.id)) }
            return
        }
        // Checked against the file as it is right now, not the cached hash.
        guard PaletteScripts.isTrusted(script, fresh: true), !script.needsConfirmation else {
            // Edited since the launcher looked: it has closed for a script it took for approved.
            if host == .launcher, !AOMLauncherController.shared.isVisible {
                data.loadScripts()
                GestureHUD.shared.show(title: "Script Changed", detail: "Run “\(script.title)” again to allow it.")
                return
            }
            confirm(PaletteConfirmation(title: "Run “\(script.title)”?",
                                        message: "\((script.url.path as NSString).abbreviatingWithTildeInPath) runs as you, with access to your files and the network. AOM asks again if the script changes.",
                                        confirmTitle: "Run Script", symbol: "terminal.fill", destructive: false) {
                data.approve(script)
                execute(script, argument: argument)
            })
            return
        }
        execute(script, argument: argument)
    }

    private func execute(_ script: PaletteScript, argument: String?) {
        if script.mode == .fullOutput {
            AOMLauncherController.shared.reveal()
            if navigation.current != .scriptOutput(script.id) { push(.scriptOutput(script.id)) }
            data.run(script, argument: argument) { _ in }
            return
        }
        PaletteScripts.runInBackground(script, argument: argument)
        if host == .launcher, AOMLauncherController.shared.isVisible {
            AOMLauncherController.shared.dismiss(restoringFocus: true)
        }
    }

    func scriptOutputItems() -> [PaletteItem] {
        guard let run = data.scriptRun else { return [] }
        var items: [PaletteItem] = []
        if run.running {
            items.append(screenRow("script.stop", "Stop", "Cancel the script", icon: "stop.circle", group: nil,
                                   primary: PaletteAction(title: "Stop", effect: .stay, isDestructive: true) { data.cancelScript() }))
        }
        if let output = run.outcome?.output, !output.isEmpty {
            var copy = screenRow("script.copy", "Copy Output", "\(output.split(separator: "\n").count) lines", icon: "doc.on.doc", group: nil,
                                 primary: PaletteAction(title: "Copy", effect: .stay) { copyToClipboard(output, announce: "Output"); screens.show("Copied the output") })
            copy.sendText = output
            items.append(copy)
        }
        if !run.running, let script = data.scripts.first(where: { $0.id == run.scriptID }) {
            // 7.61 (line audit W19): the first run's path — a changed script asks
            // again, and one that takes an argument asks for it.
            items.append(screenRow("script.again", "Run Again", script.title, icon: "arrow.clockwise", group: nil,
                                   primary: PaletteAction(title: "Run", effect: .stay) { runScript(script, argument: nil) }))
        }
        return items
    }

    /// 7.2.2 (audit B11): the field hides what is typed for a password argument.
    var secureEntry: Bool {
        guard case .scriptArgument(let id)? = navigation.current else { return false }
        return data.scripts.first { $0.id == id }?.argument?.secure == true
    }

    func scriptArgumentItems(_ id: String) -> [PaletteItem] {
        guard let script = data.scripts.first(where: { $0.id == id }) else { return [] }
        let argument = trimmed
        let ready = !argument.isEmpty || script.argument?.optional == true
        let effect: PaletteAction.Effect = (data.approvedScripts.contains(script.id) && !script.needsConfirmation && script.mode != .fullOutput) ? .close : .stay
        let secure = script.argument?.secure == true
        let title = argument.isEmpty || secure ? "Run “\(script.title)”" : "Run “\(script.title)” with “\(argument)”"
        let detail = secure && !argument.isEmpty ? "\(script.argument?.placeholder ?? "Password") · \(argument.count) characters, hidden"
            : script.argument?.placeholder ?? "Argument"
        return [screenRow("script.arg.run", title, detail, icon: "play.fill", group: nil,
                          primary: PaletteAction(title: "Run", symbol: "play", effect: ready ? effect : .stay) {
                              if ready { runScript(script, argument: argument) }
                          }, dimmed: !ready)]
    }

    func scriptOutputView(_ run: PaletteLauncherData.ScriptRun) -> some View {
        ScrollViewReader { proxy in
            ScrollView { AOMOverlayScrollers {
                Text(run.outcome?.report ?? (run.running ? "Running…" : "No output"))
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(run.outcome.map { $0.succeeded ? AOMCraftColor.ink : AOMColor.dangerText } ?? AOMCraftColor.inkSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AOMSpace.x3)
                    .id("script.bottom")
            }}
            .frame(maxHeight: 250)
            .onChange(of: run.outcome?.output) { _, _ in proxy.scrollTo("script.bottom", anchor: .bottom) }
        }
    }

    // MARK: Calendar, contacts (report 05 §3-B)

    func eventRow(_ event: PaletteSchedule.Event, group: String?, section: Section = .events, now: Date = Date()) -> PaletteItem {
        let timing = PaletteSchedule.timing(of: event, now: now)
        var secondaries = [PaletteAction(title: "Open in Calendar", symbol: "calendar") { PaletteSchedule.open(event) }]
        if let link = event.meetingLink {
            secondaries.append(PaletteAction(title: "Copy Meeting Link", symbol: "link") { copyToClipboard(link.absoluteString, announce: link.absoluteString) })
        }
        let day = PaletteSchedule.dayTitle(PaletteSchedule.listedDay(event, now: now), now: now)
        let details = "\(event.title) · \(day) \(timing)\(event.location.map { " · \($0)" } ?? "")"
        secondaries.append(PaletteAction(title: "Copy Details", symbol: "doc.on.doc") { copyToClipboard(details, announce: event.title) })
        // 9.3.1: no day stands above a row of the root search, where
        // tomorrow's "10:00–11:30" read as today's.
        let when = group == nil && day != "Today" ? "\(day) \(timing)" : timing
        var row = screenRow("event.\(event.id)", event.title,
                            [when, event.calendar, event.location].compactMap { $0 }.filter { !$0.isEmpty }.aomMetaLine(),
                            icon: event.meetingLink != nil ? "video" : "calendar", group: group, section: section,
                            primary: event.meetingLink.map { link in
                                PaletteAction(title: "Join Meeting", symbol: "video") { NSWorkspace.shared.open(link) }
                            } ?? PaletteAction(title: "Open in Calendar", symbol: "calendar") { PaletteSchedule.open(event) },
                            secondaries: event.meetingLink == nil ? Array(secondaries.dropFirst()) : secondaries,
                            accessory: event.meetingLink != nil ? "Join" : nil)
        row.sendText = details
        return row
    }

    /// The empty launcher: an event under way or starting within the hour
    /// (7.36, §15: only then; My Schedule keeps the whole list).
    func upNextItems(now: Date = Date()) -> [PaletteItem] {
        guard !isSearching, navigation.isRoot, schedule.access == .granted, let events = schedule.events else { return [] }
        return Self.upNext(events, now: now).map { eventRow($0, group: nil, now: now) }
    }

    /// Pure: at most two timed events that are on now or start within
    /// `window`. 9.3.1: also across midnight, where the one at 00:10 was
    /// missing at 23:50; an event over several days shows on its first.
    static func upNext(_ events: [PaletteSchedule.Event], now: Date, window: TimeInterval = 3600,
                       calendar: Calendar = .current) -> [PaletteSchedule.Event] {
        Array(events.filter {
            !$0.isAllDay && $0.end > now && $0.start <= now.addingTimeInterval(window)
                && (calendar.isDate($0.start, inSameDayAs: now) || $0.start > now.addingTimeInterval(-6 * 3600))
        }.prefix(2))
    }

    func eventSearchItems() -> [PaletteItem] {
        guard schedule.access == .granted, let events = schedule.events, trimmed.count >= 2 else { return [] }
        let now = Date()
        return PaletteSchedule.matching(trimmed, in: events, now: now, limit: 3).map { eventRow($0, group: nil, now: now) }
    }

    func scheduleItems() -> [PaletteItem] {
        switch schedule.access {
        case .notDetermined:
            return [screenRow("schedule.allow", "Allow Calendar Access…", "macOS asks once; AOM only reads events",
                              icon: "calendar.badge.checkmark", group: nil,
                              primary: PaletteAction(title: "Allow", effect: .stay) {
                                  Task { @MainActor in
                                      if await schedule.requestAccess() { schedule.load() } else { screens.show("Calendar access wasn't given") }
                                      sourcesChanged()
                                  }
                              })]
        case .denied:
            return [privacyRow("schedule.settings", "Calendars")]
        case .granted:
            let now = Date()
            var rows = (schedule.events ?? []).filter { $0.end > now || $0.isAllDay && Calendar.current.isDate($0.start, inSameDayAs: now) }
                .map { eventRow($0, group: PaletteSchedule.dayTitle(PaletteSchedule.listedDay($0, now: now), now: now), section: .commands, now: now) }
            // 7.3 (7.2.1 audit B17): say when the week holds more than is listed.
            if let listed = schedule.events?.count, schedule.totalCount > listed {
                var more = screenRow("schedule.more", "\(schedule.totalCount - listed) more events this week", "Open Calendar to see them all",
                                     icon: "calendar.badge.plus", group: "More",
                                     primary: PaletteAction(title: "Open Calendar") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app")) })
                more.placement = .fallback
                rows.append(more)
            }
            return rows
        }
    }

    func contactRow(_ person: PaletteContacts.Person, group: String?, section: Section = .contacts) -> PaletteItem {
        var actions: [PaletteAction] = []
        if let email = person.emails.first {
            actions.append(PaletteAction(title: "Copy Email", symbol: "envelope") { copyToClipboard(email, announce: email) })
            actions.append(PaletteAction(title: "Write Email", symbol: "square.and.pencil") {
                if let url = URL(string: "mailto:\(email)") { NSWorkspace.shared.open(url) }
            })
        }
        if let phone = person.phones.first {
            let digits = phone.filter { $0.isNumber || $0 == "+" }
            actions.append(PaletteAction(title: "Copy Phone Number", symbol: "phone") { copyToClipboard(phone, announce: phone) })
            actions.append(PaletteAction(title: "Call", symbol: "phone.arrow.up.right") {
                if let url = URL(string: "tel:\(digits)") { NSWorkspace.shared.open(url) }
            })
            actions.append(PaletteAction(title: "Send Message", symbol: "message") {
                if let url = URL(string: "sms:\(digits)") { NSWorkspace.shared.open(url) }
            })
        }
        actions.append(PaletteAction(title: "Open in Contacts", symbol: "person.crop.circle") { PaletteContacts.open(person) })
        var row = screenRow("contact.\(person.id)", person.name,
                            [person.organization, person.emails.first ?? person.phones.first].compactMap { $0 }.aomMetaLine(),
                            icon: "person.crop.circle.fill", group: group, section: section,
                            primary: actions[0], secondaries: Array(actions.dropFirst()))
        row.sendText = person.emails.first ?? person.phones.first
        return row
    }

    func contactRootItems() -> [PaletteItem] {
        guard trimmed.count >= 2, contacts.access == .granted, let people = contacts.people else { return [] }
        return PaletteContacts.matching(trimmed, in: people, limit: 3).map { contactRow($0, group: nil) }
    }

    func contactItems() -> [PaletteItem] {
        switch contacts.access {
        case .notDetermined:
            return [screenRow("contacts.allow", "Allow Contacts Access…", "macOS asks once; AOM only reads names, addresses and numbers",
                              icon: "person.crop.circle.badge.checkmark", group: nil,
                              primary: PaletteAction(title: "Allow", effect: .stay) {
                                  Task { @MainActor in
                                      if await contacts.requestAccess() { contacts.load() } else { screens.show("Contacts access wasn't given") }
                                      sourcesChanged()
                                  }
                              })]
        case .denied:
            return [privacyRow("contacts.settings", "Contacts")]
        case .granted:
            // 7.3 (7.2.1 audit B18): a failed read says so instead of showing nobody.
            if let error = contacts.lastError {
                return [screenRow("contacts.error", "Couldn't Read Contacts", error, icon: "exclamationmark.triangle", group: nil,
                                  primary: PaletteAction(title: "Try Again", effect: .stay) { contacts.reset(); contacts.load() })]
            }
            guard let people = contacts.people else {
                return [screenRow("contacts.loading", "Reading Contacts…", "A large address book takes a moment", icon: "hourglass",
                                  group: nil, primary: PaletteAction(title: "Wait", effect: .stay) {}, dimmed: true)]
            }
            var rows = PaletteContacts.matching(trimmed, in: people, limit: 120).map { contactRow($0, group: nil, section: .commands) }
            if contacts.truncated, !trimmed.isEmpty, rows.isEmpty {
                rows.append(screenRow("contacts.truncated", "Not in the first 5,000 contacts", "Search in Contacts for the rest",
                                      icon: "person.crop.circle.badge.questionmark", group: nil,
                                      primary: PaletteAction(title: "Open Contacts") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Contacts.app")) }))
            }
            return rows
        }
    }

    func privacyRow(_ id: String, _ pane: String) -> PaletteItem {
        screenRow(id, "Turn On \(pane) Access in System Settings…", "Privacy & Security › \(pane) › All of MacOS",
                  icon: "lock.shield", group: nil,
                  primary: PaletteAction(title: "Open Settings") {
                      if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") { NSWorkspace.shared.open(url) }
                  })
    }

    // MARK: Send To (report 05 §3-G)

    func sendToItems(_ route: PaletteSendPayload) -> [PaletteItem] {
        guard let payload = visibleSendPayload(route) else {
            return [screenRow("send.unavailable", "Clip Unavailable", LauncherClipboardSend.unavailable,
                              icon: "lock", group: nil, primary: PaletteAction(title: "Back", effect: .stay) { pop() })]
        }
        let text = payload.text
        let front = frontAppForAI?.localizedName ?? "App"
        var items: [PaletteItem] = [
            screenRow("send.paste", "Type into \(front)", "Where you were before the launcher", icon: "keyboard", group: "Send",
                      primary: PaletteAction(title: "Type") { insertIntoFrontApp(text, announce: payload.title) }),
            screenRow("send.copy", "Copy", "To the clipboard", icon: "doc.on.doc", group: "Send",
                      primary: PaletteAction(title: "Copy") { copyToClipboard(text, announce: payload.title) }),
        ]
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 9.3.1: a link with words after it isn't one; macOS 14 takes the spaces into the address.
        if !trimmedText.contains(where: \.isWhitespace), let url = URL(string: trimmedText),
           let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            items.insert(screenRow("send.open", "Open Link", url.host ?? trimmedText, icon: "safari", group: "Send",
                                   primary: PaletteAction(title: "Open") { NSWorkspace.shared.open(url) }), at: 0)
        } else if trimmedText.hasPrefix("/"), FileManager.default.fileExists(atPath: trimmedText) {
            let url = URL(fileURLWithPath: trimmedText)
            items.insert(screenRow("send.reveal", "Show in Finder", (trimmedText as NSString).abbreviatingWithTildeInPath, icon: "folder",
                                   group: "Send", primary: PaletteAction(title: "Show") { NSWorkspace.shared.activateFileViewerSelecting([url]) }), at: 0)
        }
        if let entry = payload.clipboardEntry {
            items.append(screenRow("send.stack", "Add to Paste Stack", "Paste it later with Paste Next in Stack", icon: "square.stack",
                                   group: "Send", primary: PaletteAction(title: "Add", effect: .stay) {
                                       let state = ClipboardPanelController.shared.state
                                       if !state.stack.contains(entry) { state.stack.append(entry) }
                                       pop(); screens.show("Paste Stack · \(state.stack.count) queued")
                                   }))
        }
        var ask = screenRow("send.ask", "Ask \(ai.model.title)…", "Opens Ask AI with the text; add your question", icon: AOMSymbol.ask,
                            group: "AI", primary: PaletteAction(title: "Ask", effect: .stay) {
                                AOMLauncherController.shared.reveal()
                                replaceScreen(with: .ai); query = text
                            })
        ask.identity = AOMIdentity(symbol: AOMSymbol.ask, color: AOMColor.accent)
        items.append(ask)
        for command in PaletteAICommand.all where command.needsSelection {
            guard let prompt = PaletteAICommand.fill(command.template, selection: text, clipboard: text) else { continue }
            items.append(screenRow("send.ai.\(command.id)", command.title, ai.model.title, icon: command.symbol, group: "AI",
                                   primary: PaletteAction(title: "Ask", symbol: AOMSymbol.ask, effect: .stay) { replaceScreen(with: .ai); askAI(prompt) }))
        }
        for keyword in ["g", "n"] {
            guard let link = quicklinks.links.first(where: { $0.isEnabled && $0.keyword == keyword }),
                  let url = PaletteQuicklinks.url(for: link, query: String(trimmedText.prefix(300))) else { continue }
            items.append(screenRow("send.web.\(keyword)", "Search \(link.name)", url.host ?? "", icon: "magnifyingglass", group: "Search",
                                   primary: PaletteAction(title: "Search") { NSWorkspace.shared.open(url) }))
        }
        items.append(screenRow("send.snippet", "Save as Snippet…", "Choose a keyword that types it", icon: "text.badge.plus", group: "Save",
                               primary: PaletteAction(title: "Choose Keyword", effect: .push(.newSnippet(text))) {}))
        // Codex audit R08: kept for presenting, last in the list.
        items.append(screenRow("send.largeType", "Show in Large Type", "Across the screen; any key closes it", icon: "textformat.size",
                               group: "More", primary: PaletteAction(title: "Show") { AOMLargeType.show(text) }))
        if route.clipboardEntry != nil, let sendingClip {
            let intent = SourceIntent.sending(sendingClip)
            for index in items.indices { items[index].sourceIntent = intent }
        }
        return items
    }

    // MARK: Hotkeys (report 05 §3-C)

    func hotkeyItems(itemID: String, title: String) -> [PaletteItem] {
        var items: [PaletteItem] = []
        if let binding = hotkeys.binding(for: itemID) {
            items.append(screenRow("hotkey.remove", "Remove \(binding.display)", "“\(title)” keeps working from the launcher",
                                   icon: "keyboard.badge.ellipsis", group: nil,
                                   primary: PaletteAction(title: "Remove", effect: .stay, isDestructive: true) {
                                       hotkeys.remove(itemID); pop(); screens.show("Hotkey removed")
                                   }))
        }
        items.append(screenRow("hotkey.cancel", "Cancel", "Keep it as it is (esc)", icon: "arrow.uturn.backward", group: nil,
                               primary: PaletteAction(title: "Cancel", effect: .stay) { pop() }))
        return items
    }
}
