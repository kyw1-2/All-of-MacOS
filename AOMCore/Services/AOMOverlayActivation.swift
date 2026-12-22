import AppKit

/// Activation policy for overlay and capture flows.
///
/// `NSApp.activate(ignoringOtherApps:)` is what makes AOM's main window pop in
/// front of a screenshot or a quick-access card: the SwiftUI `WindowGroup`
/// keeps its window alive after `windowShouldClose` only orders it out, and an
/// activation can order that hidden window front again — the same mechanism the
/// Control-Tab switcher already works around.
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
    private static weak var launcherProtectedMain: NSWindow?
    private static var explicitMainWindowRequest: UInt64 = 0
    /// Pure decision: a window that was hidden before activation must not be
    /// left visible after it. A window that was already visible on purpose is
    /// left alone for general overlays.
    public static func shouldRestoreHiddenMainWindow(wasVisible: Bool, isVisibleNow: Bool) -> Bool {
        !wasVisible && isVisibleNow
    }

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

    /// Reopen (`applicationShouldHandleReopen`) must not resurrect the main
    /// window while a capture or overlay is on screen — that is the other half
    /// of the same symptom, and it fires when macOS treats the activation as a
    /// reopen request.
    private static var suppressReopenUntil: Date = .distantPast

    /// A visible floating-or-higher panel means one of our overlays is up.
    public static var isOverlayVisible: Bool {
        MainActor.assumeIsolated {
            NSApp.windows.contains {
                $0 is NSPanel && $0.isVisible && $0.level.rawValue >= NSWindow.Level.floating.rawValue
            }
        }
    }

    /// Pure decision for the reopen handler so it can be tested.
    public static func shouldShowMainWindowOnReopen(hasVisibleWindows: Bool, overlayVisible: Bool,
                                             suppressUntil: Date, now: Date = Date()) -> Bool {
        !hasVisibleWindows && !overlayVisible && now >= suppressUntil
    }

    /// Called by the reopen handler; never raises the main window mid-capture.
    public static func shouldHandleReopen(hasVisibleWindows: Bool) -> Bool {
        !launcherGate.suppressesReopen(now: ProcessInfo.processInfo.systemUptime) &&
        shouldShowMainWindowOnReopen(hasVisibleWindows: hasVisibleWindows,
                                     overlayVisible: isOverlayVisible,
                                     suppressUntil: suppressReopenUntil)
    }

    /// Arm before making/removing the launcher's key panel; settle right
    /// after. The registered main window is the only thing we may order out.
    @MainActor
    public static func beginLauncherWindowTransition() -> @MainActor () -> Void {
        let now = ProcessInfo.processInfo.systemUptime
        let window = registeredMainWindow
        let wasHidden = window.map {
            !$0.isVisible || ($0 === launcherProtectedMain && launcherGate.suppressesReopen(now: now))
        } ?? false
        launcherProtectedMain = wasHidden ? window : nil
        let ticket = launcherGate.begin()
        return { [weak window] in
            guard launcherGate.finish(ticket, now: ProcessInfo.processInfo.systemUptime), wasHidden else { return }
            let settle: @MainActor () -> Void = { [weak window] in
                guard let window, launcherGate.generation == ticket, window === registeredMainWindow,
                      launcherGate.suppressesReopen(now: ProcessInfo.processInfo.systemUptime) else { return }
                if window.isVisible { window.orderOut(nil) }
            }
            settle()
            // AppKit may select an old main window on a later run-loop turn.
            for delay in settleDelays {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { settle() }
            }
        }
    }

    /// The explicit menu command or a real unguarded Dock reopen must win
    /// over previously scheduled overlay corrections.
    @MainActor
    public static func noteExplicitMainWindowOpen() {
        unveilMainWindow()
        explicitMainWindowRequest &+= 1
        handBackTarget = nil
        guardedMain = nil
        launcherGate.cancel()
        launcherProtectedMain = nil
    }

    /// 6.8: a capture starts without touching AOM's windows, so AOM itself
    /// can be captured (the user asked for it) and nothing vanishes when the
    /// shortcut is pressed. Only a Dock reopen is held off meanwhile.
    public static func beginCapture() {
        MainActor.assumeIsolated { suppressReopenUntil = Date().addingTimeInterval(3) }
    }

    /// Pure: in a front-to-back window list (CGWindowList order) of the
    /// windows above ours, the normal-layer window of another app that sits
    /// directly above it — the last one listed.
    public static func windowDirectlyAbove(in above: [[String: Any]], ownPID: pid_t) -> CGWindowID? {
        above.last { info in
            (info[kCGWindowLayer as String] as? Int) == 0 && (info[kCGWindowOwnerPID as String] as? pid_t) != ownPID
        }.flatMap { $0[kCGWindowNumber as String] as? CGWindowID }
    }

    /// The other app's window directly above `window` now, if any.
    public static func windowDirectlyAbove(_ window: NSWindow) -> CGWindowID? {
        guard window.windowNumber > 0,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements],
                                                    CGWindowID(window.windowNumber)) as? [[String: Any]] else { return nil }
        return windowDirectlyAbove(in: list, ownPID: ProcessInfo.processInfo.processIdentifier)
    }

    /// Activate for a general overlay flow (clipboard, annotation, hud) without
    /// bringing up a main window that was previously hidden.
    /// If the main window was already visible on screen, it is left untouched.
    ///
    /// 6.8: activation also raises a main window that was open *behind*
    /// other apps ("the main window pops up"). When AOM was not the active
    /// app, the window goes back directly under the window that covered it.
    public static func activateForOverlay(holdsReopen: Bool = true) {
        MainActor.assumeIsolated {
            let window = mainWindow
            let wasActive = NSApp.isActive
            let wasVisible = window?.isVisible ?? false
            let coveredBy = (wasVisible && !wasActive) ? window.flatMap(windowDirectlyAbove) : nil
            let request = explicitMainWindowRequest
            if holdsReopen { suppressReopenUntil = Date().addingTimeInterval(3) }
            if !wasActive {
                rememberHandBack()
                guardedMain = GuardedMain(wasVisible: wasVisible, coveredBy: coveredBy, request: request)
            }
            NSApp.activate(ignoringOtherApps: true)
            guard let window, !wasActive else { return }
            let settle = {
                guard request == explicitMainWindowRequest else { return }
                putBack(window, wasVisible: wasVisible, coveredBy: coveredBy)
            }
            settle()
            // 7.43.1 ("capture pops the main window up"): the activation lands
            // after this returns, and macOS raises the main window when it
            // does — after the old one-turn put-back had already run. The
            // window goes back when the activation lands, and twice more for
            // SwiftUI's own re-ordering.
            // 8.12.1: macOS 14+ activation is cooperative and can land well
            // after the last fixed delay below (a busy capture, another app
            // slow to yield). The observer now waits for it, up to
            // `lateActivationLimit`, and settles again after it lands.
            let observer = ActivationObserver()
            observer.token = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main) { _ in
                MainActor.assumeIsolated {
                    observer.stop()
                    settle()
                    for delay in settleDelays where delay > 0 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { settle() }
                    }
                }
            }
            for delay in settleDelays {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    settle()
                    if delay == settleDelays.last, MainActor.assumeIsolated({ NSApp.isActive }) { observer.stop() }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + lateActivationLimit) { observer.stop() }
        }
    }

    /// 8.12.1: how long a late activation is still put right.
    public static let lateActivationLimit: TimeInterval = 2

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

    // MARK: Handing the keyboard back (8.15)

    /// 8.15 ("when I capture, the main window keeps popping up over my
    /// work"): after a capture AOM stays the active app while its Quick Access
    /// card (or the window picker, or the editor) has the keys. When that
    /// window closes, AppKit gives the keys to AOM's next window — the main
    /// window — and brings it up over the app the person was using. So the
    /// app an overlay took the keys from gets them back just before AOM's
    /// last overlay window closes. Forgotten as soon as AOM stops being
    /// active or the main window is opened on purpose.
    private static var handBackTarget: (pid: pid_t, bundleID: String?)?
    private static var resignObserver: NSObjectProtocol?
    private static var keyObserver: NSObjectProtocol?

    /// How the main window stood before an overlay activated AOM, kept until
    /// AOM stops being active: AppKit may make it key (and raise it) any time
    /// an overlay window closes, not only while the activation lands.
    private struct GuardedMain {
        let wasVisible: Bool
        let coveredBy: CGWindowID?
        let request: UInt64
    }
    private static var guardedMain: GuardedMain?

    /// Pure: the main window became key. Put it back unless the person chose
    /// it — a click in it, or an explicit open since the overlay started.
    public static func putsBackMainWindowOnKey(guarded: Bool, clickedInIt: Bool, explicitOpenSince: Bool) -> Bool {
        guarded && !clickedInIt && !explicitOpenSince
    }

    /// What has the keys at the moment an overlay window closes.
    public enum KeyHolder: Equatable { case none, closingWindow, mainWindow, otherWindow }

    /// Pure: hand the keys back only while AOM is active, an app was
    /// remembered, and nothing of AOM's other than the closing window has them.
    public static func handsKeyboardBack(hasTarget: Bool, appIsActive: Bool, key: KeyHolder) -> Bool {
        hasTarget && appIsActive && (key == .none || key == .closingWindow)
    }

    @MainActor
    private static func rememberHandBack() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        handBackTarget = (front.processIdentifier, front.bundleIdentifier)
        if resignObserver == nil {
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: NSApp, queue: .main) { _ in
                MainActor.assumeIsolated { handBackTarget = nil; guardedMain = nil }
            }
        }
        if keyObserver == nil {
            keyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { mainWindowBecameKey(note.object as? NSWindow) }
            }
        }
    }

    /// AppKit chose the main window after an overlay window closed: it goes
    /// back where it was and the keys return to the app the overlay took them from.
    @MainActor
    private static func mainWindowBecameKey(_ window: NSWindow?) {
        guard let window, window === mainWindow, let state = guardedMain else { return }
        let event = NSApp.currentEvent
        let clicked = event.map { [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains($0.type) && $0.window === window } ?? false
        guard putsBackMainWindowOnKey(guarded: true, clickedInIt: clicked,
                                      explicitOpenSince: state.request != explicitMainWindowRequest) else {
            guardedMain = nil
            handBackTarget = nil
            return
        }
        // Not the person's choice, so the window goes back even though it is key.
        if !state.wasVisible {
            if window.isVisible { window.orderOut(nil) }
        } else if let coveredBy = state.coveredBy, window.isVisible {
            window.order(.below, relativeTo: Int(coveredBy))
        }
        // An overlay still up gets the keys again; with none, they go back
        // to the app the overlay took them from.
        let overlay = NSApp.windows.first {
            $0 is NSPanel && $0.isVisible && $0.canBecomeKey && $0.level.rawValue >= NSWindow.Level.floating.rawValue
        }
        if let overlay { overlay.makeKey() } else { handKeyboardBack(closing: window) }
    }

    /// Call just before an overlay window (the Quick Access card, the window
    /// picker, the capture editor) closes or orders out.
    @MainActor
    public static func handKeyboardBack(closing window: NSWindow?) {
        let key = NSApp.keyWindow
        let holder: KeyHolder = key == nil ? .none
            : key === window ? .closingWindow
            : key === mainWindow ? .mainWindow : .otherWindow
        guard handsKeyboardBack(hasTarget: handBackTarget != nil, appIsActive: NSApp.isActive, key: holder),
              let target = handBackTarget else { return }
        handBackTarget = nil
        let app = NSRunningApplication(processIdentifier: target.pid)
            ?? target.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        guard let app, !app.isTerminated else { return }
        NSApp.yieldActivation(to: app)
        _ = app.activate(options: [])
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
            givesKeysBackOnClose(window)
        }
    }

    /// Asks over the app at work, and gives the keys back after the answer.
    public static func runModal(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApplication.ModalResponse(rawValue: MainActor.assumeIsolated {
            activateForOverlay()
            let answer = alert.runModal().rawValue
            handKeyboardBack(closing: alert.window)
            return answer
        })
    }

    /// The same for a file picker (a save panel is an open panel's parent).
    public static func runModal(_ panel: NSSavePanel) -> NSApplication.ModalResponse {
        NSApplication.ModalResponse(rawValue: MainActor.assumeIsolated {
            activateForOverlay()
            let answer = panel.runModal().rawValue
            handKeyboardBack(closing: panel)
            return answer
        })
    }

    /// A file picker that doesn't stop AOM; `done` runs once the keys are back.
    public static func begin(_ panel: NSSavePanel, _ done: @escaping (NSApplication.ModalResponse) -> Void) {
        MainActor.assumeIsolated {
            activateForOverlay()
            panel.begin { response in
                MainActor.assumeIsolated { handKeyboardBack(closing: panel) }
                done(response)
            }
        }
    }

    private static var closeObservers: [ObjectIdentifier: NSObjectProtocol] = [:]

    @MainActor
    private static func givesKeysBackOnClose(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        guard closeObservers[id] == nil else { return }
        closeObservers[id] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak window] _ in
            MainActor.assumeIsolated {
                if let observer = closeObservers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(observer) }
                handKeyboardBack(closing: window)
            }
        }
    }

    // MARK: The closed main window (8.19)

    /// 8.19 ("capturing or opening the launcher makes AOM's window jump up"):
    /// a closed main window is only ordered out (`windowShouldClose`), so it
    /// stays one of AOM's windows, and any activation or overlay close can
    /// order it in again. Every fix so far put it back afterwards (0, 80 and
    /// 250 ms, on activation, on key), which by design came after it had been
    /// drawn: the jump the person sees. While closed it is now transparent
    /// and lets clicks through, and the moment AppKit shows or keys it, it is
    /// ordered out again. Only an explicit open (`noteExplicitMainWindowOpen`,
    /// which every Open path and the Dock reopen call first) makes it visible.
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
        let wasKey = window.isKeyWindow
        window.orderOut(nil)
        guard wasKey else { return }
        // The keys go to an overlay still up, else back to the app they came from.
        if let overlay = NSApp.windows.first(where: {
            $0 is NSPanel && $0.isVisible && $0.canBecomeKey && $0.level.rawValue >= NSWindow.Level.floating.rawValue
        }) {
            overlay.makeKey()
        } else {
            handKeyboardBack(closing: window)
        }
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

    /// 7.43.1: when the main window is put back after an overlay's activation.
    public static let settleDelays: [TimeInterval] = [0, 0.08, 0.25]

    private final class ActivationObserver {
        var token: NSObjectProtocol?
        func stop() { if let token { NotificationCenter.default.removeObserver(token) }; token = nil }
    }

    @MainActor
    private static func putBack(_ window: NSWindow, wasVisible: Bool, coveredBy: CGWindowID?) {
        if shouldRestoreHiddenMainWindow(wasVisible: wasVisible, isVisibleNow: window.isVisible) {
            window.orderOut(nil)
        } else if let coveredBy, window.isVisible, !window.isKeyWindow {
            window.order(.below, relativeTo: Int(coveredBy))
        }
    }
}
