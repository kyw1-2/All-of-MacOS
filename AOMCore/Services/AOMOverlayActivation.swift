import AppKit

/// How AOM comes forward for a window of its own (a question, a file picker, the
/// capture editor, Settings) while its main window stays where it is.
///
/// macOS raises an app's main window by itself when the app comes forward, and
/// again when the last window that had the keys closes. `AOMStandIn` takes the
/// main window's place in both moments, so everything here brings it first. Show
/// a window with `present`, ask with `runModal`, open a file picker with `begin`.
public enum AOMOverlayActivation {
    /// A nonactivating panel is not counted as a visible NSWindow in an
    /// AppKit reopen event. Protect only the brief order/key handoff, not
    /// the entire time since the launcher was last used.
    struct LauncherReopenGate {
        static let settlingTime: TimeInterval = 0.30
        private(set) var generation: UInt64 = 0
        private var inHandoff = false
        private var until: TimeInterval = 0

        mutating func begin() -> UInt64 {
            generation &+= 1
            inHandoff = true
            return generation
        }

        /// A cold panel may spend longer than this deadline constructing its
        /// host. Start the settling clock only after the matching handoff.
        @discardableResult
        mutating func finish(_ ticket: UInt64, now: TimeInterval) -> Bool {
            guard inHandoff, generation == ticket else { return false }
            inHandoff = false
            until = now + Self.settlingTime
            return true
        }

        mutating func cancel() {
            generation &+= 1
            inHandoff = false
            until = 0
        }

        func suppressesReopen(now: TimeInterval) -> Bool { inHandoff || now < until }
    }

    private static var launcherGate = LauncherReopenGate()
    private static var explicitMainWindowRequest: UInt64 = 0
    private static weak var registeredMainWindow: NSWindow?

    /// `AppDelegate` registers the window it manages so the guard never guesses.
    public static func registerMainWindow(_ window: NSWindow?) {
        registeredMainWindow = window
    }

    /// The window a capture or overlay must never raise.
    public static var mainWindow: NSWindow? {
        if let window = registeredMainWindow { return window }
        return NSApp.windows.first { !($0 is NSPanel) && $0.canBecomeMain }
    }

    /// The window of AOM's that has the keys, for a sheet to belong to or to
    /// get them back; never the stand-in, which nobody sees. `NSApp.keyWindow`
    /// can be nil while a panel has them over another app.
    @MainActor
    public static var keyWindow: NSWindow? {
        ([NSApp.keyWindow].compactMap { $0 } + NSApp.windows.filter(\.isKeyWindow))
            .first { $0.isVisible && !AOMStandIn.shared.owns($0) }
    }

    /// Opening AOM again (Finder, Spotlight, `open`) must not bring the main
    /// window up while a capture or an overlay is at work.
    private static var suppressReopenUntil: Date = .distantPast

    /// An overlay that takes typing is up. The island, a pin or a card has no
    /// keys, so it holds nothing off.
    @MainActor
    private static var overlayHasKeys: Bool {
        NSApp.windows.contains {
            $0 is NSPanel && $0.isVisible && $0.isKeyWindow && $0.level.rawValue >= NSWindow.Level.floating.rawValue
                && !AOMStandIn.shared.owns($0)
        }
    }

    /// Pure decision for the reopen handler. A main window that is open behind
    /// other apps comes forward too: AOM was opened to see it.
    static func shouldShowMainWindowOnReopen(overlayHasKeys: Bool, suppressUntil: Date, now: Date = Date()) -> Bool {
        !overlayHasKeys && now >= suppressUntil
    }

    /// Called by the reopen handler; never raises the main window mid-capture.
    public static func shouldHandleReopen() -> Bool {
        MainActor.assumeIsolated {
            !launcherGate.suppressesReopen(now: ProcessInfo.processInfo.systemUptime)
                && shouldShowMainWindowOnReopen(overlayHasKeys: overlayHasKeys, suppressUntil: suppressReopenUntil)
        }
    }

    /// Arm before making/removing the launcher's key panel; call the result
    /// right after.
    @MainActor
    public static func beginLauncherWindowTransition() -> @MainActor () -> Void {
        let ticket = launcherGate.begin()
        return { launcherGate.finish(ticket, now: ProcessInfo.processInfo.systemUptime) }
    }

    /// Before every opening the person asks for: from here on the main window
    /// is theirs, and nothing holds it back.
    @MainActor
    public static func noteExplicitMainWindowOpen() {
        unveilMainWindow()
        explicitMainWindowRequest &+= 1
        launcherGate.cancel()
        AOMStandIn.shared.mainWindowAsked()
    }

    /// 6.8: a capture starts without touching AOM's windows, so AOM itself
    /// can be captured (the user asked for it) and nothing vanishes when the
    /// shortcut is pressed. Only a Dock reopen is held off meanwhile.
    public static func beginCapture() {
        MainActor.assumeIsolated { suppressReopenUntil = Date().addingTimeInterval(3) }
    }

    /// Brings AOM forward for a window other than its main one, which stays
    /// where it is: closed, or open behind the app at work. `patience`: how long
    /// the window may take to show.
    public static func activateForOverlay(holdsReopen: Bool = true, patience: TimeInterval = AOMStandIn.ownPatience) {
        MainActor.assumeIsolated {
            if holdsReopen { suppressReopenUntil = Date().addingTimeInterval(3) }
            AOMStandIn.shared.come(patience: patience)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// 8.12.1 ("the main window pops up after a capture"): the View menu's page
    /// shortcuts (⌘1–⌘9, ⌥⌘1–⌥⌘9) and Back/Forward (⌘[ ⌘]) open the main
    /// window. After a capture AOM keeps the keyboard for its Quick Access card
    /// (or another overlay), so a ⌘1 or ⌘[ meant for the browser underneath
    /// reached AOM's menu and raised the main window. A key equivalent runs
    /// only while the main window, or another ordinary AOM window, is key;
    /// a choice made with the pointer in AOM's menu bar always runs.
    public static func allowsMainWindowMenuCommand(fromKeyEvent: Bool, keyWindowIsMain: Bool,
                                                   hasKeyWindow: Bool, keyWindowIsPanel: Bool) -> Bool {
        guard fromKeyEvent else { return true }
        if keyWindowIsMain { return true }
        return hasKeyWindow && !keyWindowIsPanel
    }

    /// The live check for `allowsMainWindowMenuCommand`.
    @MainActor
    public static func mainWindowMenuCommandAllowed() -> Bool {
        let key = NSApp.keyWindow
        return allowsMainWindowMenuCommand(
            fromKeyEvent: NSApp.currentEvent?.type == .keyDown,
            keyWindowIsMain: key != nil && key === mainWindow,
            hasKeyWindow: key != nil,
            keyWindowIsPanel: key is NSPanel)
    }

    // MARK: One way up, one way back (9.0-t)

    /// Pure: whether a window may make AOM the front app when it shows. A
    /// panel that takes the keys by itself leaves the app at work in front
    /// (Capso, AltTab, Homerow and Shortcat show theirs so); an editor, an
    /// alert or a file picker needs AOM's menus, so AOM comes forward.
    public static func activatesApp(isPanel: Bool, styleMask: NSWindow.StyleMask) -> Bool {
        !(isPanel && styleMask.contains(.nonactivatingPanel))
    }

    /// Shows a window over the app at work, with the keys. When it closes,
    /// Esc included, they go back to the app it took them from.
    public static func present(_ window: NSWindow) {
        MainActor.assumeIsolated {
            if activatesApp(isPanel: window is NSPanel, styleMask: window.styleMask) {
                activateForOverlay()
                window.makeKeyAndOrderFront(nil)
            } else {
                window.orderFrontRegardless()
                window.makeKey()
            }
        }
    }

    /// Asks over the app at work. After the answer the keys go back to the
    /// window that asked, or to that app.
    @discardableResult
    public static func runModal(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApplication.ModalResponse(rawValue: MainActor.assumeIsolated {
            let asker = keyWindow
            activateForOverlay()
            let answer = alert.runModal().rawValue
            handBack(to: asker, from: alert.window)
            return answer
        })
    }

    /// The same for a file picker (a save panel is an open panel's parent).
    @discardableResult
    public static func runModal(_ panel: NSSavePanel) -> NSApplication.ModalResponse {
        NSApplication.ModalResponse(rawValue: MainActor.assumeIsolated {
            let asker = keyWindow
            activateForOverlay()
            let answer = panel.runModal().rawValue
            handBack(to: asker, from: panel)
            return answer
        })
    }

    /// A file picker that doesn't stop AOM; `done` runs once the keys are back.
    public static func begin(_ panel: NSSavePanel, _ done: @escaping (NSApplication.ModalResponse) -> Void) {
        MainActor.assumeIsolated {
            weak var asker = keyWindow
            activateForOverlay()
            panel.begin { response in
                MainActor.assumeIsolated { handBack(to: asker, from: panel) }
                done(response)
            }
        }
    }

    /// The same as a sheet of the window that has the keys, if one has.
    public static func beginSheet(_ panel: NSSavePanel, _ done: @escaping (NSApplication.ModalResponse) -> Void) {
        MainActor.assumeIsolated {
            if let window = keyWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { begin(panel, done) }
        }
    }

    @MainActor
    private static func handBack(to asker: NSWindow?, from question: NSWindow) {
        if let asker, asker.isVisible { asker.makeKey() } else { AOMStandIn.shared.giveBack(from: question) }
    }

    // MARK: The closed main window (8.19)

    /// 8.19: a closed main window is only ordered out (`windowShouldClose`), so
    /// it stays one of AOM's windows and macOS may order it in again. Since 9.2
    /// `AOMStandIn` leaves it no reason to; should it come anyway, it is
    /// transparent, lets clicks through and is ordered out again. Only an
    /// explicit open (`noteExplicitMainWindowOpen`) makes it visible.
    private static weak var veiledWindow: NSWindow?
    private static var veilObservers: [NSObjectProtocol] = []

    /// Whether the closed main window is veiled now.
    @MainActor
    public static var isMainWindowVeiled: Bool { veiledWindow != nil }

    /// Pure: the veiled window was shown or keyed by AppKit, not by the person.
    public static func pullsBackVeiledWindow(veiled: Bool, isVisible: Bool, explicitOpenSinceVeil: Bool) -> Bool {
        veiled && isVisible && !explicitOpenSinceVeil
    }

    /// Call after the main window is closed (ordered out).
    @MainActor
    public static func veilClosedMainWindow(_ window: NSWindow) {
        guard window === mainWindow, !window.isVisible else { return }
        removeVeilObservers()
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        veiledWindow = window
        let request = explicitMainWindowRequest
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification,
                     NSWindow.didChangeOcclusionStateNotification, NSWindow.didExposeNotification] {
            veilObservers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated {
                    guard let window else { return }
                    pullBackVeiled(window, request: request)
                }
            })
        }
    }

    @MainActor
    private static func pullBackVeiled(_ window: NSWindow, request: UInt64) {
        guard pullsBackVeiledWindow(veiled: veiledWindow === window, isVisible: window.isVisible,
                                    explicitOpenSinceVeil: request != explicitMainWindowRequest) else { return }
        // The stand-in takes the keys it had, and gives them back.
        if window.isKeyWindow { AOMStandIn.shared.mainWindowClosed() }
        window.orderOut(nil)
    }

    /// Makes the main window visible again; a no-op unless it is veiled.
    @MainActor
    public static func unveilMainWindow() {
        guard let window = veiledWindow else { return }
        veiledWindow = nil
        removeVeilObservers()
        window.ignoresMouseEvents = false
        window.alphaValue = 1
    }

    @MainActor
    private static func removeVeilObservers() {
        for observer in veilObservers { NotificationCenter.default.removeObserver(observer) }
        veilObservers.removeAll()
    }
}
