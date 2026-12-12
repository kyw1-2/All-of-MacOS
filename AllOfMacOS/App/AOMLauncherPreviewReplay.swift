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
            if #available(macOS 14.0, *) { NSApp.yieldActivation(to: finder) }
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
            self.inactive["stage"] = "done"
        }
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
