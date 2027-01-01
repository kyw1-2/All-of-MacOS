import AOMCore
import AppKit
import SwiftUI

extension QuickCommandPalette {
    // MARK: Screen rows

    func routeItems(_ route: PaletteRoute) -> [PaletteItem] {
        switch route {
        case .tool(let tool): return toolItems(tool)
        // 9.3.1: the same rows at each letter; made once, they also keep the
        // words a search compares.
        case .automationCatalog: return fixedRows("catalog", hotkeys: false, automationCatalogItems)
        case .killApps: return killAppItems()
        case .killProcess: return killProcessItems()
        case .uninstallApps: return uninstallListItems()
        case .uninstallReview: return uninstallReviewItems()
        case .soundDevices: return soundItems()
        case .clipboard: return clipboardHistoryItems()
        case .windowLayouts: return fixedRows("layouts", hotkeys: false, windowLayoutItems)
        case .keepAwake: return keepAwakeItems()
        case .system: return fixedRows("system", hotkeys: false) { PaletteSystemCommand.all.map(systemCommandItem) }
        case .battery: return batteryItems()
        case .menuBarItems: return menuBarItemRows()
        case .browserTabs: return browserTabRows()
        case .sameTabs: return sameTabRows()
        case .fileReminders: return fileReminderRows()
        case .ai: return aiItems()
        case .aiModels: return aiModelItems()
        case .aiRecords: return aiRecordItems()
        case .confirm: return confirmationItems()
        case .folder(let url): return folderItems(url)
        case .rulePreview(let id): return rulePreviewItems(id)
        case .emoji: return emojiItems()
        case .symbols: return symbolItems()
        case .snippets: return snippetItems()
        case .newSnippet(let text): return newSnippetItems(text)
        case .scripts: return scriptItems()
        case .scriptOutput: return scriptOutputItems()
        case .scriptArgument(let id): return scriptArgumentItems(id)
        case .snippetArguments(let id): return snippetArgumentItems(id)
        case .schedule: return scheduleItems()
        case .contacts: return contactItems()
        case .sendTo(let payload): return sendToItems(payload)
        case .hotkey(let itemID, let title): return hotkeyItems(itemID: itemID, title: title)
        case .hotkeyFinder: return hotkeyFinderItems()
        case .themes: return themeItems()
        case .saveSearch(let text): return saveSearchItems(text)
        case .clipboardCompare(let id): return clipboardCompareItems(id)
        case .clipboardDiff(let a, let b): return clipboardDiffItems(a, b)
        case .availability: return availabilityItems()
        }
    }

    func screenRow(_ id: String, _ title: String, _ subtitle: String, icon: String, group: String?,
                     section: Section = .commands, primary: PaletteAction, secondaries: [PaletteAction] = [],
                     accessory: String? = nil, image: NSImage? = nil, iconPath: String? = nil, dimmed: Bool = false) -> PaletteItem {
        var item = PaletteItem(id: id, title: title, subtitle: subtitle, icon: icon, section: section,
                               primary: primary, secondaries: secondaries, accessory: accessory, image: image, iconPath: iconPath,
                               isDimmed: dimmed, secondaryLimit: .max)
        item.group = group
        return item
    }

    func folder(of path: String?) -> String {
        guard let path else { return "" }
        return (URL(fileURLWithPath: path).deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    // Kill Process (7.11, spec §1): one row per instance, no action menu, and
    // the list and search stay. 7.53.2: ↩ asks (name, PID, unsaved work), a
    // second ↩ on the same instance force quits it.
    private func killProcessItems() -> [PaletteItem] {
        guard let entries = screens.processes else { return [] }
        let quittable = entries.filter { !$0.isProtected }.count
        return entries.map { entry in
            let bundle = entry.kind == .process ? nil : entry.path.flatMap(Self.bundlePath)
            // 7.36 (UX-10): "Helper of Safari", "Process from Xcode" — one part.
            let origin = entry.owner.map { "\(entry.kind.label) \(entry.kind == .process ? "from" : "of") \($0)" } ?? entry.kind.label
            let place = entry.kind == .process ? entry.path.map { ($0 as NSString).abbreviatingWithTildeInPath } : nil
            let subtitle = ["PID \(entry.pid)", origin, place].compactMap { $0 }.filter { !$0.isEmpty }.aomMetaLine()
            if entry.isProtected {
                return screenRow(entry.id, entry.name, subtitle + " · keeps your session running",
                                 icon: "lock", group: "Not ended from here", primary: PaletteAction(title: "Protected") {},
                                 iconPath: bundle, dimmed: true)
            }
            let asking = screens.killConfirmation.armed == entry.id
            var item = screenRow(entry.id, entry.name, subtitle,
                                 icon: entry.kind == .process ? "terminal" : "app", group: "Processes · \(quittable)",
                                 primary: PaletteAction(title: asking ? "Confirm Force Quit" : "Force Quit…",
                                                        symbol: "xmark.octagon.fill", effect: .stay, isDestructive: true) {
                                     let composing = (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
                                     let input = PaletteProcesses.Confirmation.input(NSApp.currentEvent, composing: composing,
                                                                                     releases: screens.releases(of:))
                                     // 7.53.4: the key is read here, while it is the current
                                     // event; the answer lands on the next turn of the run
                                     // loop, because SwiftUI runs ↩ inside a view update and
                                     // publishing there is undefined behaviour (the CI probe
                                     // logged it on every question).
                                     let requestedQuery = query
                                     DispatchQueue.main.async {
                                         guard navigation.current == .killProcess, query == requestedQuery,
                                               isPresented, !showsActions,
                                               (selectedID ?? results.first?.id) == entry.id,
                                               screens.processes?.contains(where: { $0.id == entry.id && !$0.isProtected }) == true
                                         else { return }
                                         // 7.53.3: the question pins the selection to its
                                         // process, so a reorder moves the selection with it.
                                         selectedID = entry.id
                                         screens.requestForceQuit(entry, input: input) {
                                             // The neighbour is selected at once, so a refresh can't
                                             // drop the selection onto the first (largest) row (review 7.11).
                                             let ids = results.map(\.id)
                                             if let index = ids.firstIndex(of: entry.id) {
                                                 selectedID = ids.indices.contains(index + 1) ? ids[index + 1] : (index > 0 ? ids[index - 1] : nil)
                                             }
                                         }
                                     }
                                 },
                                 accessory: asking ? "↩ again · unsaved work is lost" : PaletteKillApps.memoryDescription(entry.memory),
                                 iconPath: bundle)
            item.keywords = PaletteProcesses.keywords(entry)
            return item
        }
    }

    /// The .app bundle a process's executable is in, for its icon.
    private static func bundlePath(_ executable: String) -> String? {
        guard let range = executable.range(of: ".app/", options: .backwards) else { return nil }
        return String(executable[..<range.lowerBound]) + ".app"
    }

    // Kill Apps (Codex spec 03): ↩ quits the normal way and keeps the list,
    // ⌘K holds Force Quit…, Hide, Switch To and Show in Finder.
    private func killAppItems() -> [PaletteItem] {
        let entries = PaletteKillApps.entries()
        // 6.8 (Codex review K2): the app captured when the launcher opened,
        // not the session's guess; with none, there is no "all except".
        let frontApp = host == .launcher ? AOMLauncherController.shared.frontApp : PaletteSession.previousApp()
        let front = frontApp.map { (pid: $0.processIdentifier, name: $0.localizedName ?? "the Front App") }
        let quittable = entries.filter { !$0.isProtected }
        var items: [PaletteItem] = []
        let now = Date()
        for entry in entries {
            let path = entry.path
            guard !entry.isProtected else {
                items.append(screenRow(entry.id, entry.name, "AOM doesn't quit itself, Finder or the system's own hosts from here",
                                 icon: "lock", group: "Can't quit from here", primary: PaletteAction(title: "Protected") {},
                                 iconPath: path, dimmed: true))
                continue
            }
            let state = PaletteKillApps.quitState(askedAt: screens.quitting[entry.pid], now: now)
            var accessory = [PaletteKillApps.memoryDescription(entry.memory), entry.isHidden ? "Hidden" : nil]
                .compactMap { $0 }.aomMetaLine()
            switch state {
            case .quitting: accessory = "Quitting…"
            case .stillRunning: accessory = "Still running · ⌘K to force quit"
            case nil: break
            }
            var secondaries = [
                PaletteAction(title: "Force Quit…", symbol: "exclamationmark.octagon", effect: .stay, isDestructive: true) {
                    confirmForceQuit([PaletteKillApps.resolve(entry)].compactMap { $0 }, name: entry.name, path: entry.path)
                },
                PaletteAction(title: entry.isHidden ? "Unhide" : "Hide", symbol: entry.isHidden ? "eye" : "eye.slash", effect: .stay) {
                    guard let app = PaletteKillApps.resolve(entry) else { screens.show("\(entry.name) has quit"); return }
                    _ = entry.isHidden ? app.unhide() : app.hide()
                },
                PaletteAction(title: "Switch To \(entry.name)", symbol: "macwindow") {
                    PaletteKillApps.resolve(entry)?.activate(options: [.activateAllWindows])
                },
            ]
            if let path {
                secondaries.append(PaletteAction(title: "Show in Finder", symbol: "folder") {
                    AOMFileOpening.show([URL(fileURLWithPath: path)])
                })
            }
            var item = screenRow(entry.id, entry.name, folder(of: path), icon: "app",
                           group: "Running · \(quittable.count)",
                           primary: PaletteAction(title: state == .stillRunning ? "Ask Again" : "Quit", symbol: "xmark.circle",
                                                  effect: .stay) { quit(entry) },
                           secondaries: secondaries, accessory: accessory.isEmpty ? nil : accessory, iconPath: path)
            item.keywords = entry.bundleID ?? ""
            items.append(item)
        }
        // Bulk commands after the apps, so ↩ on open never starts with "all".
        if !isSearching, quittable.count > 1, let front {
            let others = quittable.filter { $0.pid != front.pid }
            let frontName = front.name
            items.append(screenRow("kill.all", "Quit All Apps Except \(frontName)…",
                             "\(others.count) app\(others.count == 1 ? "" : "s") are asked to quit; each can still ask to save",
                             icon: "xmark.circle", group: "All apps",
                             primary: PaletteAction(title: "Quit All…", effect: .stay) { confirmQuitAll(others, keeping: frontName) }))
            items.append(screenRow("kill.hideOthers", "Hide All Apps Except \(frontName)", "Their windows come back when you switch to them",
                             icon: "eye.slash", group: "All apps",
                             primary: PaletteAction(title: "Hide Others") {
                                 ActionExecutor.executeAction(TriggerAction(actionType: .hideOtherApps))
                             }))
        }
        return items
    }

    /// A result line on a screen; at the root (the panel may be closing) a HUD.
    /// 8.11 (UX-01): at the root of an open launcher the result is the
    /// footer's line, not a HUD; a closing panel or the window keeps the HUD.
    func announce(_ text: String) {
        if navigation.isRoot, host == .launcher, isPresented {
            screens.report(.success, text)
            return
        }
        screens.show(text)
        if navigation.isRoot || host == .window { GestureHUD.shared.show(title: text, detail: nil) }
    }

    static func whenTerminated(_ apps: [NSRunningApplication], triesLeft: Int, then done: @escaping (Bool) -> Void) {
        if apps.allSatisfy(\.isTerminated) { done(true); return }
        guard triesLeft > 0 else { done(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { whenTerminated(apps, triesLeft: triesLeft - 1, then: done) }
    }

    func quit(_ entry: PaletteKillApps.Entry) {
        guard let app = PaletteKillApps.resolve(entry) else {
            screens.show("\(entry.name) has already quit")
            return
        }
        guard !PaletteAppControl.isProtected(app.bundleIdentifier) else { return }
        if app.askToQuit() {
            screens.markQuitting(entry.pid)
            screens.show("Asked \(entry.name) to quit — it can still ask to save")
        } else {
            screens.show("\(entry.name) refused to quit · ⌘K for Force Quit…")
        }
    }

    func confirmQuitAll(_ entries: [PaletteKillApps.Entry], keeping front: String) {
        guard !entries.isEmpty else { screens.show("No other app to quit"); return }
        let names = entries.prefix(4).map(\.name).joined(separator: ", ") + (entries.count > 4 ? " and \(entries.count - 4) more" : "")
        confirm(PaletteConfirmation(title: "Quit \(entries.count) App\(entries.count == 1 ? "" : "s")?",
                                    message: "\(names) are asked to quit the normal way; \(front) stays open. An app with unsaved work can still ask.",
                                    confirmTitle: "Quit \(entries.count) App\(entries.count == 1 ? "" : "s")",
                                    symbol: "xmark.circle.fill", destructive: false) {
            var asked = 0
            for entry in entries {
                guard let app = PaletteKillApps.resolve(entry), !PaletteAppControl.isProtected(app.bundleIdentifier) else { continue }
                if app.askToQuit() { asked += 1; screens.markQuitting(entry.pid) }
            }
            screens.show("Asked \(asked) app\(asked == 1 ? "" : "s") to quit")
        })
    }

    // Uninstall App (Codex spec 04): the installed apps it can remove, then
    // a review in the panel with System Tools' rules.
    private func uninstallListItems() -> [PaletteItem] {
        let (listed, runningKeys) = listedApps()
        let apps = listed.filter { app in
            PaletteAppControl.isUninstallable(bundleID: PaletteApplications.bundleID(for: app.url),
                                              path: PaletteApplications.key(for: app.url))
        }
        var items: [PaletteItem] = []
        if !isSearching, let recent = PaletteUninstallFlow.recent, Date().timeIntervalSince(recent.date) < 3600 {
            let stayed = !recent.outcome.failures.isEmpty && FileManager.default.fileExists(atPath: recent.app.path)
            items.append(screenRow("uninstall.recent", PaletteUninstallFlow.title(for: recent.outcome, app: recent.app, name: recent.name),
                                   "\(recent.outcome.summary) · \(AOMRelativeTime.string(recent.date))", icon: "clock.arrow.circlepath",
                                   group: "Last uninstall",
                                   primary: stayed
                                       ? PaletteAction(title: "Review Again", effect: .push(.uninstallReview(recent.app))) {}
                                       : PaletteAction(title: "Open Trash") {
                                           NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                                       }))
        }
        return items + apps.map { app in
            let key = PaletteApplications.key(for: app.url)
            var item = screenRow("uninstall.\(app.url.path)", app.name, folder(of: app.url.path), icon: "app",
                           group: "Installed apps · \(apps.count)",
                           primary: PaletteAction(title: "Review Uninstall…", symbol: "trash",
                                                  effect: .push(.uninstallReview(app.url))) {},
                           secondaries: [PaletteAction(title: "Show in Finder", symbol: "folder") {
                               NSWorkspace.shared.activateFileViewerSelecting([app.url])
                           }],
                           accessory: runningKeys.contains(key) ? "Running" : nil, iconPath: app.url.path)
            item.keywords = PaletteApplications.bundleID(for: app.url) ?? ""
            return item
        }
    }

    func uninstallReviewItems() -> [PaletteItem] {
        guard let flow = screens.uninstall else { return [] }
        let back = screenRow("uninstall.back", "Back", "Nothing moves to the Trash", icon: "chevron.left", group: nil,
                             primary: PaletteAction(title: "Back", effect: .stay) { pop() })
        switch flow.phase {
        case .checking, .scanning, .quitting, .moving:
            // These phases have a progress header, not an action that can
            // be queued before AOM knows what would be moved.
            return []
        case .needsQuit(let name):
            return [back,
                    screenRow("uninstall.quit", "Quit \(name) and Review", "Review the files before anything moves",
                              icon: "list.bullet.rectangle", group: nil,
                              primary: PaletteAction(title: "Quit and Review", effect: .stay) { flow.quitAndReview() })]
        case .failed:
            return [screenRow("uninstall.retry", "Check Again", "Run the checks and the scan once more", icon: "arrow.clockwise",
                        group: nil, primary: PaletteAction(title: "Check Again", effect: .stay) { flow.start() }),
                    back]
        case .done(let outcome):
            var items: [PaletteItem] = []
            if flow.canRetry {
                items.append(screenRow("uninstall.retry", "Try Again for What Stayed", "Only the items that didn't move, ticked again",
                                       icon: "arrow.clockwise", group: "Next",
                                       primary: PaletteAction(title: "Review Again", effect: .stay) { flow.retryFailed() }))
            }
            items.append(screenRow("uninstall.done", "Done", "Return to the previous list", icon: "checkmark", group: "Next",
                             primary: PaletteAction(title: "Done", effect: .stay) { pop() }))
            items.append(screenRow("uninstall.trash", "Open the Trash", "Put Back works for everything moved", icon: "trash",
                             group: "Next", primary: PaletteAction(title: "Open Trash") {
                                 NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                             }))
            items += outcome.failures.enumerated().map { index, failure in
                screenRow("uninstall.failure.\(index)", failure, "Stayed where it was", icon: "exclamationmark.triangle",
                          group: "Not moved", primary: PaletteAction(title: "Stayed", effect: .stay) {}, dimmed: true)
            }
            return items
        case .review:
            let count = flow.chosen.count
            let reviewMove = PaletteAction(title: "Review Move to Trash…", symbol: "trash", effect: .stay) {
                confirmUninstall(flow)
            }
            let summary = count == 0 ? "Select at least one item first"
                : "\(count) selected, \(SystemStatus.size(flow.selectedSize))"
            let reviewRow = screenRow("uninstall.reviewMove", "Review Move to Trash…", summary, icon: "trash", group: nil,
                                      primary: reviewMove, dimmed: count == 0)
            return [reviewRow] + flow.candidates.map { candidate in
                let ticked = flow.selected.contains(candidate.id)
                let nameOnly = flow.isNameOnly(candidate)
                let path = (candidate.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
                var item = screenRow("review.\(candidate.id)", candidate.url.lastPathComponent,
                               nameOnly ? "Matches the app's name only · \(path)" : path,
                               icon: candidate.note == "App" ? "app" : "doc", group: candidate.note,
                               primary: PaletteAction(title: ticked ? "Untick" : "Tick", effect: .stay) { flow.toggle(candidate.id) },
                               secondaries: (count > 0 ? [reviewMove] : []) + [
                                   PaletteAction(title: "Show in Finder", symbol: "folder") {
                                       NSWorkspace.shared.activateFileViewerSelecting([candidate.url])
                                   },
                                   PaletteAction(title: "Tick All", symbol: "checklist.checked", effect: .stay) { flow.selectAll() },
                                   PaletteAction(title: "Untick All", symbol: "checklist.unchecked", effect: .stay) { flow.selectNone() },
                               ],
                               accessory: SystemStatus.size(candidate.size),
                               iconPath: candidate.note == "App" ? candidate.url.path : nil)
                item.checked = ticked
                return item
            }
        }
    }

    private func confirmUninstall(_ flow: PaletteUninstallFlow) {
        guard screens.uninstall === flow, let selection = flow.trashSelection else { return }
        let count = selection.items.count
        let items = count == 1 ? "1 Item" : "\(count) Items"
        let place = (selection.app.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        let leftovers = selection.leftovers == 1 ? "1 related item" : "\(selection.leftovers) related items"
        let scope: String
        if selection.includesApp {
            scope = selection.leftovers == 0 ? "\(flow.name) in \(place)." : "\(flow.name) in \(place), plus \(leftovers)."
        } else {
            scope = "\(leftovers) for \(flow.name) in \(place). The app stays installed."
        }
        confirm(PaletteConfirmation(title: "Move \(items) to the Trash?",
                                    message: "\(scope) \(SystemStatus.size(selection.totalSize)) selected. Nothing is permanently deleted.",
                                    confirmTitle: "Move \(items) to Trash", symbol: "trash.fill") { [weak flow] in
            guard let flow, screens.uninstall === flow else { return }
            flow.confirmTrash(selection)
        })
    }

    // Sound devices (Raycast's Manage Sound Output/Input Devices).
    private func soundItems() -> [PaletteItem] {
        guard let sound = screens.sound else { return [] }
        var items: [PaletteItem] = sound.outputs.map { device in
            let current = device.id == sound.currentOutput
            return screenRow("sound.out.\(device.uid)", device.name, current ? "Current output" : "Sound output",
                       icon: current ? "speaker.wave.2.fill" : "speaker.wave.2", group: "Output",
                       primary: PaletteAction(title: current ? "Current Output" : "Use for Sound Output", effect: .stay) {
                           AudioOutputService.shared.select(name: device.name, uid: device.uid) { ok in
                               DispatchQueue.main.async {
                                   screens.show(ok ? "Sound output: \(device.name)" : "\(device.name) didn't take the output")
                                   screens.loadSound()
                               }
                           }
                       }).chosen(current)
        }
        items += sound.inputs.map { device in
            let current = device.id == sound.currentInput
            return screenRow("sound.in.\(device.uid)", device.name, current ? "Current input" : "Sound input",
                       icon: current ? "mic.fill" : "mic", group: "Input",
                       primary: PaletteAction(title: current ? "Current Input" : "Use for Sound Input", effect: .stay) {
                           let ok = AudioOutputService.selectInput(uid: device.uid)
                           screens.show(ok ? "Sound input: \(device.name)" : "\(device.name) didn't take the input")
                           screens.loadSound()
                       }).chosen(current)
        }
        items.append(screenRow("sound.mute", sound.isMuted ? "Unmute" : "Mute", "The current output · 음소거",
                         icon: sound.isMuted ? "speaker.wave.2" : "speaker.slash", group: "Volume",
                         primary: PaletteAction(title: sound.isMuted ? "Unmute" : "Mute", effect: .stay) {
                             AudioOutputService.shared.toggleOutputMute { _ in DispatchQueue.main.async { screens.loadSound() } }
                         }))
        for level in [25, 50, 75, 100] {
            var item = screenRow("sound.volume.\(level)", "Set Volume to \(level)%", "The current output", icon: "speaker.wave.\(level >= 75 ? 3 : level >= 50 ? 2 : 1)",
                           group: "Volume", primary: PaletteAction(title: "Set \(level)%", effect: .stay) {
                               AudioOutputService.shared.setVolume(percent: Double(level)) { ok in
                                   DispatchQueue.main.async { screens.show(ok ? "Volume \(level)%" : "This output has no volume control") }
                               }
                           })
            item.aliases = ["\(level)", "\(level)%"]
            items.append(item)
        }
        return items
    }

    /// The caller has already removed locked boards. Test the inexpensive
    /// chip first, then match each candidate at most once, up to a full page.
    nonisolated static func historyPage(_ visible: [ClipboardEntry], search: ClipboardSearchQuery?,
                                        boards: [ClipboardPinboard], kind: ClipboardEntry.Kind?) -> [ClipboardEntry] {
        if search == nil && kind == nil { return Array(visible.prefix(300)) }
        var page: [ClipboardEntry] = []
        for entry in visible where kind == nil || kind == entry.kind {
            if let search, !search.matches(entry, boards: boards) { continue }
            page.append(entry)
            if page.count == 300 { break }
        }
        return page
    }

    // Clipboard History (Raycast, Spotlight in macOS 26): every entry, not
    // the root's 20; ↩ pastes into the app that was in front.
    func clipboardHistoryItems() -> [PaletteItem] {
        let target = host == .launcher ? AOMLauncherController.shared.frontApp : PaletteSession.previousApp()
        let canPaste = clipboardStore.settings.pasteDirectly && AXIsProcessTrusted() && target?.isTerminated == false
        let pasteTitle = canPaste ? "Paste to \(target?.localizedName ?? "App")" : "Copy"
        let boards = clipboardStore.boards
        // 8.9 (R-242): items in a locked pinboard never show in the launcher.
        let visible = clipboardStore.visibleEntries()
        // For the first letter already: this search runs on the main thread.
        ClipboardTextIndex.shared.prepare(visible, revision: clipboardStore.revision)
        func page(_ query: String) -> [ClipboardEntry] {
            Self.historyPage(visible, search: query.isEmpty ? nil : ClipboardSearchQuery(query), boards: boards, kind: clipboardFilter)
        }
        let entries = trimmed.contains(":") ? page(trimmed) : HangulLayoutConverter.found(trimmed, page)
        let key = PaletteResultsCache.ClipKey(revision: clipboardStore.revision,
                                              minute: Int(Date().timeIntervalSinceReferenceDate / 60), pasteTitle: pasteTitle,
                                              target: target?.processIdentifier)
        return resultsCache.rows(for: entries, key: key) { entry in
            let intent = ClipboardLibraryIntent(entry)
            var secondaries = [PaletteAction(title: "Copy", symbol: "doc.on.doc") { copyEntry(intent, plainText: false) }]
            if entry.kind == .text || entry.kind == .link {
                secondaries.append(PaletteAction(title: "Copy as Plain Text", symbol: "textformat") { copyEntry(intent, plainText: true) })
            }
            secondaries.append(PaletteAction(title: "Add to Paste Stack", symbol: "square.stack", effect: .stay) {
                guard let entry = currentClip(intent) else { return }
                let state = ClipboardPanelController.shared.state
                if !state.stack.contains(entry.id) { state.stack.append(entry.id) }
                screens.show("Paste Stack · \(state.stack.count) queued")
            })
            // 7.12 (Codex 30-app #2): two texts side by side, changes marked.
            if clipText(entry) != nil {
                secondaries.append(PaletteAction(title: "Compare With…", symbol: "arrow.left.arrow.right.square",
                                                 effect: .push(.clipboardCompare(entry.id))) {})
            }
            let previewFile = Self.previewFile(entry)
            var item = screenRow("cliphistory.\(entry.id.uuidString)", ClipboardVeil.name(entry),
                           [entry.sourceName, AOMRelativeTime.string(entry.lastCopiedAt)].compactMap { $0 }.aomMetaLine(),
                           icon: entry.kind.symbol, group: nil, section: .clipboard,
                           primary: PaletteAction(title: pasteTitle, symbol: "doc.on.clipboard") {
                               guard let target, !target.isTerminated, AXIsProcessTrusted(), clipboardStore.settings.pasteDirectly else {
                                   copyEntry(intent, plainText: false); return
                               }
                               guard let entry = currentClip(intent) else { return }
                               do {
                                   let version = try clipboardStore.writeVersion(entryIDs: [entry.id],
                                       plainText: clipboardStore.settings.pastesPlainText(into: target.bundleIdentifier))
                                   Self.paste(into: target, version: version)
                               } catch {
                                   GestureHUD.shared.show(title: "Couldn't Copy", detail: error.localizedDescription)
                               }
                           },
                           secondaries: secondaries)
            item.sourceIntent = .clipboard(intent, shareable: clipText(entry)?.isEmpty == false)
            item.keywords = entry.sourceName ?? ""
            item.previewURL = previewFile
            return item
        }
    }

    /// Wait for the original app, never for a different clipboard or a
    /// second launcher presentation. Do not retry an attempted paste.
    /// `then`: whether ⌘V went out.
    static func paste(into target: NSRunningApplication, version: Int? = nil, then: @escaping (Bool) -> Void = { _ in }) {
        let board = NSPasteboard.general
        let change = version ?? board.changeCount
        let launcher = AOMLauncherController.shared
        let ticket = launcher.presentation
        func attempt(_ remaining: Int) {
            guard launcher.presentation == ticket, !launcher.isVisible, !ScreenLock.isLocked,
                  board.changeCount == change else {
                GestureHUD.shared.show(title: "Paste Cancelled", detail: "The clipboard or active window changed.")
                then(false)
                return
            }
            if !target.isTerminated, ClipboardStackPasteMonitor.isFrontmost(target) {
                if ClipboardStackPasteMonitor.sendPaste(to: target) { then(true); return }
            } else if remaining > 0, !target.isTerminated {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(remaining - 1) }
                return
            }
            GestureHUD.shared.show(title: "Copied", detail: "Press ⌘V in \(target.localizedName ?? "the original app").")
            then(false)
        }
        attempt(10)
    }

    // Window Management: every layout WindowManager performs, grouped.
    private func windowLayoutItems() -> [PaletteItem] {
        func layout(_ id: String, _ title: String, _ subtitle: String, _ type: ActionType, _ group: String) -> PaletteItem {
            screenRow("window.\(id)", title, subtitle, icon: type.iconName, group: group, section: .commands,
                primary: PaletteAction(title: "Apply") { ActionExecutor.executeAction(TriggerAction(actionType: type)) })
        }
        var items = [
            layout("left", "Left Half", "Move the front window to the left half", .snapWindowLeft, "Halves"),
            layout("right", "Right Half", "Move the front window to the right half", .snapWindowRight, "Halves"),
            layout("maximize", "Maximize", "Fill the visible screen", .maximizeWindow, "Whole screen"),
        ]
        for entry in Self.windowLayouts {
            let group = entry.id.contains("Third") ? "Thirds" : entry.id.contains("Half") ? "Halves"
                : entry.id == "center" ? "Whole screen" : "Quarters"
            var item = layout(entry.id, entry.title.replacingOccurrences(of: "Tile Window ", with: ""), entry.subtitle, entry.type, group)
            item.keywords = entry.keywords
            items.append(item)
        }
        let order = ["Halves", "Quarters", "Thirds", "Whole screen"]
        items = items.enumerated().sorted {
            ((order.firstIndex(of: $0.element.group ?? "") ?? 9), $0.offset) < ((order.firstIndex(of: $1.element.group ?? "") ?? 9), $1.offset)
        }.map(\.element)
        items.append(screenRow("window.pinFront", "Pin Front Window", "Keep it above the others", icon: "pin", group: "Pins & windows",
                         primary: PaletteAction(title: "Pin") { ActionExecutor.executeAction(TriggerAction(actionType: .togglePinFrontWindow)) }))
        items.append(screenRow("window.unpinAll", "Unpin All Windows", "Remove every live pin", icon: "pin.slash", group: "Pins & windows",
                         primary: PaletteAction(title: "Unpin All") { ActionExecutor.executeAction(TriggerAction(actionType: .unpinAllWindows)) }))
        items.append(screenRow("window.switcher", "Window Switcher", "Every window with thumbnails", icon: "rectangle.stack",
                         group: "Pins & windows", primary: PaletteAction(title: "Show") { WindowSwitcherController.shared.show() }))
        return items
    }

    // Keep Awake: durations (KeepingYouAwake, Amphetamine), the display rule.
    private func keepAwakeItems() -> [PaletteItem] {
        let awake = KeepAwakeService.shared
        let rules = KeepAwakeRules.shared
        var items: [PaletteItem] = []
        if awake.isActive {
            items.append(screenRow("awake.off", "Turn Off Keep Awake", "Running \(awake.remainingDescription ?? "")", icon: "cup.and.saucer.fill",
                             group: "Now", primary: PaletteAction(title: "Turn Off") { awake.stop() }))
        }
        for choice in PaletteKeepAwakeChoices.all {
            var item = screenRow(choice.id, choice.title, choice.keepDisplay ? "The display stays on too, until turned off" : "Then the Mac may sleep again",
                           icon: choice.keepDisplay ? "sun.max" : "timer", group: "Keep the Mac awake",
                           primary: PaletteAction(title: "Start") { awake.start(minutes: choice.minutes, keepDisplay: choice.keepDisplay) })
            item.aliases = choice.aliases
            items.append(item)
        }
        let stops = rules.stopsInLowPowerMode
        items.append(screenRow("awake.lowPower", "Let the Mac Sleep in Low Power Mode",
                         awake.blockedByLowPower() ? "Blocking new sessions now" : "Ends a session when Low Power Mode starts",
                         icon: "battery.25percent", group: "Rules",
                         primary: PaletteAction(title: stops ? "Turn Off Rule" : "Turn On Rule", effect: .stay) {
                             rules.stopsInLowPowerMode.toggle()
                             screens.show(rules.stopsInLowPowerMode ? "Low Power Mode stops Keep Awake" : "Low Power Mode rule off")
                         }, accessory: stops ? "On" : "Off"))
        items.append(screenRow("awake.rule", "While a Display Is Connected", "Turn Keep Awake on whenever an external display is connected",
                         icon: "display.2", group: "Rules",
                         primary: PaletteAction(title: rules.whileExternalDisplay ? "Turn Off Rule" : "Turn On Rule", effect: .stay) {
                             rules.whileExternalDisplay.toggle()
                             screens.show(rules.whileExternalDisplay ? "Rule on: a display keeps the Mac awake" : "Rule off")
                         }, accessory: rules.whileExternalDisplay ? "On" : "Off"))
        return items
    }

    /// 6.10: AlDente's controls from the launcher. Each shows the result it
    /// actually got (macOS's confirmation or refusal), when it arrives.
    func batteryItems() -> [PaletteItem] {
        let battery = HardwareCareModel.shared
        let report: (String) -> Void = { text in GestureHUD.shared.show(title: "Battery", detail: text, kind: .explicit) }
        func row(_ id: String, _ title: String, _ subtitle: String, _ icon: String, _ aliases: [String],
                 _ run: @escaping (@escaping (String) -> Void) -> Void) -> PaletteItem {
            var item = screenRow(id, title, subtitle, icon: icon, group: "Battery",
                                 primary: PaletteAction(title: "Run") { run(report) })
            item.aliases = aliases
            item.keywords = "battery 배터리 aldente 충전"
            return item
        }
        let level = battery.power?.percent.map { "\($0)%" } ?? "—"
        var items = [
            row("battery.hold", "Hold Battery Here", "Stop charging at \(level) and run on the adapter (80% at least) · 바이패스",
                "pause.circle", ["hold", "bypass", "hold here", "바이패스", "충전 멈춤", "충전 중지"]) { battery.holdHere(done: $0) },
        ]
        // Only when it can do something: a limit to lift, on the adapter.
        if battery.canTopUp {
            items.append(row("battery.topup", "Top Up Battery to 100%", "Once; your limit comes back when full · 완충", "arrow.up.circle",
                             ["top up", "full charge", "완충", "100%"]) { battery.topUp(done: $0) })
        }
        for limit in HardwareCareModel.limits {
            items.append(row("battery.limit.\(limit)", "Charge Limit \(limit)%", battery.nativeLimit == limit ? "In use" : "macOS's own limit",
                             "battery.75percent", ["limit \(limit)", "충전 제한 \(limit)"]) { battery.setLimit(limit, done: $0) })
        }
        items.append(row("battery.limit.off", "Charge Limit Off", "Charge to 100% every time", "battery.100percent",
                         ["no limit", "limit off", "충전 제한 끄기"]) { battery.setLimit(nil, done: $0) })
        if battery.dischargeTarget != nil {
            items.append(row("battery.stopDischarge", "Stop Discharge", "Give the adapter back", "stop.circle",
                             ["stop discharge", "방전 중지"]) { battery.stopDischarge(done: $0) })
        } else if battery.power?.externalConnected ?? false {
            for target in [80, 60] {
                items.append(row("battery.discharge.\(target)", "Discharge Battery to \(target)%", "Cut the adapter until \(target)% (hardware helper) · 방전",
                                 "arrow.down.circle", ["discharge", "방전", "sailing"]) { battery.discharge(to: target, done: $0) })
            }
        }
        return items
    }

    /// 7.4: open tabs, grouped by browser — ↩ brings the tab forward, ⌘↩ copies its address.
    private func browserTabRows() -> [PaletteItem] {
        guard let scan = screens.browserTabs else { return [] }
        var rows = scan.tabs.map { tab in
            var row = screenRow("tab.\(tab.id)", tab.title, tab.host, icon: "globe", group: tab.browser.name,
                                primary: PaletteAction(title: "Show Tab", symbol: "arrow.up.forward.app") {
                                    // 7.5 (Codex D04): found again by id (or one matching address) when it runs.
                                    Task { @MainActor in
                                        if let message = await PaletteBrowserTabs.activate(tab).message {
                                            GestureHUD.shared.show(title: "Browser Tabs", detail: message, icon: "square.on.square")
                                        }
                                    }
                                },
                                secondaries: [PaletteAction(title: "Copy Address", symbol: "link") {
                                    copyToClipboard(tab.url, announce: tab.url)
                                }],
                                image: AOMIconCache.app(tab.browser.bundleID))
            row.keywords = tab.url
            row.sendText = tab.url
            return row
        }
        for problem in scan.problems {
            rows.append(screenRow("tab.problem.\(problem)", "Couldn't Read Tabs", problem, icon: "exclamationmark.triangle", group: "Not read",
                                  primary: PaletteAction(title: "Open Automation Settings") {
                                      if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(url) }
                                  }))
        }
        return rows
    }

    /// 6.11: Ice's menu bar search — ↩ opens the item's menu in place.
    private func menuBarItemRows() -> [PaletteItem] {
        guard let items = screens.menuBarItems else { return [] }
        return items.map { item in
            var row = screenRow(item.id, item.title, [item.appName, item.detail].compactMap { $0 }.aomMetaLine(), icon: "menubar.rectangle",
                                group: item.x > 0 ? "Menu bar, right to left" : "Not placed on screen",
                                primary: PaletteAction(title: item.shelf.canShowMenu ? "Open Its Menu" : "Click It", symbol: "cursorarrow.click") {
                                    // Another app is asked, which can take its time.
                                    Task.detached(priority: .userInitiated) {
                                        guard !PaletteMenuBarItems.press(item) else { return }
                                        GestureHUD.shared.show(title: "Couldn't Open \(item.title)", detail: "\(item.appName) didn't answer through Accessibility.")
                                    }
                                },
                                image: item.bundleID.flatMap(AOMIconCache.app))
            row.keywords = [item.appName, item.bundleID ?? ""].joined(separator: " ")
            return row
        }
    }

    func systemCommandItem(_ command: PaletteSystemCommand) -> PaletteItem {
        let action: PaletteAction
        if let words = command.confirmation {
            action = PaletteAction(title: "Run…", effect: .stay, isDestructive: true) {
                confirm(PaletteConfirmation(title: words.title, message: words.message, confirmTitle: words.button,
                                            after: .close(restoresFocus: true)) { command.run() })
            }
        } else if case .desktop = command.kind {
            action = PaletteAction(title: "Go", symbol: "arrow.right.circle") { command.run() }
        } else {
            action = PaletteAction(title: "Run") { command.run() }
        }
        var secondaries: [PaletteAction] = []
        if case .desktop = command.kind {
            secondaries = [PaletteAction(title: "Move Front Window Here", symbol: "rectangle.portrait.and.arrow.forward") { command.moveFrontWindowHere() },
                           PaletteAction(title: "Rename…", symbol: "pencil") { command.rename() }]
        }
        var item = screenRow(command.id, command.title, command.subtitle, icon: command.symbol, group: command.group,
                             primary: action, secondaries: secondaries)
        item.aliases = command.aliases
        return item
    }

    func sectionTitle(_ section: Section) -> String {
        switch section {
        case .menuItems: return session.target.map { "\($0.name) Menus" } ?? section.title
        case .fallback: return section.title
        case .events: return isSearching ? "Calendar" : section.title
        default: return section.title
        }
    }
}
