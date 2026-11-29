import AppKit
import ApplicationServices

// 7.27: split out of TrackpadUtilityGestures.swift (one type per file).

/// N333-08: what a two-finger touch is to the trigger engine, as the utility
/// gestures see it: the part of the screen it landed on. Pure, so the rule is
/// tested without a trackpad (`TrackpadUtilityGestures.claimsNow` applies it).
struct UtilityTouchClaim: Equatable {
    enum Spot: Equatable {
        /// The empty menu bar (or no answer on which part it is).
        case menuBar
        /// The frontmost app's own menu, with the Application Menu option on.
        case appMenu
        /// A Dock icon of a running app.
        case dock
        /// A window's thumbnail in Mission Control or App Exposé.
        case missionControl
        /// None of these: an ordinary window, a menu title or a status item,
        /// the desktop, or a window handed to the title-bar snap (which
        /// claims that touch itself).
        case elsewhere
    }

    /// The gesture families a claim depends on.
    struct Families: Equatable {
        var spaces = false
        var menuBar = false
        var dock = false
        var dockQuit = false
        var doublePinch = false
        var missionControl = false
    }

    var spot: Spot
    /// The top band with no ordinary window under the pointer: a sideways
    /// swipe there switches the Space whatever part of the menu bar it is on.
    var topBand: Bool

    /// The two-finger trigger gestures a utility gesture answers too, by what
    /// the utility recognizer makes of the same fingers.
    private enum Kind: Equatable {
        case tap, hold, pinchIn, pinchOut
        case swipe(UtilityGestureRecognizer.Direction)

        init?(_ gesture: TrackpadGesture) {
            switch gesture {
            case .twoFingerTap, .twoFingerDoubleTap: self = .tap
            case .twoFingerLongTouch: self = .hold
            case .twoFingerPinchIn: self = .pinchIn
            case .twoFingerPinchOut: self = .pinchOut
            case .twoFingerSwipeUp, .twoFingerSwipeFromBottomEdge: self = .swipe(.up)
            case .twoFingerSwipeDown, .twoFingerSwipeFromTopEdge: self = .swipe(.down)
            case .twoFingerSwipeLeft, .twoFingerSwipeFromRightEdge: self = .swipe(.left)
            case .twoFingerSwipeRight, .twoFingerSwipeFromLeftEdge: self = .swipe(.right)
            default: return nil
            }
        }
    }

    /// A gesture a claim can ever cover. Clicks, rotations, Touch Start,
    /// Release and every other finger count stay the trigger engine's.
    static func covers(_ gesture: TrackpadGesture) -> Bool { Kind(gesture) != nil }

    static func isSideways(_ gesture: TrackpadGesture) -> Bool {
        guard case .swipe(let direction)? = Kind(gesture) else { return false }
        return direction.isHorizontal
    }

    /// Whether any spot could claim `gesture` with these families on, so the
    /// place is looked up only when the answer can matter.
    static func mayClaim(_ gesture: TrackpadGesture, families: Families) -> Bool {
        [Spot.menuBar, .appMenu, .dock, .missionControl].contains {
            UtilityTouchClaim(spot: $0, topBand: true).claims(gesture, families: families)
        }
    }

    /// Whether the trigger engine leaves `gesture` to the utility gestures:
    /// only the two-finger gestures they answer at this spot with these
    /// families on, as `TitleBarWindowSnap.claims` does for a title bar.
    /// - Menu bar: tap and double tap, tap and hold, swipes; no pinch.
    /// - Dock icon and app menu: the same and pinch out with the Dock gestures
    ///   on; pinch in with Dock quit, or pinch twice, on.
    /// - Mission Control thumbnail: pinch in and swipe down.
    /// - Top band: a sideways swipe with the Space swipe on.
    func claims(_ gesture: TrackpadGesture, families: Families) -> Bool {
        guard let kind = Kind(gesture) else { return false }
        if topBand, families.spaces, case .swipe(let direction) = kind, direction.isHorizontal { return true }
        switch spot {
        case .menuBar:
            guard families.menuBar else { return false }
            return kind != .pinchIn && kind != .pinchOut
        case .appMenu, .dock:
            if kind == .pinchIn { return families.dockQuit || (families.dock && families.doublePinch) }
            return families.dock
        case .missionControl:
            guard families.missionControl else { return false }
            return kind == .pinchIn || kind == .swipe(.down)
        case .elsewhere:
            return false
        }
    }
}
