import CoreGraphics
import Foundation

// 9.4: Window Tiling opens on the person's own displays with the windows that
// are open on them, drawn small, and a small window is dragged where the real
// one should go (Raycast's window layouts, Rectangle Pro's pinned layouts,
// Lasso's full-screen editor). Pure: where a window stands on a display drawn
// small, and where one let go at a point goes. Frames of windows and displays
// are Accessibility's: from the top-left of the main display, y down.

public enum AOMDeskGeometry {
    /// Where a dragged window goes: a place with a name, or as it is.
    public struct Landing: Equatable, Sendable {
        public let name: String
        /// 0…1 of the display's usable area, from its top left.
        public let area: CGRect

        public init(name: String, area: CGRect) {
            self.name = name
            self.area = area
        }
    }

    /// How near an edge takes a window, and how far along it a corner begins,
    /// as shares of the display.
    public static let edge = 0.09
    public static let corner = 0.28

    /// A window's place in the usable area, 0…1.
    public static func normalized(_ frame: CGRect, in visible: CGRect) -> CGRect {
        guard visible.width > 0, visible.height > 0 else { return .zero }
        return CGRect(x: (frame.minX - visible.minX) / visible.width, y: (frame.minY - visible.minY) / visible.height,
                      width: frame.width / visible.width, height: frame.height / visible.height)
    }

    public static func frame(_ area: CGRect, in visible: CGRect) -> CGRect {
        CGRect(x: visible.minX + area.minX * visible.width, y: visible.minY + area.minY * visible.height,
               width: area.width * visible.width, height: area.height * visible.height)
    }

    /// The place a pointer at `point` (0…1 of the usable area) stands for: the
    /// person's own zone under it, else the edge or corner it is near, else
    /// none, and the window goes as it is.
    public static func landing(at point: CGPoint, zones: [(name: String, drop: CGRect, area: CGRect)] = []) -> Landing? {
        if let zone = zones.first(where: { $0.drop.contains(point) }) { return Landing(name: zone.name, area: zone.area) }
        let left = point.x < edge, right = point.x > 1 - edge, top = point.y < edge, bottom = point.y > 1 - edge
        guard left || right || top || bottom else { return nil }
        let nearLeft = point.x < corner, nearRight = point.x > 1 - corner, nearTop = point.y < corner, nearBottom = point.y > 1 - corner
        func half(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ name: String) -> Landing {
            Landing(name: name, area: CGRect(x: x, y: y, width: width, height: height))
        }
        // The top edge fills the display, as macOS has it; its ends are corners.
        if (left && nearTop) || (top && point.x < edge * 2) { return half(0, 0, 0.5, 0.5, "Top Left") }
        if (right && nearTop) || (top && point.x > 1 - edge * 2) { return half(0.5, 0, 0.5, 0.5, "Top Right") }
        if (left && nearBottom) || (bottom && nearLeft) { return half(0, 0.5, 0.5, 0.5, "Bottom Left") }
        if (right && nearBottom) || (bottom && nearRight) { return half(0.5, 0.5, 0.5, 0.5, "Bottom Right") }
        if left { return half(0, 0, 0.5, 1, "Left Half") }
        if right { return half(0.5, 0, 0.5, 1, "Right Half") }
        if top { return half(0, 0, 1, 1, "Maximize") }
        return half(0, 0.5, 1, 0.5, "Bottom Half")
    }

    /// A window let go anywhere else: its own size, no larger than the display
    /// and wholly on it.
    public static func placed(_ size: CGSize, middle: CGPoint, in visible: CGRect) -> CGRect {
        let width = min(size.width, visible.width), height = min(size.height, visible.height)
        let x = min(visible.maxX - width, max(visible.minX, middle.x - width / 2))
        let y = min(visible.maxY - height, max(visible.minY, middle.y - height / 2))
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    /// Whether a window stands in a place, a few points off counted in: apps
    /// round their size to their own steps.
    public static func stands(_ frame: CGRect, in area: CGRect, of visible: CGRect, within points: CGFloat = 12) -> Bool {
        let place = Self.frame(area, in: visible)
        return abs(place.minX - frame.minX) <= points && abs(place.minY - frame.minY) <= points
            && abs(place.width - frame.width) <= points * 2 && abs(place.height - frame.height) <= points * 2
    }

    /// The windows as they lie, the front one last to be drawn: in the order
    /// of the window server's list, where one that isn't in it is on another
    /// Space and left out. Matched by app and frame.
    public static func order(_ windows: [(pid: Int32, frame: CGRect)], server: [(pid: Int32, frame: CGRect)]) -> [Int] {
        var free = Array(windows.indices), found: [Int] = []
        for seen in server {
            guard let at = free.firstIndex(where: { windows[$0].pid == seen.pid && close(windows[$0].frame, seen.frame) }) else { continue }
            found.append(free.remove(at: at))
        }
        return found.reversed()
    }

    private static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 3 && abs(a.minY - b.minY) <= 3 && abs(a.width - b.width) <= 3 && abs(a.height - b.height) <= 3
    }
}
