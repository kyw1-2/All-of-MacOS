import AppKit

public extension NSScreen {
    /// 7.56 (audit, 2026-12-14): the display holding `point`, else the main
    /// one. `NSScreen.main` alone is the display with the keyboard focus: on
    /// two monitors a panel opened on the one the user wasn't looking at.
    /// `NSMouseInRect` also counts the top edge, where the pointer can sit.
    static func containing(_ point: CGPoint) -> NSScreen? {
        screens.first { NSMouseInRect(point, $0.frame, false) } ?? main ?? screens.first
    }

    /// Where a panel without an anchor opens: the pointer's display.
    static var underPointer: NSScreen? { containing(NSEvent.mouseLocation) }
}
