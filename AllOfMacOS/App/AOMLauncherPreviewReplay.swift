#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit
import Carbon

/// A real controller callback after preview activation, then a plain close
/// and the same callback again. Do not race three deadlines from AppState.init
/// against Workspace's startup activation, or pass a dismissal action (which
/// intentionally discards the kept view). No event injection or registration.
@MainActor
final class AOMLauncherPreviewReplay {
    static let shared = AOMLauncherPreviewReplay()
    private weak var coldPanel: AOMLauncherPanel?
    private weak var coldContent: NSView?
    private var coldTicket: Int?
    private(set) var stage = "idle"
    private(set) var editorKept: [Bool] = []

    func startIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard PresetManager.isUIPreview, args.contains("--aom-preview-launcher"),
              args.contains("--aom-preview-launcher-global"), !args.contains("--aom-preview-launcher-inactive"),
              stage == "idle" else { return }
        stage = "starting"
        // Wait only for the preview harness to finish activating Workspace,
        // before calling the Carbon entry point with the normal deadline.
        DispatchQueue.main.async { self.begin(remaining: 60) }
    }

    private func begin(remaining: Int) {
        if ProcessInfo.processInfo.arguments.contains("--aom-preview-activate"),
           !NSApp.isActive || NSApp.keyWindow == nil ||
            NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            guard remaining > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { self.begin(remaining: remaining - 1) }
            return
        }
        stage = "cold"
        AOMLauncherController.shared.toggleFromGlobalShortcut()
    }

    func cancelled(expired: Bool) {
        guard stage == "cold" || stage == "warm" else { return }
        stage += expired ? "-expired" : "-cancelled"
    }

    func presented(_ panel: AOMLauncherPanel, request: LauncherKeyboardHandoff) {
        if hiddenStage != .idle { probePresented(panel); return }
        guard stage != "idle", request.entry == .globalShortcut, panel.queryOwnsEditor else { return }
        editorKept.append(request.kept)
        if stage == "warm" {
            guard let coldTicket, request.ticket == (coldTicket &+ 1),
                  request.kept, sameHost(panel) else { stage = "replaced"; return }
            stage = "verified"
            return
        }
        guard stage == "cold", !request.kept,
              ProcessInfo.processInfo.arguments.contains("--aom-preview-launcher-reopen") else { return }
        coldPanel = panel
        coldContent = panel.contentView
        coldTicket = request.ticket
        stage = "presented"
        DispatchQueue.main.async { [weak panel] in
            guard let panel, self.sameHost(panel), panel.isVisible, panel.alphaValue == 1,
                  panel.isKeyWindow, NSApp.keyWindow === panel, panel.queryOwnsEditor,
                  panel.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            self.stage = "dismissing"
            AOMLauncherController.shared.dismiss(restoringFocus: false)
        }
    }

    /// Called only after orderOut, keep and the end of the fade, not when
    /// dismiss merely sets hiding=true and isVisible already reads false.
    func didDismiss(_ panel: AOMLauncherPanel, ticket: Int) {
        if hiddenStage != .idle { probeDismissed(panel); return }
        guard stage == "dismissing", ticket == coldTicket,
              !panel.isVisible, sameHost(panel) else { return }
        stage = "retained"
        DispatchQueue.main.async { [weak panel] in
            guard let panel, !panel.isVisible, self.sameHost(panel),
                  panel.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            self.stage = "warm"
            AOMLauncherController.shared.toggleFromGlobalShortcut()
        }
    }

    // MARK: Launcher toggling with the main window really ordered out

    private enum HiddenStage { case idle, cold, rapid, closing, warm, finalClose, done }
    private var hiddenStage = HiddenStage.idle
    private weak var hiddenMain: NSWindow?
    private weak var hiddenPanel: AOMLauncherPanel?
    private var hiddenFacts: [String: Any] = [:]

    func startHiddenToggleIfRequested() {
        guard PresetManager.isUIPreview,
              ProcessInfo.processInfo.arguments.contains("--aom-preview-launcher-toggle-hidden"),
              let main = AOMOverlayActivation.mainWindow, main.isVisible else { return }
        AOMLauncherController.previewKeepsAppInactive = true
        hiddenMain = main
        after(0.25) {
            main.orderOut(nil)
            self.hiddenFacts["initiallyHidden"] = !main.isVisible
            self.hiddenStage = .cold
            AOMLauncherController.shared.toggleFromGlobalShortcut()
        }
    }

    private func probePresented(_ panel: AOMLauncherPanel) {
        guard let main = hiddenMain, panel.queryOwnsEditor, panel.isKeyWindow else { return }
        switch hiddenStage {
        case .cold:
            hiddenPanel = panel
            hiddenFacts["coldKeptMainHidden"] = !main.isVisible
            hiddenStage = .rapid
            after(0) {
                // The second key arrives before the first close animation ends.
                let launcher = AOMLauncherController.shared
                launcher.toggleFromGlobalShortcut()
                launcher.toggleFromGlobalShortcut()
            }
        case .rapid:
            hiddenFacts["rapidReopenKeptMainHidden"] = !main.isVisible && panel === hiddenPanel
            hiddenStage = .closing
            after(0.12) { AOMLauncherController.shared.toggleFromGlobalShortcut() }
        case .warm:
            hiddenFacts["warmReopenKeptMainHidden"] = !main.isVisible && panel === hiddenPanel
            hiddenStage = .finalClose
            after(0) { AOMLauncherController.shared.toggleFromGlobalShortcut() }
        case .idle, .closing, .finalClose, .done: break
        }
    }

    private func probeDismissed(_ panel: AOMLauncherPanel) {
        guard let main = hiddenMain, let delegate = AppDelegate.current, !panel.isVisible else { return }
        switch hiddenStage {
        case .closing:
            hiddenFacts["closedWithMainHidden"] = !main.isVisible
            // Deliver the real delegate entry while neither window is visible.
            // No Finder/Dock click is injected into the runner.
            let delegatedToSwiftUI = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
            hiddenFacts["transientReopenBlocked"] = !delegatedToSwiftUI && !main.isVisible
            hiddenStage = .warm
            after(0) { AOMLauncherController.shared.toggleFromGlobalShortcut() }
        case .finalClose:
            hiddenStage = .done
            after(0.42) {
                self.hiddenFacts["settledWithMainHidden"] = !main.isVisible && !panel.isVisible
                _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
                self.after(0.08) {
                    self.hiddenFacts["deliberateReopenOpenedMain"] = main.isVisible && main.isKeyWindow
                    main.orderOut(nil)
                    let settle = AOMOverlayActivation.beginLauncherWindowTransition()
                    // The explicit main-window command wins even inside the
                    // correction window of a launcher transition.
                    delegate.showMainWindow()
                    settle()
                    self.after(0.34) {
                        self.hiddenFacts["explicitOpenOutlastedTransition"] = main.isVisible && main.isKeyWindow
                        AOMPreviewLayoutReport.note("Launcher Toggle", self.hiddenFacts)
                    }
                }
            }
        case .idle, .cold, .rapid, .warm, .done: break
        }
    }

    // MARK: 7.53 (Astra's review): opened while another app is in front

    /// What the inactive-app probe saw, for the snapshot record.
    private(set) var inactive: [String: Any] = [:]

    /// `--aom-preview-launcher-inactive`: the other launcher previews make AOM
    /// the active app first. This one makes another app active, runs the
    /// global shortcut's controller entry, and at once (before the query's
    /// editor exists) posts a, Return, Tab and b into AppKit's queue for the
    /// panel; then c, the 2-Set Korean keys for 가 (when that input source can
    /// be selected), Tab, and Esc twice. The keys are posted inside AOM's
    /// process: AppKit's routing, the panel, the field editor and the input
    /// method are real; the window server's routing from the other app is not
    /// part of what this shows.
    func startInactiveIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        if PresetManager.isUIPreview, args.contains("--aom-preview-launcher-hangul") {
            startHangul()
            return
        }
        guard PresetManager.isUIPreview, args.contains("--aom-preview-launcher-inactive"), inactive.isEmpty else { return }
        inactive["stage"] = "starting"
        AOMLauncherController.previewKeepsAppInactive = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.leaveFront(remaining: 180) }
    }

    private var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }

    private func leaveFront(remaining: Int) {
        let front = NSWorkspace.shared.frontmostApplication
        guard NSApp.isActive || front?.processIdentifier == ownPID || front == nil else {
            inactive["front"] = front?.bundleIdentifier ?? "unknown"
            openWhileInactive()
            return
        }
        guard remaining > 0 else { inactive["stage"] = "stayed-active"; return }
        if remaining % 30 == 0, let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            NSApp.yieldActivation(to: finder)
            finder.activate()
            NSApp.deactivate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { self.leaveFront(remaining: remaining - 1) }
    }

    private func post(_ panel: AOMLauncherPanel, _ text: String, _ code: UInt16) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: panel.windowNumber, context: nil, characters: text,
                                           charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    private var activations: [String] = []
    private var activationWatch: NSObjectProtocol?
    private var shortcutAt: TimeInterval = 0

    /// Which AOM windows other than the launcher are on screen (titles only).
    private func otherWindows() -> [String] {
        NSApp.windows.filter { !($0 is AOMLauncherPanel) && $0.isVisible && $0.occlusionState.contains(.visible) }
            .map { $0.title.isEmpty ? String(describing: type(of: $0)) : $0.title }
    }

    private func openWhileInactive() {
        inactive["stage"] = "opening"
        inactive["windowsBefore"] = otherWindows()
        shortcutAt = ProcessInfo.processInfo.systemUptime
        // Did AppKit really make AOM the active app, and when?
        activationWatch = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                 object: NSApp, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let ms = Int((ProcessInfo.processInfo.systemUptime - self.shortcutAt) * 1000)
                self.activations.append("\(ms) ms, front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")")
                self.inactive["didBecomeActive"] = self.activations
            }
        }
        AOMLauncherController.shared.toggleFromGlobalShortcut()
        guard let panel = AOMLauncherController.shared.previewPanel else { inactive["stage"] = "no-panel"; return }
        inactive["activeAfterShortcut"] = NSApp.isActive
        inactive["serverActiveAfterShortcut"] = NSRunningApplication.current.isActive
        inactive["holdingAtShortcut"] = panel.holdsTyping
        inactive["editorAtShortcut"] = panel.queryOwnsEditor
        // Typed straight after the shortcut, before SwiftUI has the field.
        post(panel, "a", 0)
        post(panel, "\r", 36)
        post(panel, "\t", 48)
        post(panel, "b", 11)
        waitForReveal(panel, remaining: 180)
    }

    private func waitForReveal(_ panel: AOMLauncherPanel, remaining: Int) {
        guard panel.alphaValue == 1, !panel.holdsTyping else {
            guard remaining > 0, panel.isVisible else { inactive["stage"] = "not-revealed"; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { self.waitForReveal(panel, remaining: remaining - 1) }
            return
        }
        inactive["activeAtReveal"] = NSApp.isActive
        inactive["serverActiveAtReveal"] = NSRunningApplication.current.isActive
        inactive["windowsAtReveal"] = otherWindows()
        inactive["frontIsAOMAtReveal"] = NSWorkspace.shared.frontmostApplication?.processIdentifier == ownPID
        inactive["key"] = panel.isKeyWindow
        inactive["editor"] = panel.queryOwnsEditor
        inactive["early"] = json(panel.queryEditorText?.text)
        inactive["stage"] = "revealed"
        post(panel, "c", 8)
        after(0.25) {
            self.inactive["afterTyping"] = self.json(panel.queryEditorText?.text)
            self.korean(panel)
        }
    }

    private func korean(_ panel: AOMLauncherPanel) {
        let previous = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        let query = [kTISPropertyInputSourceID as String: "com.apple.inputmethod.Korean.2SetKorean"] as CFDictionary
        let source = (TISCreateInputSourceList(query, true)?.takeRetainedValue() as? [TISInputSource])?.first
        var selected = false
        var record: [String: Any] = ["found": source != nil]
        if let source {
            record["enable"] = Int(TISEnableInputSource(source))
            let status = TISSelectInputSource(source)
            record["select"] = Int(status)
            selected = status == noErr
        }
        record["selected"] = selected
        guard selected else { inactive["korean"] = record; tab(panel); return }
        after(0.3) {
            let before = panel.queryEditorText?.text ?? ""
            self.post(panel, "r", 15)
            self.post(panel, "k", 40)
            self.after(0.35) {
                let now = panel.queryEditorText
                record["before"] = before
                record["text"] = self.json(now?.text)
                record["marked"] = now?.marked ?? false
                // Switching back ends the composition.
                if let previous { TISSelectInputSource(previous) }
                self.after(0.25) {
                    record["committed"] = self.json(panel.queryEditorText?.text)
                    self.inactive["korean"] = record
                    self.tab(panel)
                }
            }
        }
    }

    private func tab(_ panel: AOMLauncherPanel) {
        post(panel, "\t", 48)
        after(0.35) {
            self.inactive["afterTab"] = ["editor": panel.queryOwnsEditor,
                                         "text": self.json(panel.queryEditorText?.text)] as [String: Any]
            self.escape(panel, count: 1)
        }
    }

    /// Esc goes back one level at a time (Actions, a screen, the query, then
    /// the launcher); up to four, recording what each one left.
    private func escape(_ panel: AOMLauncherPanel, count: Int) {
        post(panel, "\u{1B}", 53)
        after(0.4) {
            let open = panel.isVisible && panel.alphaValue > 0
            var steps = self.inactive["esc"] as? [[String: Any]] ?? []
            steps.append(["open": open, "text": self.json(panel.queryEditorText?.text)])
            self.inactive["esc"] = steps
            if open && count < 4 { self.escape(panel, count: count + 1); return }
            self.inactive["closedByEsc"] = !panel.isVisible
            self.inactive["activeAtEnd"] = NSApp.isActive
            self.inactive["serverActiveAtEnd"] = NSRunningApplication.current.isActive
            self.inactive["windowsAtEnd"] = self.otherWindows()
            if let watch = self.activationWatch { NotificationCenter.default.removeObserver(watch) }
            self.killProbe()
        }
    }

    // MARK: One Return on real 2-Set Korean input (hosted previews only)

    private(set) var hangul: [String: Any] = [:]
    private let twoSet = "com.apple.inputmethod.Korean.2SetKorean"
    private let hangulQuery = "activity 활동"

    /// The fixture can only visit Activity. Count attempts at the production
    /// dispatch boundary, including duplicate or misrouted Returns.
    func allowsHangulProbeAction(id: String, query: String, open: Bool) -> Bool {
        guard !hangul.isEmpty else { return true }
        let count = (hangul["actions"] as? Int ?? 0) + 1
        hangul["actions"] = count
        let panel = AOMLauncherController.shared.previewPanel
        let exact = id == "go.\(AOMMainTab.insights.rawValue)" && query == hangulQuery && open
        hangul["expectedTarget"] = exact
        let committed = panel?.composition.deliveringMarkedReturn == true
            && panel?.queryEditorText?.marked == false && panel?.queryEditorText?.text == hangulQuery
        hangul["nativeCommit"] = committed
        let unmarked = hangul["marked"] as? Bool == false && panel?.queryEditorText?.marked == false
            && panel?.queryEditorText?.text == hangulQuery
        hangul["ordinaryReturn"] = unmarked
        return count == 1 && exact && (committed || unmarked)
    }

    private func startHangul() {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted" else {
            hangul["stage"] = "not-hosted"
            return
        }
        hangul["stage"] = "opening"
        after(0.6) {
            AOMLauncherController.shared.show(query: "activity 활")
            self.waitForHangulField(remaining: 180)
        }
    }

    private func waitForHangulField(remaining: Int) {
        guard let panel = AOMLauncherController.shared.previewPanel, panel.isVisible, panel.isKeyWindow,
              panel.alphaValue == 1, !panel.holdsTyping, panel.queryEditorText?.text == "activity 활",
              let editor = panel.firstResponder as? NSTextView else {
            guard remaining > 0 else { hangul["stage"] = "no-query-editor"; return }
            after(1.0 / 60) { self.waitForHangulField(remaining: remaining - 1) }
            return
        }
        guard let tab = AppDelegate.current?.appState?.selectedMainTab, tab != .insights else {
            hangul["stage"] = "no-distinct-start-page"
            return
        }
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        let filter = [kTISPropertyInputSourceID as String: twoSet] as CFDictionary
        guard let previous = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let previousID = PaletteInputSource.id(of: previous),
              let korean = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first
        else { hangul["stage"] = "input-source-unavailable"; return }
        // TIS modes cannot be selected until their parent input method is
        // enabled too. Re-query the enabled list after the settings settle;
        // an installed-only mode handle may still return paramErr (-50).
        let parentFilter = [kTISPropertyBundleID as String: "com.apple.inputmethod.Korean",
                            kTISPropertyInputSourceType as String: kTISTypeKeyboardInputMethodModeEnabled as String] as CFDictionary
        func source(_ filter: CFDictionary, all: Bool = false) -> TISInputSource? {
            (TISCreateInputSourceList(filter, all)?.takeRetainedValue() as? [TISInputSource])?.first
        }
        let parent = source(parentFilter, all: true)
        let parentWasEnabled = source(parentFilter) != nil
        let modeWasEnabled = source(filter) != nil
        hangul["parentFound"] = parent != nil
        hangul["parentEnabled"] = parentWasEnabled
        hangul["modeEnabled"] = modeWasEnabled
        if let parent, !parentWasEnabled, TISEnableInputSource(parent) != noErr {
            hangul["stage"] = "cannot-enable-parent"
            return
        }
        func finish(_ stage: String) {
            self.hangul["stage"] = stage
            let result = TISSelectInputSource(previous)
            self.after(0.35) {
                let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
                self.hangul["restored"] = result == noErr && PaletteInputSource.id(of: current) == previousID
                @MainActor func restore(_ remaining: Int) {
                    let mode = source(filter)
                    let parent = source(parentFilter)
                    self.hangul["modeAfter"] = mode != nil
                    self.hangul["parentAfter"] = parent != nil
                    let restored = (mode != nil) == modeWasEnabled && (parent != nil) == parentWasEnabled
                    self.hangul["enabledAsBefore"] = restored
                    guard !restored, remaining > 0 else { return }
                    if !modeWasEnabled, let mode {
                        self.hangul["modeDisable"] = Int(TISDisableInputSource(mode))
                    }
                    if !parentWasEnabled, let parent, remaining < 4 {
                        self.hangul["parentDisable"] = Int(TISDisableInputSource(parent))
                    }
                    self.after(0.3) { restore(remaining - 1) }
                }
                restore(4)
            }
        }
        func select(remaining: Int) {
            if let enabled = source(filter) {
                let result = TISSelectInputSource(enabled)
                self.hangul["selectStatus"] = Int(result)
                if result == noErr { self.typeHangul(panel, editor: editor, finish: finish); return }
            }
            guard remaining > 0 else { finish("cannot-select"); return }
            self.after(0.15) { select(remaining: remaining - 1) }
        }
        after(0.35) {
            if source(filter) == nil, TISEnableInputSource(source(filter, all: true) ?? korean) != noErr {
                finish("cannot-enable-mode")
                return
            }
            select(remaining: 8)
        }
    }

    private func typeHangul(_ panel: AOMLauncherPanel, editor: NSTextView, finish: @escaping @MainActor (String) -> Void) {
        // An NSEvent constructed with explicit characters can insert those
        // Latin letters literally. Let the real input context translate raw
        // key codes for 동 through the actual editor. Key-up is not a
        // second text edit, and nothing is posted system-wide.
        let keys: [UInt16] = [14, 4, 2]
        func typeKey(_ index: Int) {
            guard panel.isKeyWindow, panel.firstResponder === editor, panel.queryOwnsEditor,
                  let context = editor.inputContext, context.selectedKeyboardInputSource == self.twoSet else {
                finish("input-source-not-visible-to-field")
                return
            }
            if index < keys.count {
                guard let raw = CGEvent(keyboardEventSource: nil, virtualKey: keys[index], keyDown: true),
                      let event = NSEvent(cgEvent: raw) else { finish("no-key-event"); return }
                editor.keyDown(with: event)
                self.hangul["marked-\(index)"] = editor.hasMarkedText()
                self.hangul["length-\(index)"] = editor.string.utf16.count
                self.after(0.10) {
                    self.hangul["settledMark-\(index)"] = editor.hasMarkedText()
                    self.hangul["settledLength-\(index)"] = editor.string.utf16.count
                    typeKey(index + 1)
                }
                return
            }
            self.after(0.35) {
                let now = panel.queryEditorText
                self.hangul["fieldStillKorean"] = editor.inputContext?.selectedKeyboardInputSource == self.twoSet
                self.hangul["marked"] = now?.marked == true
                self.hangul["queryMatches"] = now?.text == self.hangulQuery
                self.hangul["literalLatin"] = now?.text == "activity 활ehd"
                // Some 2-Set versions update the last syllable in place
                // without marking it. Exercise that real first Return too,
                // but keep the strict marked proof separately required.
                guard now?.text == self.hangulQuery, panel.isKeyWindow,
                      editor.inputContext?.selectedKeyboardInputSource == self.twoSet else {
                    finish("no-matching-query")
                    return
                }
                self.hangul["prepared"] = panel.queryMarker?.prepareReturn?(self.hangulQuery) != nil
                self.press(panel, 36)
                self.after(0.9) {
                    self.hangul["activity"] = AppDelegate.current?.appState?.selectedMainTab == .insights
                    self.hangul["closed"] = !panel.isVisible
                    self.hangul["stillMarked"] = panel.queryEditorText?.marked == true
                    finish("done")
                }
            }
        }
        after(0.85) { typeKey(0) }
    }

    // MARK: Kill Process (7.53.4, Astra)

    /// A test-only /bin/sleep, ended through the real Kill Process screen:
    /// Return asks; a second key down while Return is held, the key repeating,
    /// ⇧Return, ⌘Return and a Return that commits marked (IME) text leave it
    /// running; a plain Return pressed again after Return was let go ends it.
    /// Keys are posted inside AOM (AppKit, SwiftUI's key handling, the field
    /// editor and the key-up monitor are real; the window server's routing
    /// and a real input method are not).
    private var sleeper: Process?
    private var kill: [String: Any] = [:]
    private var killSteps: [[String: Any]] = []

    private func killProbe() {
        inactive["stage"] = "kill"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["120"]
        do { try process.run() } catch { finishKill("no-sleep"); return }
        sleeper = process
        kill["pid"] = Int(process.processIdentifier)
        AOMLauncherController.shared.toggleFromGlobalShortcut()
        guard let panel = AOMLauncherController.shared.previewPanel else { finishKill("no-panel"); return }
        mark("reopen")
        waitForQuery(panel, remaining: 180) {
            self.mark("type kill process")
            self.typeText(panel, "kill process")
            self.after(0.4) {
                self.mark("return to open Kill Process")
                self.press(panel, 36)
                self.after(0.8) {
                    self.kill["screen"] = PaletteRouteModels.previewKillScreen != nil
                    self.mark("type pid")
                    self.typeText(panel, String(process.processIdentifier))
                    self.after(1.6) { self.mark("keys"); self.killKeys(panel) }
                }
            }
        }
    }

    /// Wall-clock time as `log show` prints it, to line steps up with the log.
    private static func clock() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter.string(from: Date())
    }

    private func mark(_ name: String) {
        var marks = kill["marks"] as? [String] ?? []
        marks.append("\(Self.clock()) \(name)")
        kill["marks"] = marks
    }

    private func waitForQuery(_ panel: AOMLauncherPanel, remaining: Int, then work: @escaping @MainActor () -> Void) {
        if panel.alphaValue == 1, !panel.holdsTyping, panel.queryOwnsEditor { work(); return }
        guard remaining > 0 else { finishKill("no-query"); return }
        after(1.0 / 60) { self.waitForQuery(panel, remaining: remaining - 1, then: work) }
    }

    private static let codes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
        "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
        "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, " ": 49,
    ]

    private func typeText(_ panel: AOMLauncherPanel, _ text: String) {
        for character in text { post(panel, String(character), Self.codes[character] ?? 0) }
    }

    private func key(_ panel: AOMLauncherPanel, _ type: NSEvent.EventType, _ code: UInt16,
                     flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
        let text = code == 36 ? "\r" : code == 76 ? "\u{3}" : code == 51 ? "\u{7F}" : ""
        guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                           context: nil, characters: text, charactersIgnoringModifiers: text,
                                           isARepeat: isRepeat, keyCode: code) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// A whole press: down, then up.
    private func press(_ panel: AOMLauncherPanel, _ code: UInt16, flags: NSEvent.ModifierFlags = []) {
        key(panel, .keyDown, code, flags: flags)
        key(panel, .keyUp, code, flags: flags)
    }

    private func sleeperAlive() -> Bool {
        guard let pid = sleeper?.processIdentifier, let info = PaletteProcesses.bsd(pid) else { return false }
        return !info.zombie
    }

    private func record(_ step: String, _ panel: AOMLauncherPanel) {
        let screen = PaletteRouteModels.previewKillScreen
        killSteps.append(["step": step, "at": Self.clock(), "alive": sleeperAlive(), "armed": screen?.killConfirmation.armed != nil,
                          "notice": json(screen?.notice), "text": json(panel.queryEditorText?.text)])
        kill["steps"] = killSteps
    }

    private func killKeys(_ panel: AOMLauncherPanel) {
        let pid = sleeper?.processIdentifier ?? 0
        kill["listed"] = PaletteRouteModels.previewKillScreen?.processes?.contains { $0.pid == pid } == true
        let steps: [(String, @MainActor () -> Void)] = [
            ("return", { self.key(panel, .keyDown, 36) }),
            ("return-still-held", { self.key(panel, .keyDown, 36) }),
            ("return-repeat", { self.key(panel, .keyDown, 36, isRepeat: true) }),
            ("keypad-enter-while-return-held", { self.key(panel, .keyDown, 76) }),
            ("shift-return", {
                self.key(panel, .keyUp, 76)
                self.key(panel, .keyUp, 36)
                self.press(panel, 36, flags: .shift)
            }),
            ("command-return", { self.press(panel, 36, flags: .command) }),
            ("return-commits-marked-text", {
                let editor = panel.firstResponder as? NSTextView
                editor?.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0),
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
                self.kill["markedBeforeReturn"] = editor?.hasMarkedText() == true
                self.press(panel, 36)
            }),
        ]
        func run(_ index: Int) {
            guard index < steps.count else { finalPresses(panel, left: 2); return }
            mark(steps[index].0)
            steps[index].1()
            after(0.4) {
                self.record(steps[index].0, panel)
                // Never go on unless the question names the test process.
                if index == 0 {
                    let armed = PaletteRouteModels.previewKillScreen?.killConfirmation.armed
                    self.kill["armedID"] = self.json(armed)
                    guard armed?.hasPrefix("proc.\(pid).") == true else {
                        PaletteRouteModels.previewKillScreen?.cancelForceQuit()
                        self.closeAfterKill(panel, count: 0, failure: "wrong-row")
                        return
                    }
                }
                run(index + 1)
            }
        }
        run(0)
    }

    /// The marked text step may have changed the search (which withdraws
    /// the question); put the PID back, then plain Returns, each let go.
    private func finalPresses(_ panel: AOMLauncherPanel, left: Int) {
        let pid = String(sleeper?.processIdentifier ?? 0)
        mark("final presses \(left)")
        if left == 2, let text = panel.queryEditorText?.text, text != pid {
            for _ in 0..<(text.count) { press(panel, 51) }
            typeText(panel, pid)
        }
        after(left == 2 ? 0.8 : 0) {
            self.press(panel, 36)
            self.after(0.6) {
                let alive = self.sleeperAlive()
                self.record(alive && left > 1 ? "return-asks-again" : "return-after-release", panel)
                if alive && left > 1 { self.finalPresses(panel, left: left - 1); return }
                self.closeAfterKill(panel, count: 0, failure: nil)
            }
        }
    }

    private func closeAfterKill(_ panel: AOMLauncherPanel, count: Int, failure: String?) {
        mark("esc \(count)")
        guard panel.isVisible, count < 4 else { finishKill(failure); return }
        post(panel, "\u{1B}", 53)
        after(0.4) { self.closeAfterKill(panel, count: count + 1, failure: failure) }
    }

    private func finishKill(_ failure: String?) {
        if let failure { kill["failure"] = failure }
        if let sleeper, sleeper.isRunning { sleeper.terminate() }
        inactive["kill"] = kill
        inactive["stage"] = "done"
    }

    private func json(_ text: String?) -> Any {
        if let text { return text }
        return NSNull()
    }

    private func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { work() } }
    }

    func sameHost(_ panel: AOMLauncherPanel) -> Bool {
        guard let coldContent else { return false }
        return panel === coldPanel && panel.contentView === coldContent
    }
}
#endif
