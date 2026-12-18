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
        explicitMainWindowRequest &+= 1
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
