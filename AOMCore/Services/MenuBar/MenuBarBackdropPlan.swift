import CoreGraphics
import Foundation

// 9.2.1: macOS draws its menu bar with no background of its own. Over a white
// picture or a white window the bar and what is under it are one surface, and
// "Show menu bar background" only blurs what is there. AOM lays a tint and a
// line behind the bar. Pure: where, how strong, and when not.

public enum MenuBarBackdropPlan {
    /// How much darker the bar is than what is behind it.
    public enum Strength: String, CaseIterable, Identifiable, Sendable {
        case light, medium, strong

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .light: "Light"
            case .medium: "Medium"
            case .strong: "Strong"
            }
        }

        /// The black laid over what is behind the bar. Black words keep a
        /// contrast of more than 7 to 1 on white with the strongest of them.
        public var tint: Double {
            switch self {
            case .light: 0.08
            case .medium: 0.14
            case .strong: 0.24
            }
        }
    }

    /// The line under the bar: dark under black words, light under white ones.
    public static func line(whiteWords: Bool) -> (white: Double, alpha: Double) {
        whiteWords ? (1, 0.24) : (0, 0.24)
    }

    /// White words stand on something dark already, or on something light that
    /// they can't be read on: more of the tint helps both.
    public static func tint(_ strength: Strength, whiteWords: Bool) -> Double {
        whiteWords ? min(0.5, strength.tint * 2) : strength.tint
    }

    /// One display as the plan sees it, in AppKit's coordinates.
    public struct Display: Equatable, Sendable {
        public var frame: CGRect
        public var visibleTop: CGFloat
        /// The height of the notch, 0 without one.
        public var safeTop: CGFloat

        public init(frame: CGRect, visibleTop: CGFloat, safeTop: CGFloat = 0) {
            self.frame = frame; self.visibleTop = visibleTop; self.safeTop = safeTop
        }
    }

    /// The window server's menu bars (its list counts from the top of the first display).
    public static func bars(in windows: [(layer: Int, bounds: CGRect)], menuBarLayer: Int, displays: [CGRect]) -> [CGRect] {
        guard let top = displays.first?.maxY else { return [] }
        return windows.compactMap { window in
            guard window.layer == menuBarLayer, window.bounds.height > 0, window.bounds.height < 100 else { return nil }
            let frame = CGRect(x: window.bounds.minX, y: top - window.bounds.maxY, width: window.bounds.width, height: window.bounds.height)
            return displays.contains { abs($0.minX - frame.minX) < 1 && abs($0.width - frame.width) < 1 && abs($0.maxY - frame.maxY) < 1 } ? frame : nil
        }
    }

    /// What macOS keeps free at the top of a display, where the bar lies; nil
    /// where that says nothing (a full-screen Space keeps none).
    private static func room(_ display: Display) -> CGFloat? {
        let free = display.frame.maxY - display.visibleTop
        return free > 0 && free < 100 ? free : nil
    }

    /// 9.3.1: whether `frames` has to know the window server's bars. Reading
    /// them lists every window on screen, twice for each change of the app in
    /// front, and with room kept on every display nobody looked at the list.
    public static func needsBars(displays: [Display], separateSpaces: Bool) -> Bool {
        (separateSpaces ? displays : Array(displays.prefix(1))).contains { room($0) == nil }
    }

    /// Where the background goes on each display that has a menu bar. The
    /// space macOS keeps free is one point taller than the bar, and the line is
    /// drawn in it. A display in a full-screen Space keeps none free: then the
    /// bar's own height counts, the notch, or the other display's.
    public static func frames(displays: [Display], bars: [CGRect], separateSpaces: Bool) -> [CGRect] {
        let shown = separateSpaces ? displays : Array(displays.prefix(1))
        func own(_ display: Display) -> CGFloat? {
            if let free = room(display) { return free }
            if let bar = bars.first(where: { abs($0.minX - display.frame.minX) < 1 && abs($0.maxY - display.frame.maxY) < 1 }) { return bar.height + 1 }
            return display.safeTop > 0 ? display.safeTop + 1 : nil
        }
        let known = shown.compactMap(own).min()
        return shown.map { display in
            let height = own(display) ?? known ?? 25
            return CGRect(x: display.frame.minX, y: display.frame.maxY - height, width: display.frame.width, height: height)
        }
    }

    /// Nothing is drawn where there is no bar to stand behind: a bar that hides
    /// by itself, an app that put it away, or macOS drawing its own solid one.
    public static func isShown(isOn: Bool, barHides: Bool, appHidesBar: Bool, solidBar: Bool) -> Bool {
        isOn && !barHides && !appHidesBar && !solidBar
    }
}
