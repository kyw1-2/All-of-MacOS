import CoreGraphics

/// 9.4: a window put away behind the side of the display. Pure, in the window
/// server's coordinates (y grows downward).
public enum WindowStashPlan {
    public enum Side: String, Codable, Sendable { case left, right }

    /// What stays of the window at the edge, for the eye and for the pointer.
    public static let sliver: CGFloat = 10
    /// Moved this far by hand while it shows, it has been taken back.
    public static let takenBack: CGFloat = 40

    /// Another display begins there: the window would show on it.
    static func isShared(_ side: Side, of display: CGRect, at window: CGRect, others: [CGRect]) -> Bool {
        others.contains { other in
            let touches = side == .left ? abs(other.maxX - display.minX) < 2 : abs(other.minX - display.maxX) < 2
            return touches && other.minY < window.maxY && other.maxY > window.minY
        }
    }

    /// The nearer side that ends the desktop; nil when neither does.
    public static func side(for window: CGRect, on display: CGRect, others: [CGRect]) -> Side? {
        let near: Side = window.midX < display.midX ? .left : .right
        return [near, near == .left ? .right : .left].first { !isShared($0, of: display, at: window, others: others) }
    }

    public static func hidden(_ window: CGRect, on display: CGRect, side: Side) -> CGRect {
        CGRect(x: side == .left ? display.minX - window.width + sliver : display.maxX - sliver, y: window.minY, width: window.width, height: window.height)
    }

    /// Beside the edge, all of it on the display.
    public static func shown(_ window: CGRect, in visible: CGRect, side: Side) -> CGRect {
        let y = max(visible.minY, min(window.minY, visible.maxY - window.height))
        return CGRect(x: side == .left ? visible.minX : max(visible.minX, visible.maxX - window.width), y: y, width: window.width, height: window.height)
    }

    /// Which of the windows at one edge the pointer means: the one whose middle is nearest among those beside it.
    public static func pick(_ y: CGFloat, among windows: [CGRect]) -> Int? {
        windows.indices.filter { windows[$0].minY <= y && y <= windows[$0].maxY }.min { abs(windows[$0].midY - y) < abs(windows[$1].midY - y) }
    }

    /// How far along a slide is, `part` of its time in: quick first, then gentle.
    public static func eased(_ part: Double) -> Double {
        let left = 1 - min(1, max(0, part))
        return 1 - left * left * left
    }
}
