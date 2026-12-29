import AOMCore
import AppKit
import SwiftUI

/// The borderless panel ⌘K lives in. It can become key (typing, IME) but
/// never main, so it does not take over AOM's window.
final class AOMLauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    weak var queryMarker: LauncherQueryAnchor.Marker?
    let composition = AOMComposition()

    override func resignKey() {
        composition.cancel()
        super.resignKey()
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let previous = firstResponder
        let changed = super.makeFirstResponder(responder)
        if firstResponder !== previous { composition.cancel() }
        return changed
    }

    private var attachedMarker: LauncherQueryAnchor.Marker? {
        guard let marker = queryMarker, marker.window === self, let root = contentView,
              marker.isDescendant(of: root), marker.focus != nil else { return nil }
        return marker
    }

    private var queryField: NSTextField? {
        guard let marker = attachedMarker, let root = contentView else { return nil }
        return LauncherKeyboardHandoff.queryField(in: root, at: marker)
    }

    /// AppKit returns true from makeFirstResponder even when it had to
    /// install the window itself. Only the query's live field editor counts.
    var queryOwnsEditor: Bool {
        guard let editor = firstResponder as? NSTextView, editor.window === self,
              editor.isEditable, let field = queryField else { return false }
        return field.currentEditor() === editor
    }

    /// The query's text and composition as its live editor holds them (nil
    /// when the query does not own the editor).
    var queryEditorText: (text: String, marked: Bool)? {
        guard queryOwnsEditor, let editor = firstResponder as? NSTextView else { return nil }
        return (editor.string, editor.hasMarkedText())
    }

    var readyForPresentation: Bool {
        guard let marker = attachedMarker else { return false }
        return !marker.wantsQuery || queryOwnsEditor
    }

    func focusAttachedQuery() {
        guard let marker = attachedMarker, marker.wantsQuery, attachedSheet == nil,
              NSApp.modalWindow == nil, isKeyWindow else { return }
        if let editor = firstResponder as? NSTextView, editor.isEditable || editor.hasMarkedText() { return }
        marker.focus?()
        if let field = queryField, field.currentEditor() == nil { makeFirstResponder(field) }
    }

    // MARK: Keys typed before the editor is live (7.53)

    /// While true, typing keys that reach the panel before the query's editor
    /// is live are held instead of falling on the hosting view.
    var holdsTyping = false { didSet { if !holdsTyping { early.discard() } } }
    private var early = LauncherEarlyKeys<NSEvent>()
    var heldKeys: [NSEvent] { early.held }
    /// Asks the controller to try focusing the query again.
    var onHeldKey: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown else { super.sendEvent(event); return }
        if !holdsTyping {
            guard event.keyCode == 36 || event.keyCode == 76 else {
                composition.otherKey(marked: (firstResponder as? NSTextView)?.hasMarkedText() == true)
                super.sendEvent(event)
                return
            }
            let editor = firstResponder as? NSTextView
            let marker = attachedMarker
            let launcher = AOMLauncherController.shared
            let presentation = launcher.presentation
            composition.sendReturn(event, editor: editor, source: { editor?.inputContext?.selectedKeyboardInputSource },
                                   ownsQuery: {
                event.window === self && isKeyWindow && isVisible && !holdsTyping && launcher.isVisible
                    && presentation == launcher.presentation && attachedSheet == nil && NSApp.modalWindow == nil
                    && firstResponder === editor && editor?.isFieldEditor == true
                    && attachedMarker === marker && marker?.wantsQuery == true && queryOwnsEditor
            }, prepare: marker?.prepareReturn, native: { super.sendEvent(event) })
            return
        }
        let kind = LauncherKeyboardHandoff.earlyKey(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                                    characters: event.characters)
        if kind == .pass { super.sendEvent(event); return }
        // Only the query's own live editor receives what was typed early.
        let live = queryOwnsEditor
        for key in early.receive(event, kind, editorLive: live) { super.sendEvent(key) }
        if !live && kind != .drop { onHeldKey?() }
    }

    /// The opening is done: stops holding. What was held is typed into the
    /// query only if it owns its live editor now; otherwise it is dropped.
    /// Returns how many keys were typed.
    @discardableResult
    func finishHolding() -> Int {
        let keys = early.finish(editorLive: queryOwnsEditor)
        holdsTyping = false
        for key in keys { super.sendEvent(key) }
        return keys.count
    }

    /// Focus moved away while opening: what was held is not typed anywhere.
    func discardHeldKeys() { early.discard() }
}

/// ⌘K as a launcher of its own (6.5, after Raycast): a floating glass panel
/// in the upper middle of the screen with the pointer, opened from any app by
/// the global shortcut (⌥Space by default), ⌘K in AOM, the menu bar panel or
/// `aom://open-launcher` — without bringing up AOM's main window.
///
/// The app that was in front stays the palette's target (menus, links,
/// window tiling). An action that works on it runs after the panel has gone
/// and that app is active again; actions that open AOM's own windows bring
/// AOM forward instead.
@MainActor
final class AOMLauncherController: NSObject, NSWindowDelegate {
    static let shared = AOMLauncherController()

    /// 7.0: 9 rows of 44 pt, the 56 pt search field and the 38 pt footer;
    /// wide enough for the list and its detail side by side (42 : 58).
    static let size = CGSize(width: 760, height: 500)

    /// 6.7 (report L4): never larger than the screen it opens on, with a
    /// 16 pt margin; the rows scroll.
    static func size(fitting visible: CGRect) -> CGSize {
        CGSize(width: min(size.width, max(360, visible.width - 32)).rounded(),
               height: min(size.height, max(280, visible.height - 32)).rounded())
    }

    /// The size of the panel on screen now.
    private(set) var panelSize = AOMLauncherController.size

    private var panel: AOMLauncherPanel?
    /// 7.37 (C3): this showing's place in AOMOverlayCoordinator.
    private var overlay = AOMOverlayCoordinator.Slot()
    private var clickMonitor: Any?
    private var previousApp: NSRunningApplication?
    /// 8.11 (spec UX-03, R-32): what had the keyboard in AOM's own window
    /// when ⌘K opened the launcher there; a plain close gives it back.
    private var focusReturn: AOMFocusReturn?
    private var invocationApp: NSRunningApplication?
    private var hiding = false
    /// 6.8 (Codex review): bumped by every show, so a close animation that
    /// ends after a new open never hides or empties the new panel.
    private(set) var presentation = 0
    private var keyboardHandoff: LauncherKeyboardHandoff?
    private var activationObserver: NSObjectProtocol?
    private var frontObserver: NSObjectProtocol?
    private var activationExpiry: DispatchWorkItem?
    private var queryCheck: DispatchWorkItem?
    private var handoffClickMonitor: Any?
    private var ownerObserver: NSObjectProtocol?

    /// 7.11 (Raycast's "Pop to Root Search after 90 seconds"): closed without
    /// running anything — focus moved away, a click outside, Esc, the hotkey —
    /// the launcher keeps its screen, search and selection, and opening it
    /// again within this time shows it as it was. Running a row starts fresh.
    static let keepSeconds: TimeInterval = 90
    /// Uptime until which the hidden palette may be shown again as it was.
    private var keptUntil: TimeInterval = 0
    private var teardown: DispatchWorkItem?
    /// A row ran: the next open starts at the root.
    private var startFresh = false

    /// Called when a row's action runs (it closes the launcher on its own way).
    func resetOnNextOpen() { startFresh = true }

    /// Pure: whether a hidden palette comes back as it was.
    static func reusesKept(now: TimeInterval, keptUntil: TimeInterval, hasContent: Bool, startFresh: Bool,
                           initialRoute: Bool, hotkey: Bool) -> Bool {
        hasContent && !startFresh && !initialRoute && !hotkey && now < keptUntil
    }

    /// Keeps the hidden palette for `keepSeconds`, then tears it down (its
    /// queries and timers stop, as a fresh close did through 7.10).
    private func keep(_ panel: AOMLauncherPanel, ticket: Int) {
        teardown?.cancel()
        guard !startFresh else { panel.contentView = nil; startFresh = false; keptUntil = 0; return }
        keptUntil = ProcessInfo.processInfo.systemUptime + Self.keepSeconds
        let work = DispatchWorkItem { [weak self, weak panel] in
            guard let self, let panel, self.presentation == ticket, !panel.isVisible else { return }
            panel.contentView = nil
            self.keptUntil = 0
        }
        teardown = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.keepSeconds, execute: work)
        NotificationCenter.default.post(name: .aomLauncherVisibility, object: nil, userInfo: ["visible": false])
    }

    /// 7.53: the inactive-app preview probe opens the launcher as the global
    /// shortcut does over another app, without the previews' activation.
    static var previewKeepsAppInactive = false
    /// For the preview probe: the panel, if one was made.
    var previewPanel: AOMLauncherPanel? { panel }

    /// The app that was in front when the launcher opened (paste targets, "except" lists).
    var frontApp: NSRunningApplication? { previousApp.flatMap { $0.isTerminated ? nil : $0 } }

    var isVisible: Bool { panel?.isVisible == true && !hiding }

    /// The way back to an AOM that comes forward with its launcher. The panel
    /// takes the keys by itself, over a pinned window's app too (9.2): a pin no
    /// longer brings its app forward while the launcher is up.
    static var activatesApp: Bool { UserDefaults.standard.bool(forKey: "AOMLauncherActivatesApp") }

    /// 7.42.3: one level above `.floating`, where pinned windows float, so a
    /// pin that appears while the launcher is open never covers it.
    static let panelLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)

    func toggle() { isVisible ? dismiss(restoringFocus: true) : show() }

    /// The Carbon callback and isolated global-entry preview enter here.
    /// A menu/URL open also requests typing; an invisible row hotkey does not.
    func toggleFromGlobalShortcut() {
        if isVisible { dismiss(restoringFocus: true) }
        else { show(initialRoute: nil, entry: .globalShortcut) }
    }

    /// 6.11: opens straight on a screen (System Tools' Kill Apps…).
    func show(route: PaletteRoute) {
        if isVisible { dismiss(restoringFocus: false) }
        show(initialRoute: route)
    }

    func show() { show(initialRoute: nil) }

    /// The launcher with `query` already typed (a fresh screen, never the kept one).
    func show(query: String) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { show(); return }
        show(initialRoute: nil, initialQuery: text)
    }

    /// 7.2: a launcher hotkey (⌘K › Set Hotkey…). An app opens at once; any
    /// other row is found by a launcher that stays invisible unless the row
    /// opens a screen (or can't be found), so a command runs without a flash.
    func run(_ hotkey: PaletteHotkey) {
        // 7.10: Menu Bar › Hotkeys run without the launcher.
        if hotkey.itemID.hasPrefix(MenuBarHotkeys.prefix) { MenuBarHotkeys.fire(hotkey); return }
        // 9.4: the everyday tools too.
        if let command = EverydayCommand(itemID: hotkey.itemID) { command.run(); return }
        if hotkey.itemID.hasPrefix("app.") {
            let url = URL(fileURLWithPath: String(hotkey.itemID.dropFirst("app.".count)))
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
                return
            }
        }
        if isVisible { hideImmediatelyForHandoff() }
        show(initialRoute: nil, runItem: hotkey, entry: .hiddenCommand)
    }

    /// Fades in a launcher opened invisibly for a hotkey.
    func reveal() {
        guard let panel, panel.isVisible, !hiding, panel.alphaValue < 1 else { return }
        PaletteInputSource.switchToEnglish()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = QuickCommandPalette.reducesMotion ? 0.05 : 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func show(initialRoute: PaletteRoute?, runItem: PaletteHotkey? = nil, initialQuery: String? = nil,
                      entry: LauncherKeyboardHandoff.Entry = .open) {
        guard !isVisible, let appState = AppDelegate.current?.appState ?? AppState.current else { return }
        let settleMainWindow = AOMOverlayActivation.beginLauncherWindowTransition()
        defer { settleMainWindow() }
        // 7.0: one floating surface at a time — the shelf, the menu bar
        // panel, the switcher or the drop shelf goes before the launcher comes.
        AOMOverlayCoordinator.shared.present(.launcher, dismiss: { [weak self] in self?.hideImmediatelyForHandoff() }) { [weak self] in
            self?.overlay.hold($0)
        }
        presentation &+= 1
        hiding = false
        let oldTarget = frontApp
        let own = ProcessInfo.processInfo.processIdentifier
        let origin = NSWorkspace.shared.frontmostApplication
        invocationApp = origin.flatMap { $0.processIdentifier == own ? nil : $0 }
        focusReturn = invocationApp == nil ? AOMFocusReturn.capture(AOMOverlayActivation.keyWindow) : nil
        if let front = invocationApp {
            previousApp = front
        } else {
            previousApp = PaletteSession.previousApp()
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        // The isolated global-reopen fixture has no preceding user app.
        // A stable, nonprivate stand-in exercises the real same-target guard
        // instead of accidentally testing the fresh path twice.
        if PresetManager.isUIPreview, entry == .globalShortcut,
           ProcessInfo.processInfo.arguments.contains("--aom-preview-launcher-reopen") {
            previousApp = NSRunningApplication.current
        }
#endif
        // 7.53: the nonactivating panel takes the keys without activating
        // AOM (Raycast, Alfred). Activation stays only behind the legacy
        // setting, and never decides whether the launcher appears.
        // Isolated previews activate so their window state is deterministic.
        if entry.requestsTyping && !NSApp.isActive && (Self.activatesApp || (PresetManager.isUIPreview && !Self.previewKeepsAppInactive)) {
            AOMOverlayActivation.activateForOverlay(holdsReopen: false)
        }
        let panel = panelForOpen(entry: entry)
        if entry.requestsTyping {
            // Take the keyboard before the content is built: keys typed from
            // here on reach the panel, which holds them for the query.
            panel.alphaValue = 0
            panel.holdsTyping = true
            panel.makeKeyAndOrderFront(nil)
        }
        panelSize = Self.size(fitting: Self.screenUnderPointer()?.visibleFrame ?? CGRect(origin: .zero, size: Self.size))
        teardown?.cancel()
        teardown = nil
        // A menu command and Copy Link belong to the app that opened the panel.
        if let oldTarget, oldTarget == frontApp, !oldTarget.isTerminated,
           Self.reusesKept(now: ProcessInfo.processInfo.systemUptime, keptUntil: keptUntil, hasContent: panel.contentView != nil,
                           startFresh: startFresh, initialRoute: initialRoute != nil || initialQuery != nil, hotkey: runItem != nil) {
            // The screen as it was left (7.11).
            if PresetManager.isUIPreview { NSLog("AOM launcher: shown again as it was") }
            panel.contentView?.frame = NSRect(origin: .zero, size: panelSize)
            panel.appearance = AOMLauncherAppearance.shared.shown.appearance
            place(panel)
            if let contentHeight { fitContent(contentHeight) }
            panel.alphaValue = 0
            acquireKeyboard(panel, origin: origin?.processIdentifier, kept: true, entry: entry)
            return
        }
        startFresh = false
        keptUntil = 0
        let presented = Binding<Bool>(get: { [weak self] in self?.isVisible ?? false },
                                      set: { [weak self] open in if !open { self?.dismiss(restoringFocus: true) } })
        let root = AOMLauncherThemedRoot(appAccent: appState.accentColorChoice.color) {
            QuickCommandPalette(isPresented: presented, host: .launcher, initialRoute: initialRoute, runItem: runItem,
                                initialQuery: initialQuery)
                .environmentObject(appState)
        }
        contentHeight = nil
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: panelSize)
        panel.contentView = hosting
        panel.appearance = AOMLauncherAppearance.shared.shown.appearance
        place(panel)
        panel.alphaValue = 0
        if entry.requestsTyping {
            acquireKeyboard(panel, origin: origin?.processIdentifier, kept: false, entry: entry)
            return
        }
        // Preserve the legacy activation preference for a hidden result
        // hotkey. It never waits for, or probes, a text field.
        if !NSApp.isActive && (Self.activatesApp || PresetManager.isUIPreview) {
            AOMOverlayActivation.activateForOverlay(holdsReopen: false)
        }
        panel.makeKeyAndOrderFront(nil)
        watchClicksOutside()
    }

    /// Hides the panel; with `restoringFocus` the app that was in front is
    /// activated again before `then` runs, so window and menu actions reach it.
    func dismiss(restoringFocus: Bool, then: (() -> Void)? = nil) {
        // A second activation while fading must not bypass the pending
        // dismissal and run against the launcher or run the command twice.
        guard !hiding else { return }
        LauncherQuickLook.shared.close()
        guard let panel, panel.isVisible else {
            overlay.release()
            then?(); return
        }
        hiding = true
        endKeyboardHandoff()
        stopWatchingClicks()
        // 7.8: a theme only tried on in the Theme screen isn't kept.
        AOMLauncherAppearance.shared.preview(nil)
        // The input source comes back only on a plain cancel to the app you
        // were in; an action may open another app, which keeps English.
        let restoresInput = restoringFocus && then == nil
        // 7.40.2: …but the app's own input source rule then applies again.
        if !restoresInput { PaletteInputSource.forget(toApp: true) }
        let ticket = presentation
        // Cancelling a launcher opened inside AOM must not activate an app
        // merely because it was the previous target of launcher commands.
        let target = restoringFocus ? (then == nil ? invocationApp : previousApp) : nil
        let inputOwner = invocationApp?.processIdentifier ?? ProcessInfo.processInfo.processIdentifier
        let giveBack = restoringFocus && then == nil && invocationApp == nil ? focusReturn : nil
        focusReturn = nil
        let finish: @MainActor () -> Void = { [weak self] in
            // Reopened during the fade: the new panel stays, and the
            // action meant for the app behind it is dropped (7.69,
            // Ghidra spec #2) — it would land in the launcher instead.
            guard self?.presentation == ticket else { return }
            let settleMainWindow = AOMOverlayActivation.beginLauncherWindowTransition()
            defer { settleMainWindow() }
            // 9.0-t: the app the keys go back to comes forward first. With
            // AOM still active, AppKit would hand them to its next window,
            // the main one, and raise it.
            if let target, !target.isTerminated,
               Self.shouldActivateOnDismiss(target: target.processIdentifier,
                                            front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                            own: ProcessInfo.processInfo.processIdentifier, runningAction: then != nil) {
                if NSApp.isActive { NSApp.yieldActivation(to: target) }
                target.activate(options: [])
            }
            panel.orderOut(nil)
            // 7.37 (C3): Esc, a click outside or an action ends the
            // showing here; during the fade another surface still hides
            // the panel at once.
            self?.overlay.release()
            panel.alphaValue = 1
            // 7.11: a plain close keeps the palette for a while (Raycast);
            // after an action, or once the time is up, it is torn down
            // and its Spotlight queries and menu reads stop.
            if then == nil, let self { self.keep(panel, ticket: ticket) } else {
                panel.contentView = nil
                self?.startFresh = false
                self?.keptUntil = 0
            }
            self?.hiding = false
#if DEBUG || AOM_INTERNAL_PREVIEWS
            if PresetManager.isUIPreview { AOMLauncherPreviewReplay.shared.didDismiss(panel, ticket: ticket) }
#endif
            // 8.11 (UX-03): opened inside AOM — the field, row or
            // control that had the keyboard gets it back, with its caret.
            giveBack?.restore()
            if restoresInput {
                // After the app has the keyboard again: switching while the
                // panel still resigns can change only the menu bar's flag.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    guard self?.presentation == ticket else { return }
                    if NSWorkspace.shared.frontmostApplication?.processIdentifier == inputOwner {
                        PaletteInputSource.restore()
                    } else {
                        PaletteInputSource.forget(toApp: true)
                    }
                }
            }
            if let then { self?.run(then, in: target, ticket: ticket) }
        }
        // 9.5.3: a chosen row is waited for, so the launcher is gone with the
        // key. It faded for 0.08 s first and the row waited 0.06 s more.
        guard then == nil else {
            panel.alphaValue = 0
            // Not in the key's own event: what is torn down may be handling it.
            DispatchQueue.main.async { MainActor.assumeIsolated { finish() } }
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.08
            panel.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { finish() } })
    }

    /// Runs a chosen row once the panel is off the screen and the app it is
    /// meant for is in front.
    private func run(_ action: @escaping () -> Void, in target: NSRunningApplication?, ticket: Int, waited: TimeInterval = 0) {
        guard presentation == ticket else { return }
        guard let wait = Self.settleWait(isInFront: target.map { ClipboardStackPasteMonitor.isFrontmost($0) } ?? true, waited: waited) else { return action() }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            MainActor.assumeIsolated { self?.run(action, in: target, ticket: ticket, waited: waited + wait) }
        }
    }

    /// Pure: how long a chosen row waits on, nil when it can run. Two frames,
    /// in which macOS takes the panel off the screen and gives the keyboard
    /// back; more only while its app isn't in front yet, 0.06 s at most.
    nonisolated static func settleWait(isInFront: Bool, waited: TimeInterval) -> TimeInterval? {
        if waited < 0.03 { return 0.034 }
        return isInFront || waited >= 0.058 ? nil : 0.013
    }

    static func shouldActivateOnDismiss(target: pid_t, front: pid_t?, own: pid_t, runningAction: Bool) -> Bool {
        // The nonactivating panel often leaves its target in front already.
        // Never activate ourselves or steal focus from a newly chosen app on cancel.
        target != own && target != front && (runningAction || front == own)
    }

    /// 7.0: for AOMOverlayCoordinator. Hides the panel now, without the
    /// fade and without giving the previous app its focus back: another
    /// AOM surface is taking over, and a late fade-out completion activating
    /// the old app would steal that surface's keyboard.
    func hideImmediatelyForHandoff() {
        endKeyboardHandoff()
        overlay.release()
        guard let panel, panel.isVisible else { return }
        let settleMainWindow = AOMOverlayActivation.beginLauncherWindowTransition()
        defer { settleMainWindow() }
        // A fade already running ends on an old ticket and does nothing.
        presentation &+= 1
        hiding = false
        stopWatchingClicks()
        AOMLauncherAppearance.shared.preview(nil)
        PaletteInputSource.forget()
        panel.orderOut(nil)
        panel.alphaValue = 1
        // Another AOM surface took over: kept too, like a plain close (7.11).
        keep(panel, ticket: presentation)
    }

    /// 7.8: the theme's appearance on the panel, so the launcher ink and
    /// every system colour inside resolve light or dark for it (live while
    /// arrowing through the theme screen).
    func applyAppearance() {
        let look = AOMLauncherAppearance.shared
        panel?.appearance = look.shown.appearance
        panel?.invalidateShadow()
    }

    /// 7.36 (§15): after the drawn launcher grows or shrinks inside the
    /// panel, its shadow is taken again from the new outline.
    func refreshShadow() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.panel?.invalidateShadow() }
    }

    // The nonactivating style affects keyboard routing at construction.
    // Never toggle the style on a live/cached panel. A kept shortcut panel
    // can be reused on the next shortcut, including after a quick dismissal.
    private func panelForOpen(entry: LauncherKeyboardHandoff.Entry) -> AOMLauncherPanel {
        let style = entry.style
        if let panel {
            if panel.styleMask.contains(.nonactivatingPanel) == style.contains(.nonactivatingPanel) { return panel }
            panel.delegate = nil
            panel.orderOut(nil)
            panel.contentView = nil
        }
        let panel = AOMLauncherPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                                     styleMask: style,
                                     backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = Self.panelLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        AOMHUDWindow.configure(panel)
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovableByWindowBackground = false
        panel.title = "All of MacOS Launcher"
        panel.delegate = self
        self.panel = panel
        return panel
    }

    /// Stage at zero opacity. The active app, key panel and attached query
    /// editor all have to agree before we present a place to type.
    private func acquireKeyboard(_ panel: AOMLauncherPanel, origin: pid_t?, kept: Bool,
                                 entry: LauncherKeyboardHandoff.Entry) {
        // Keys held since the shortcut belong to this opening.
        endKeyboardHandoff(dropsHeldKeys: false)
        let ticket = presentation
        keyboardHandoff = LauncherKeyboardHandoff(ticket: ticket, origin: origin, kept: kept, entry: entry)
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.advanceKeyboardHandoff(ticket) }
        }
        frontObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.advanceKeyboardHandoff(ticket) }
        }
        // An expiry reveals a panel that has the key (its query not proven
        // live yet); only a panel that never got the key is closed.
        let expiry = DispatchWorkItem { [weak self] in self?.advanceKeyboardHandoff(ticket, expired: true) }
        activationExpiry = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: expiry)
        panel.holdsTyping = true
        panel.onHeldKey = { [weak self] in self?.advanceKeyboardHandoff(ticket) }
        watchClicksOutside()
        // A click in another AOM window also cancels a pending launch.
        handoffClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self, weak panel] event in
            MainActor.assumeIsolated {
                if let self, self.keyboardHandoff?.ticket == ticket, event.window !== panel {
                    self.hideImmediatelyForHandoff()
                }
            }
            return event
        }
        // Give AppKit a key destination immediately, even while activation
        // is in flight. If activation chose another AOM window, the handoff
        // will reassert the intended panel once, not on every key change.
        panel.makeKeyAndOrderFront(nil)
        advanceKeyboardHandoff(ticket)
    }

    private func advanceKeyboardHandoff(_ ticket: Int, expired: Bool = false) {
        guard let panel, var request = keyboardHandoff, request.ticket == ticket, presentation == ticket else { return }
        // An inactive app's NSApp.keyWindow can be nil while its
        // nonactivating panel is key: the panel's own state is the answer.
        let step = request.step(current: presentation, own: ProcessInfo.processInfo.processIdentifier,
                                front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                ownsKey: panel.isKeyWindow,
                                queryReady: panel.readyForPresentation,
                                blocked: hiding || panel.attachedSheet != nil || NSApp.modalWindow != nil,
                                expired: expired)
        keyboardHandoff = request
        switch step {
        case .wait: return
        case .makeKey:
            panel.makeKeyAndOrderFront(nil)
            advanceKeyboardHandoff(ticket)
        case .focusQuery:
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.focusAttachedQuery()
            scheduleQueryCheck(ticket, immediate: panel.readyForPresentation)
        case .reveal:
            if !request.prepared {
                // Kept-view refresh and an input-source switch can both
                // change the editor. Verify again after they have landed.
                request.prepared = true
                keyboardHandoff = request
                if (panel.firstResponder as? NSTextView)?.hasMarkedText() != true {
                    PaletteInputSource.switchToEnglish()
                }
                NotificationCenter.default.post(name: .aomLauncherVisibility, object: panel,
                                                userInfo: ["visible": true, "kept": request.kept])
                scheduleQueryCheck(ticket, immediate: true)
                return
            }
            if presentation == ticket && !hiding { panel.alphaValue = 1 }
            // Showing and typing are separate: what was typed since the
            // shortcut goes into the query only if it owns its live editor.
            // 7.53.6 (Astra 7.53.5 review): shown by the deadline with the
            // query not live yet, the panel keeps holding and keeps asking
            // the query for the keys a little longer, then says so if they
            // never got there — an empty search must not look like success.
            if panel.queryOwnsEditor {
                panel.finishHolding()
                endKeyboardHandoff()
            } else {
                endKeyboardHandoff(dropsHeldKeys: false)
                holdUntilQueryIsLive(panel, ticket: ticket, tries: 0)
            }
            // A floating panel can stay on screen after deactivation even
            // if AppKit never calls windowDidResignKey. Never leave a
            // visible search field over another app that now has the keys.
            ownerObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: NSApp, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.presentation == ticket, !self.showingToolAlert,
                          self.panel?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
                    self.dismiss(restoringFocus: false)
                }
            }
            if presentation == ticket && !hiding {
#if DEBUG || AOM_INTERNAL_PREVIEWS
                if PresetManager.isUIPreview { AOMLauncherPreviewReplay.shared.presented(panel, request: request) }
#endif
            }
        case .cancel:
#if DEBUG || AOM_INTERNAL_PREVIEWS
            if PresetManager.isUIPreview, request.entry == .globalShortcut {
                AOMLauncherPreviewReplay.shared.cancelled(expired: expired)
            }
#endif
            hideImmediatelyForHandoff()
        }
    }

    /// 7.53.6: polls for the query's live editor after a deadline reveal,
    /// for at most `LauncherKeyboardHandoff.lateHoldTries` frames. Keys typed
    /// meanwhile stay held (and go in at once when the editor goes live);
    /// nothing is ever sent back to the app behind.
    private func holdUntilQueryIsLive(_ panel: AOMLauncherPanel, ticket: Int, tries: Int) {
        guard presentation == ticket, self.panel === panel, panel.holdsTyping, !hiding else { return }
        let live = panel.queryOwnsEditor
        guard live || tries >= LauncherKeyboardHandoff.lateHoldTries else {
            if panel.isKeyWindow { panel.focusAttachedQuery() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self, weak panel] in
                guard let self, let panel else { return }
                self.holdUntilQueryIsLive(panel, ticket: ticket, tries: tries + 1)
            }
            return
        }
        let held = panel.heldKeys.count
        let typed = panel.finishHolding()
        if let text = LauncherKeyboardHandoff.lateHoldNotice(dropped: held - typed, editorLive: live) {
            NotificationCenter.default.post(name: .aomLauncherTypingNotice, object: panel, userInfo: ["text": text])
        }
    }

    /// Later turns may attach a SwiftUI control. A delayed probe only
    /// runs while the same panel still has the key, never to raise it.
    private func scheduleQueryCheck(_ ticket: Int, immediate: Bool) {
        guard queryCheck == nil, keyboardHandoff?.ticket == ticket else { return }
        let check = DispatchWorkItem { [weak self] in
            guard let self, self.keyboardHandoff?.ticket == ticket else { return }
            self.queryCheck = nil
            guard let panel = self.panel, panel.isKeyWindow else { return }
            self.advanceKeyboardHandoff(ticket)
        }
        queryCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediate ? 0 : 1.0 / 60), execute: check)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let ticket = keyboardHandoff?.ticket, let window = notification.object as? NSWindow,
              window === panel else { return }
        // AppKit may publish its key-window pointer after the delegate call.
        DispatchQueue.main.async { [weak self] in self?.advanceKeyboardHandoff(ticket) }
    }

    private func endKeyboardHandoff(dropsHeldKeys: Bool = true) {
        keyboardHandoff = nil
        // Revealed: already released. Cancelled or closed: dropped.
        if dropsHeldKeys { panel?.holdsTyping = false }
        panel?.onHeldKey = nil
        queryCheck?.cancel()
        queryCheck = nil
        if let handoffClickMonitor { NSEvent.removeMonitor(handoffClickMonitor); self.handoffClickMonitor = nil }
        if let ownerObserver { NotificationCenter.default.removeObserver(ownerObserver); self.ownerObserver = nil }
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        if let frontObserver { NSWorkspace.shared.notificationCenter.removeObserver(frontObserver) }
        activationObserver = nil
        frontObserver = nil
        activationExpiry?.cancel()
        activationExpiry = nil
    }

    /// Upper middle of the screen with the pointer (Raycast's place).
    static func frame(on visible: CGRect) -> CGRect {
        let size = size(fitting: visible)
        let x = min(max(visible.minX, visible.midX - size.width / 2), visible.maxX - size.width)
        let y = max(visible.minY, visible.maxY - size.height - min(max(64, visible.height * 0.16),
                                                                    max(0, visible.height - size.height)))
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    private static func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.containing(mouse)
    }

    private var contentHeight: CGFloat?

    static func fittingFrame(_ frame: CGRect, content: CGFloat, maximum: CGFloat) -> CGRect {
        let height = min(maximum, max(1, content.rounded(.up)))
        return CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }

    func fitContent(_ height: CGFloat) {
        guard let panel else { return }
        contentHeight = height
        let frame = Self.fittingFrame(panel.frame, content: height, maximum: panelSize.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        refreshShadow()
    }

    private func place(_ panel: NSPanel) {
        guard let visible = Self.screenUnderPointer()?.visibleFrame else { return }
        panel.setFrame(Self.frame(on: visible), display: true)
    }

    private func watchClicksOutside() {
        stopWatchingClicks()
        // Clicks in other apps; that app comes forward by itself.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss(restoringFocus: false) }
        }
    }

    private func stopWatchingClicks() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
    }

    private var showingToolAlert = false

    func withModalInteraction<T>(_ action: () -> T) -> T {
        guard isVisible, panel?.isKeyWindow == true else { return action() }
        showingToolAlert = true
        defer {
            showingToolAlert = false
            if isVisible { panel?.makeKey() }
        }
        return action()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel else { return }
        // While activation settles, AppKit may briefly choose the main
        // window. Re-check ownership instead of closing an invisible panel;
        // a third app, a sheet or a deliberate click still cancels.
        if let ticket = keyboardHandoff?.ticket {
            // Keys typed before focus moved are not typed anywhere later.
            panel?.discardHeldKeys()
            DispatchQueue.main.async { [weak self] in self?.advanceKeyboardHandoff(ticket) }
            return
        }
        // A sheet of the palette (Quicklinks, Link Rules) takes key on purpose.
        guard isVisible, !showingToolAlert, panel?.attachedSheet == nil, !PresetManager.isUIPreview else { return }
        dismiss(restoringFocus: false)
    }
}

/// 7.8: the launcher's root — the theme's accent (or the app's) for tints,
/// re-read when the theme changes while the panel is open.
struct AOMLauncherThemedRoot<Content: View>: View {
    let appAccent: Color
    @ViewBuilder let content: () -> Content
    @ObservedObject private var look = AOMLauncherAppearance.shared

    var body: some View {
        let accent = look.shown.accentColor ?? appAccent
        content()
            .accentColor(accent)
            .tint(accent)
    }
}

extension Notification.Name {
    /// 7.11: the launcher was hidden (kept) or shown again as it was; userInfo["visible"].
    static let aomLauncherVisibility = Notification.Name("AOMLauncherVisibility")
    /// 7.53.6: the launcher appeared but its search never took the keys;
    /// userInfo["text"] says so in the launcher.
    static let aomLauncherTypingNotice = Notification.Name("AOMLauncherTypingNotice")
}

/// 8.11 (spec UX-03, R-32): the responder that had the keyboard in one of
/// AOM's own windows, held weakly. Restored only while that window is still
/// on screen, AOM is active and nothing else took the keyboard meanwhile;
/// it never activates AOM or another app.
@MainActor
struct AOMFocusReturn {
    weak var window: NSWindow?
    weak var responder: NSResponder?
    /// A text field's caret (the field editor's selection).
    var selection: NSRange?

    static func capture(_ window: NSWindow?) -> AOMFocusReturn? {
        guard let window, !(window is NSPanel), window.isVisible else { return nil }
        let first = window.firstResponder
        // A text field is edited through the window's field editor: keep
        // the field itself and the caret, not the shared editor.
        if let editor = first as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSView {
            return AOMFocusReturn(window: window, responder: field, selection: editor.selectedRange())
        }
        if let text = first as? NSTextView {
            return AOMFocusReturn(window: window, responder: text, selection: text.selectedRange())
        }
        guard let first, first !== window else { return nil }
        return AOMFocusReturn(window: window, responder: first, selection: nil)
    }

    /// Pure: whether giving focus back is safe now.
    static func canRestore(windowVisible: Bool, appActive: Bool, responderInWindow: Bool) -> Bool {
        windowVisible && appActive && responderInWindow
    }

    func restore() {
        guard let window, let responder else { return }
        let inWindow = (responder as? NSView)?.window === window
        guard Self.canRestore(windowVisible: window.isVisible, appActive: NSApp.isActive, responderInWindow: inWindow) else { return }
        if !window.isKeyWindow { window.makeKey() }
        guard window.firstResponder !== responder else { return }
        guard window.makeFirstResponder(responder) else { return }
        if let selection {
            let editor = (window.firstResponder as? NSTextView) ?? (responder as? NSTextView)
            if let editor, NSMaxRange(selection) <= (editor.string as NSString).length {
                editor.setSelectedRange(selection)
            }
        }
    }
}
