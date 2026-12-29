import AOMCore
import AppKit

extension TitleBarWindowSnap {
    static let enabledKey = "AOMTitleBarSnapEnabled"
    static let hapticKey = "AOMTitleBarSnapHaptic"
    static let marginKey = "AOMTitleBarSnapMargin"
    /// Swish `activateAfterSnapping`: raise and focus the snapped window. Default on.
    static let activateKey = "AOMTitleBarSnapActivate"
    /// Swish `snappingMoveCursor`: put the pointer back on the snapped window's
    /// title bar so the next swipe chains. Default off.
    static let keepPointerKey = "AOMTitleBarSnapKeepPointer"
    /// Thirds and two-thirds (Swish's 3×2 grid). Off by default (3.3.2): the
    /// 2×2 grid of halves and quarters, with no longer-swipe third.
    static let thirdsKey = "AOMTitleBarSnapThirds"
    /// The translucent preview while swiping. On by default.
    static let previewKey = "AOMTitleBarSnapPreview"
    /// Swish's hold-still cancel, in seconds (0 = off, default 2): fingers
    /// resting without moving on a title bar, the menu bar or the Dock cancel
    /// the gesture. Shared with `TrackpadUtilityGestures`.
    static let holdCancelKey = "AOMTitleBarSnapHoldCancel"
    static let holdCancelDefault: Double = 2

    /// Swish's title-bar pinches (3.3.2): pinch in closes the window (twice:
    /// quits the app), pinch out enters or leaves full screen. Default on.
    static let pinchKey = "AOMTitleBarSnapPinch"
    /// Two-finger double tap on a title bar, a `SwishSnap.DoubleTap` raw
    /// value: "restoreOrCenter" (default: unsnap, else centre), "center" or "off".
    static let doubleTapKey = "AOMTitleBarSnapDoubleTap"
    /// Tap and hold, then swipe: up full screen, down minimize, sideways a
    /// Space. Default on.
    static let holdKey = "AOMTitleBarSnapHold"
    /// A short swipe down on a free-floating window, a `SwishSnap.DownAction`
    /// raw value: "minimize" (Swish, default) or "center" (as in 3.3.1).
    static let downActionKey = "AOMTitleBarSnapDownAction"
    /// The ⌥ / ⇧ / ⌘ variants (Spaces, close, quit, hide, displays). Default on.
    static let modifiersKey = "AOMTitleBarSnapModifiers"
    /// How little travel engages a swipe, as a multiple of the 3.3.1 distance
    /// (5 % of the pad). 3.3.2 defaults to 1.25 — engaging after 4 % — since
    /// "the snap reacts too slowly" was the first complaint; the tap guard
    /// still turns a sloppy two-finger tap into nothing.
    static let sensitivityKey = "AOMTitleBarSnapSensitivity"
    static let sensitivityDefault: Double = 1.25

    /// The swipe sensitivity, clamped to 0.5…2.
    static func sensitivity(_ defaults: UserDefaults = .standard) -> Double {
        guard let value = defaults.object(forKey: sensitivityKey) as? Double, value.isFinite else { return sensitivityDefault }
        return min(max(value, 0.5), 2)
    }

    /// The recognizer distances (pad units) for a sensitivity: engage and the
    /// cross leg of a quarter scale together, so L-shapes and diagonals feel
    /// the same at every setting. Thirds' longer swipe (`tier2`) stays put.
    static func distances(sensitivity: Double) -> (engage: Float, crossEngage: Float) {
        let s = Float(min(max(sensitivity.isFinite ? sensitivity : 1, 0.5), 2))
        return (0.05 / s, 0.06 / s)
    }

    /// The tap-and-hold rest, and how soon the second half of a "twice"
    /// gesture or a double tap must follow the first.
    static let holdTime: Double = 0.45
    static let repeatWindow: Double = 0.35
    /// How long the first half of a "twice" gesture waits for the second — a
    /// second pinch in, a second ⌥ swipe down (3.4.12). 0.35 s was shorter
    /// than two deliberate pinches take: the first one closed the window
    /// before the second arrived, so "pinch in twice" read as two closes.
    /// 0.6 s fits the pair, and a double tap keeps the shorter `repeatWindow`.
    static let twiceWindow: Double = 0.6
    /// How far (points) the pointer may move between the taps of a double tap.
    static let doubleTapDistance: CGFloat = 8

    /// The hold-still cancel time in seconds, clamped to 0…10 (0 = off).
    static func holdCancelSeconds(_ defaults: UserDefaults = .standard) -> Double {
        guard let value = defaults.object(forKey: holdCancelKey) as? Double, value.isFinite else { return holdCancelDefault }
        return min(max(value, 0), 10)
    }

    /// Swish's multi-motion pause, in seconds: fingers resting this long on a
    /// swipe or pinch lock it in, and the next movement starts another
    /// gesture in the same touch. 0 = off (one gesture per touch, as in
    /// 3.3.2); default 0.25, clamped to 0.15…1.
    static let motionPauseKey = "AOMTitleBarSnapMotionPause"
    static let motionPauseDefault: Double = 0.25

    static func motionPause(_ defaults: UserDefaults = .standard) -> Double {
        guard let value = defaults.object(forKey: motionPauseKey) as? Double, value.isFinite else { return motionPauseDefault }
        guard value > 0 else { return 0 }
        return min(max(value, 0.15), 1)
    }

    /// Swish's Super modifier "to perform window gestures on their entire
    /// area instead of their titlebar only": while the Super role's keys are
    /// held, a gesture may start anywhere on another app's window. Off by default.
    static let superAnywhereKey = "AOMTitleBarSnapSuperAnywhere"

    static func superAnywhereOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: superAnywhereKey) as? Bool ?? false
    }

    /// Tab gestures on native tab bars and in supported browsers: pinch in on
    /// a tab closes it, tap and hold on a native or Safari tab detaches it
    /// into a new window. On by default.
    static let tabGesturesKey = "AOMTitleBarSnapTabs"

    static func tabGesturesOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: tabGesturesKey) as? Bool ?? true
    }

    /// Swish's "Native Window Tiling": halves, quarters and Fill go through
    /// the app's Window › Move & Resize menu when it has one. Off by default.
    static let nativeTilingKey = "AOMTitleBarSnapNativeTiling"

    static func nativeTilingOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: nativeTilingKey) as? Bool ?? false
    }

    /// Swish's tooltip: a small label by the pointer naming what lifting will
    /// do while a gesture is on show. On by default; it follows the preview
    /// switch too.
    static let tooltipKey = "AOMTitleBarSnapTooltip"

    static func tooltipOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: tooltipKey) as? Bool ?? true
    }

    /// The options of the swipe mapping (`SwishSnap.move(at:stroke:modifiers:options:fullscreen:)`).
    static func gestureOptions(_ defaults: UserDefaults = .standard) -> SwishSnap.GestureOptions {
        SwishSnap.GestureOptions(
            downAction: defaults.string(forKey: downActionKey).flatMap(SwishSnap.DownAction.init(rawValue:)) ?? .minimize,
            holdGestures: defaults.object(forKey: holdKey) as? Bool ?? true,
            modifierGestures: defaults.object(forKey: modifiersKey) as? Bool ?? true,
            grid: grid(defaults),
            almostMaximize: almostMaximizeOn(defaults))
    }

    static func doubleTapOption(_ defaults: UserDefaults = .standard) -> SwishSnap.DoubleTap {
        defaults.string(forKey: doubleTapKey).flatMap(SwishSnap.DoubleTap.init(rawValue:)) ?? .restoreOrCenter
    }

    static func pinchesOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: pinchKey) as? Bool ?? true
    }

    /// The gap kept around snapped windows, in points: 0 by default, 0…24
    /// (Settings › Window Tiling › Margin).
    static func margin(_ defaults: UserDefaults = .standard) -> CGFloat {
        guard let value = defaults.object(forKey: marginKey) as? Double, value.isFinite else { return 0 }
        return CGFloat(min(max(value, 0), marginRange.upperBound))
    }

    static let marginRange: ClosedRange<Double> = 0...24

    // MARK: Swish 1.13's remaining snapping options (3.3.2)

    /// The snapping grid, a `SwishSnap.Grid` raw value: "2x2", "3x2" or
    /// "3x3". Unset, it follows the 3.3.2 Thirds switch (`thirdsKey`, still
    /// read): 3 × 2 when that was on, else 2 × 2.
    static let gridKey = "AOMTitleBarSnapGrid"
    /// Swish's "Almost Maximize": swipe up leaves a small gap all round; up
    /// again maximizes. Off by default.
    static let almostKey = "AOMTitleBarSnapAlmost"
    /// Swish's keyboard hotkeys, a `SwishSnap.HotkeyScheme` raw value: "off"
    /// (default), "arrows", "wasd", "ijkl" or "hjkl", with ⌃⌥.
    static let hotkeysKey = "AOMTitleBarSnapHotkeys"
    /// Swish's "snappingDragUnsnap": dragging a snapped window by its title
    /// bar gives it back its size from before the snap. On by default.
    static let dragUnsnapKey = "AOMTitleBarSnapDragUnsnap"
    /// Swish's re-snapping after a display change. On by default.
    static let resnapKey = "AOMTitleBarSnapResnap"
    /// Swish's "tooltipAnimationTime", a `SwishSnap.AnimationSpeed` raw value:
    /// "fast", "normal" (default) or "off".
    static let animationKey = "AOMTitleBarSnapAnimation"
    /// Swish's "snappingStageManagerOffset": points kept free on the left
    /// while Stage Manager is on, 0…200. 0 by default.
    static let stageManagerOffsetKey = "AOMTitleBarSnapStageManagerOffset"
    static let stageManagerOffsetRange: ClosedRange<Double> = 0...200
    /// Swish's "snappingResizeAdjacent": resizing a snapped window along an
    /// edge it shares with another snapped window resizes that one too. On by default.
    static let resizeAdjacentKey = "AOMTitleBarSnapResizeAdjacent"
    /// Posted when the keyboard hotkeys start or stop being wanted, so the
    /// keyboard monitor installs or drops its event tap (`AppState`).
    static let hotkeysDidChange = Notification.Name("AOMTitleBarSnapHotkeysDidChange")
    /// Swish waits for the displays to settle before re-snapping.
    static let resnapDelay: Double = 1.5

    /// Swish's "External Display Timeout" (3.3.3, X38): seconds to wait for
    /// the displays to settle before re-snapping, 0.5…10, default 1.5; 0
    /// turns re-snapping off ("turn it off entirely by setting it to zero").
    static let resnapDelayKey = "AOMTitleBarSnapResnapDelay"

    static func resnapDelaySeconds(_ defaults: UserDefaults = .standard) -> Double {
        guard let value = defaults.object(forKey: resnapDelayKey) as? Double, value.isFinite else { return resnapDelay }
        guard value > 0 else { return 0 }
        return min(max(value, 0.5), 10)
    }

    static func grid(_ defaults: UserDefaults = .standard) -> SwishSnap.Grid {
        if let raw = defaults.string(forKey: gridKey), let grid = SwishSnap.Grid(rawValue: raw) { return grid }
        return defaults.object(forKey: thirdsKey) as? Bool == true ? .threeByTwo : .twoByTwo
    }

    static func almostMaximizeOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: almostKey) as? Bool ?? false
    }

    static func hotkeyScheme(_ defaults: UserDefaults = .standard) -> SwishSnap.HotkeyScheme {
        defaults.string(forKey: hotkeysKey).flatMap(SwishSnap.HotkeyScheme.init(rawValue:)) ?? .off
    }

    /// The hotkeys are wanted: the snap is on and a key set is chosen.
    /// The snap is on at all. Any thread.
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: enabledKey) as? Bool ?? false }

    static func hotkeysWanted(_ defaults: UserDefaults = .standard) -> Bool { isOn(defaults) && hotkeyScheme(defaults) != .off }

    static func dragUnsnapOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: dragUnsnapKey) as? Bool ?? true
    }

    static func resnapOn(_ defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: resnapKey) as? Bool ?? true) && resnapDelaySeconds(defaults) > 0
    }

    static func resizeAdjacentOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: resizeAdjacentKey) as? Bool ?? true
    }

    static func animationSpeed(_ defaults: UserDefaults = .standard) -> SwishSnap.AnimationSpeed {
        defaults.string(forKey: animationKey).flatMap(SwishSnap.AnimationSpeed.init(rawValue:)) ?? .normal
    }

    static func stageManagerOffset(_ defaults: UserDefaults = .standard) -> CGFloat {
        guard let value = defaults.object(forKey: stageManagerOffsetKey) as? Double, value.isFinite else { return 0 }
        return CGFloat(min(max(value, stageManagerOffsetRange.lowerBound), stageManagerOffsetRange.upperBound))
    }

    /// Whether Stage Manager is on. Read-only: `com.apple.WindowManager`
    /// "GloballyEnabled", missing meaning off.
    static func stageManagerOn() -> Bool {
        let value = CFPreferencesCopyAppValue("GloballyEnabled" as CFString, "com.apple.WindowManager" as CFString)
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }

    /// The area windows snap in on a display: its visible area, less the
    /// Stage Manager offset on the left while Stage Manager is on.
    static func snapArea(_ visible: CGRect, defaults: UserDefaults = .standard) -> CGRect {
        let offset = stageManagerOffset(defaults)
        guard offset > 0 else { return visible }
        return SwishSnap.stageManagerArea(visible, offset: offset, stageManager: stageManagerOn())
    }

    /// How far apart two snapped windows' facing edges may be and still
    /// count as sharing it: 8 pt plus the gap the margin leaves between cells.
    static func adjacencyTolerance(margin: CGFloat) -> CGFloat { 8 + 2 * max(0, margin) }
}
