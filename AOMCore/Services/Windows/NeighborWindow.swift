import CoreGraphics

/// 9.6: which window lies left, right, above or below the one in front. Works
/// on frames alone (top-left origin, as Accessibility and the window server
/// give them); nothing is moved.
public enum NeighborWindow {
    public enum Direction: String, CaseIterable, Sendable {
        case left, right, up, down

        /// "No window to the left".
        public var place: String {
            switch self {
            case .left: "to the left"
            case .right: "to the right"
            case .up: "above"
            case .down: "below"
            }
        }
    }

    public struct Candidate: Equatable, Sendable {
        /// The window server's number: the same for as long as the window is open.
        public let id: UInt32
        public let frame: CGRect

        public init(id: UInt32, frame: CGRect) { self.id = id; self.frame = frame }
    }

    /// Two windows side by side may share this much of an edge.
    static let slack: CGFloat = 24

    /// The windows in `direction` of `current`, the best first. A window that
    /// begins past the edge comes before one that overlaps, one level with
    /// `current` before one that is only diagonal; then the smallest gap, the
    /// nearest centre, and the number, so equal windows always answer alike.
    public static func ordered(from current: CGRect, _ direction: Direction, among windows: [Candidate]) -> [Candidate] {
        let here = Side(current, direction)
        let ranked = windows.compactMap { window -> (window: Candidate, rank: Rank)? in
            rank(Side(window.frame, direction), from: here, id: window.id).map { (window, $0) }
        }
        return ranked.sorted { $0.rank < $1.rank }.map(\.window)
    }

    /// The part of `frame` that no window in front of it covers, 0…1.
    public static func visibleShare(of frame: CGRect, behind covers: [CGRect]) -> Double {
        guard frame.width > 0, frame.height > 0 else { return 0 }
        var parts = [frame]
        for cover in covers {
            parts = parts.flatMap { cut($0, by: cover) }
            if parts.isEmpty { return 0 }
        }
        return Double(parts.reduce(0) { $0 + $1.width * $1.height } / (frame.width * frame.height))
    }

    // MARK: The order

    private struct Rank: Comparable {
        let overlaps: Bool, diagonal: Bool
        let gap: CGFloat, distance: CGFloat
        let id: UInt32

        static func < (a: Rank, b: Rank) -> Bool {
            if a.diagonal != b.diagonal { return !a.diagonal }
            if a.overlaps != b.overlaps { return !a.overlaps }
            if a.gap != b.gap { return a.gap < b.gap }
            if a.distance != b.distance { return a.distance < b.distance }
            return a.id < b.id
        }
    }

    /// A frame seen along `direction`: `near` faces where we come from.
    private struct Side {
        let near, far, low, high: CGFloat
        var middle: CGFloat { (near + far) / 2 }
        var level: CGFloat { (low + high) / 2 }

        init(_ frame: CGRect, _ direction: Direction) {
            switch direction {
            case .right: (near, far, low, high) = (frame.minX, frame.maxX, frame.minY, frame.maxY)
            case .left: (near, far, low, high) = (-frame.maxX, -frame.minX, frame.minY, frame.maxY)
            case .down: (near, far, low, high) = (frame.minY, frame.maxY, frame.minX, frame.maxX)
            case .up: (near, far, low, high) = (-frame.maxY, -frame.minY, frame.minX, frame.maxX)
            }
        }
    }

    private static func rank(_ window: Side, from here: Side, id: UInt32) -> Rank? {
        let along = window.middle - here.middle, across = abs(window.level - here.level)
        guard along > 0 else { return nil }
        let past = window.near >= here.far - slack
        let shared = min(window.high, here.high) - max(window.low, here.low)
        // Past the edge but beside nothing of it, or over it: it lies that way
        // only when it is further that way than to the side.
        let level = past && shared > 0
        guard level || along >= across else { return nil }
        return Rank(overlaps: !past, diagonal: shared <= 0, gap: past ? max(0, window.near - here.far).rounded() : 0,
                    distance: (along * along + across * across).squareRoot().rounded(), id: id)
    }

    private static func cut(_ part: CGRect, by cover: CGRect) -> [CGRect] {
        let hole = part.intersection(cover)
        guard !hole.isNull, hole.width > 0, hole.height > 0 else { return [part] }
        return [CGRect(x: part.minX, y: part.minY, width: part.width, height: hole.minY - part.minY),
                CGRect(x: part.minX, y: hole.maxY, width: part.width, height: part.maxY - hole.maxY),
                CGRect(x: part.minX, y: hole.minY, width: hole.minX - part.minX, height: hole.height),
                CGRect(x: hole.maxX, y: hole.minY, width: part.maxX - hole.maxX, height: hole.height)]
            .filter { $0.width > 0 && $0.height > 0 }
    }
}
