import Foundation

extension TrackpadUtilityGestures {
    nonisolated static let spacesEnabledKey = "AOMTopBarSpaceSwipe"
    nonisolated static let dockQuitEnabledKey = "AOMDockPinchQuit"
    /// Swish's Dock gestures (tap and hold, swipes, double tap, pinch out). Default on.
    nonisolated static let dockGesturesKey = "AOMDockGestures"
    /// Swish's menu-bar gestures (tap and hold, double tap, swipes up and down, ⌘ swipes). Default on.
    nonisolated static let menuBarGesturesKey = "AOMMenuBarGestures"
    /// 3.3.3: Swish's "pinch in twice to minimize all windows" and "pinch out
    /// twice to unminimize all windows" on a Dock icon. Default on; a single
    /// pinch then waits `pinchRepeatWindow` before it quits or opens a window.
    nonisolated static let dockDoublePinchKey = "AOMDockDoublePinch"
    /// 3.3.3: the Dock gestures also work on the frontmost app's own menu (its
    /// name, next to the Apple menu), Swish's Application Menu option. Default off.
    nonisolated static let appMenuGesturesKey = "AOMAppMenuGestures"
    /// 3.3.3: Swish's menubarScrollToTop (an identifier Swish 1.13 never shows
    /// in its settings): a two-finger tap on the empty menu bar scrolls the
    /// front window to the top. Default off.
    nonisolated static let menuBarScrollToTopKey = "AOMMenuBarScrollToTop"
    /// 3.3.3: what tap, hold and scroll on the menu bar opens: "windows" (AOM's
    /// window switcher, as in 3.3.2; the default) or "apps" (the macOS ⌘-Tab
    /// app switcher, as in Swish).
    nonisolated static let menuBarSwitcherKey = "AOMMenuBarSwitcher"
    /// 3.3.3: gestures on a window's thumbnail in Mission Control and App
    /// Exposé (pinch in: close it, twice: quit its app; swipe down: minimize
    /// it). Default off.
    nonisolated static let missionControlGesturesKey = "AOMMissionControlGestures"
    /// The settings 3.3.3 adds here, for the backup list and the settings
    /// areas (`PresetManager`, which this stream does not edit).
    nonisolated static let settingsKeys333 = [dockDoublePinchKey, appMenuGesturesKey, menuBarScrollToTopKey,
                                              menuBarSwitcherKey, missionControlGesturesKey]
    /// Frames from one device arrive at 60 Hz or more while fingers rest on
    /// it; a longer silence means the gesture's device was lifted, slept or
    /// disconnected without a final empty frame.
    nonisolated static let deviceSilence: Double = 0.25
    /// How soon a second menu-bar swipe down (or up) counts as "twice".
    nonisolated static let repeatWindow: Double = 1.0
    /// How far (points) the pointer may move between the taps of a double tap.
    nonisolated static let doubleTapDistance: CGFloat = 8
    /// 3.3.3: how long a Dock pinch (or a Mission Control pinch in) waits for a
    /// second one: the title-bar snap's "twice" window.
    nonisolated static let pinchRepeatWindow: Double = 0.35
    /// The extra wait, once, when the next touch lands during it, so that
    /// touch has time to show whether it is the second pinch.
    nonisolated static let pinchRepeatExtension: Double = 0.15
    /// A waiting pinch runs when its fingers lift; lifting later than this
    /// after the pinch (frame time) takes it back instead.
    nonisolated static let pinchLiftLimit: Double = 2.0
    /// ⌘N goes out this long after the activation, so the new window opens in front.
    nonisolated static let newWindowDelay: Double = 0.15
    /// With nothing heard from the trackpad for this long, the app switcher
    /// AOM holds open is let go without switching (the touch was lost).
    nonisolated static let appSwitcherWatchdog: Double = 0.6

    enum SwitcherMode: String {
        case windows, apps
    }

    /// How far (pad units) the fingers travel sideways to arm the Space swipe.
    nonisolated static let spaceSwipeDistance: CGFloat = 0.14
    /// Two Space switches from separate touches at least this far apart.
    nonisolated static let spaceRefireInterval: Double = 0.2

    /// How long a lifted touch's claim still answers: the trigger engine runs
    /// a lifted touch's tap on its next turn, or 0.4 s later when a double
    /// tap is also bound.
    nonisolated static let claimLiftGrace: Double = 1.0
}
