import CoreGraphics

/// 9.5: where the windows of a workspace nobody looks at are kept: behind a
/// lower corner of a display, with one point left on it (macOS takes a window
/// that is wholly outside back in). Pure, in the window server's coordinates
/// (y grows downward).
public enum WorkspacePlan {
    public static let count = 9

    /// The window's own display first, the right corner before the left. A
    /// corner where the window would show on another display is no use; nil
    /// when there is no other.
    public static func parking(for window: CGRect, displays: [CGRect]) -> CGPoint? {
        guard let own = displays.firstIndex(where: { $0.contains(CGPoint(x: window.midX, y: window.midY)) }) ?? displays.indices.first else { return nil }
        for index in [own] + displays.indices.filter({ $0 != own }) {
            let display = displays[index]
            for x in [display.maxX - 1, display.minX - window.width + 1] {
                let parked = CGRect(x: x, y: display.maxY - 1, width: window.width, height: window.height)
                if displays.indices.allSatisfy({ $0 == index || !displays[$0].intersects(parked) }) { return parked.origin }
            }
        }
        return nil
    }

    /// The workspaces worth a line in a menu: those with windows, the one that
    /// shows, and the first empty one.
    public static func listed(occupied: Set<Int>, current: Int) -> [Int] {
        let used = occupied.union([current])
        let free = (1...count).first { !used.contains($0) }
        return (1...count).filter { used.contains($0) || $0 == free }
    }
}
