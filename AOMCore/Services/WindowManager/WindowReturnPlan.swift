import CoreGraphics

/// 9.5: which windows go back to a monitor that was away. macOS pushes them
/// over to a display that is left and doesn't always put them back. The window
/// server's own numbers tell them apart, so two windows with one title are no
/// trouble; they last as long as the app runs. Pure.
public enum WindowReturnPlan {
    /// Where a window is: its display, and its place there in parts of the room.
    public struct Place: Equatable, Sendable {
        public let window: UInt32
        public let pid: Int32
        public let display: String
        public let part: CGRect

        public init(window: UInt32, pid: Int32, display: String, part: CGRect) {
            (self.window, self.pid, self.display, self.part) = (window, pid, display, part)
        }

        /// The same place, but for what an app rounds to (a terminal's rows).
        func isNear(_ other: Place) -> Bool {
            display == other.display && [part.minX - other.part.minX, part.minY - other.part.minY,
                                         part.width - other.part.width, part.height - other.part.height].allSatisfy { abs($0) < 0.02 }
        }
    }

    /// `before`: the places while the monitor was there. `pushed`: where the
    /// windows were once it had gone; nil when it came back before that. `now`:
    /// where they are. A window that macOS has put back stays, and so does one
    /// the person has moved since.
    public static func moves(before: [Place], pushed: [Place]?, now: [Place], displays: Set<String>) -> [Place] {
        let pushed = pushed.map { Dictionary($0.map { ($0.window, $0) }, uniquingKeysWith: { first, _ in first }) }
        let now = Dictionary(now.map { ($0.window, $0) }, uniquingKeysWith: { first, _ in first })
        return before.filter { place in
            guard displays.contains(place.display), let here = now[place.window], here.pid == place.pid, !here.isNear(place) else { return false }
            guard let pushed else { return here.display != place.display }
            // Opened since, or on another Space then: nothing says it was pushed.
            guard let then = pushed[place.window], then.pid == place.pid, then.display != place.display else { return false }
            // Back on its monitor, but smaller than it was, or where it was pushed to.
            return here.display == place.display || here.isNear(then)
        }
    }
}
