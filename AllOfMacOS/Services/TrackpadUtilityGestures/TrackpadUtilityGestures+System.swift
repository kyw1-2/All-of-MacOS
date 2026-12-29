import AOMCore
import AppKit
import ApplicationServices

extension NSRunningApplication: PoliteQuitTarget {}

extension TrackpadUtilityGestures {
    /// The presenter applies the same preferences to utility gestures as
    /// to every other trigger, and moves delivery to main if necessary.
    nonisolated static func showHUD(_ title: String, _ detail: String?, kind: HUDFeedbackKind) {
        GestureHUD.shared.show(title: title, detail: detail, kind: kind)
    }

    /// The default `haptic`: the title-bar snap's haptic setting applies.
    static func tapHaptic() {
        let on = UserDefaults.standard.object(forKey: TitleBarWindowSnap.hapticKey) as? Bool ?? true
        _ = GestureHaptics.shared.feedback(enabled: on)
    }

    /// The default `missionControlWindow`: the thumbnail under the pointer
    /// (bounded hit-test on the process that draws Mission Control) and the
    /// one real window it stands for. Over an ordinary app window (layer 0
    /// of an app that does not draw Mission Control) no Accessibility request
    /// is made at all, so two-finger scrolling costs a window-server check.
    static func liveMissionControlWindow(at point: CGPoint) -> GestureWindow? {
        if let under = DockLookup.windowUnder(point), under.layer == 0,
           !MissionControlWindows.ownerPIDs().contains(under.pid) { return nil }
        guard let thumbnail = MissionControlWindows.thumbnail(at: point),
              let found = MissionControlWindows.window(for: thumbnail) else { return nil }
        return GestureWindow(element: found.element, pid: found.pid)
    }

    /// Asks `app` to quit and never escalates.
    ///
    /// `terminate()` is the same request as Quit in the app's own menu: the
    /// app may ask to save, show a sheet or decline, and that answer belongs
    /// to the user. Until 3.3.0 a 1.5 s timer then called `forceTerminate()`,
    /// which killed apps that were only waiting on a "Save changes?" sheet and
    /// lost the unsaved work (Apple: force termination does not give the app a
    /// chance to save). Now, if the app is still running after `gracePeriod`,
    /// the HUD says so and points at Force Quit, which stays a separate,
    /// confirmed action. 3.3.3 (S01): this common path itself refuses AOM and
    /// an app AOM is paused for, whoever asks.
    static func politeQuit(_ app: PoliteQuitTarget,
                           gracePeriod: TimeInterval = 3,
                           report: @escaping (_ title: String, _ detail: String) -> Void = { title, detail in
                               TrackpadUtilityGestures.showHUD(title, detail, kind: .failure)
                           },
                           after: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
                               DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                           }) {
        let name = app.localizedName ?? "The app"
        guard !app.isTerminated else { return }
        if let running = app as? NSRunningApplication {
            guard running.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  !TriggerSuppression.shared.isPaused(forApp: running.bundleIdentifier) else {
                GestureLog.shared.logFromAnyThread("Quit not requested: \(name) is AOM itself or paused", level: .error)
                return
            }
            AppRest.release(running.processIdentifier)
        }
        guard app.terminate() else {
            report("Could Not Ask \(name) to Quit", "macOS did not deliver the quit request. Nothing was closed.")
            return
        }
        after(gracePeriod) { [weak app] in
            guard let app, !app.isTerminated else { return }
            report("\(name) Is Still Open",
                   "It may be asking to save changes. AOM never forces an app to quit; use Force Quit (⌥⌘⎋) if it is not responding.")
        }
    }

    /// The menu-bar band: the top 12 pt of any screen's frame (the menu bar
    /// itself is 24-37 pt; Swish uses the very top so ordinary scrolling near
    /// the top of a window never trips it).
    static func cursorInTopBand(_ point: CGPoint, screens: [NSRect] = AOMScreenCoords.screenFrames) -> Bool {
        screens.contains { screen in
            guard screen.contains(point) else { return false }
            let top = screen.maxY
            return point.y > top - 12
        }
    }

    /// The Dock icon under the cursor, resolved through the Dock's AX tree and
    /// matched by bundle URL, bundle identifier, then name
    /// (`DockItemMatcher`), returning the running application it represents.
    func dockAppUnderCursor() -> NSRunningApplication? {
        DockLookup.app(at: cursorLocation())
    }
}
