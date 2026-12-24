import CoreGraphics
import Foundation

/// 9.3 (U3): a short list whose order means something, while one of its rows
/// is being dragged. Pure: which place the row would take, and where the
/// others stand meanwhile.
public struct AOMReorderPlan: Equatable, Sendable {
    /// Drag from here on; less is a click that slipped.
    public static let threshold: CGFloat = 4
    /// So close to the end of what is shown, for so long, and the list scrolls.
    public static let edge: CGFloat = 8
    public static let edgeDelay: TimeInterval = 0.2

    public let from: Int
    /// The rows' heights, first to last, and the space between them.
    public let heights: [CGFloat]
    public let spacing: CGFloat

    public init?(from: Int, heights: [CGFloat], spacing: CGFloat = 0) {
        guard heights.indices.contains(from) else { return nil }
        self.from = from
        self.heights = heights
        self.spacing = spacing
    }

    private func top(_ index: Int) -> CGFloat { heights[..<index].reduce(0) { $0 + $1 + spacing } }

    /// The row stays within its list.
    public func clamped(_ offset: CGFloat) -> CGFloat {
        let last = heights.count - 1
        return min(max(offset, -top(from)), top(last) + heights[last] - top(from) - heights[from])
    }

    /// Where it would be dropped: past every row whose middle its edge has passed.
    public func target(_ offset: CGFloat) -> Int {
        let start = top(from) + clamped(offset), end = start + heights[from]
        if offset > 0 {
            return (from..<heights.count).last { $0 == from || end > top($0) + heights[$0] / 2 } ?? from
        }
        return (0...from).first { $0 == from || start < top($0) + heights[$0] / 2 } ?? from
    }

    /// How far row `index` stands from its place while the row is held.
    public func shift(_ index: Int, offset: CGFloat) -> CGFloat {
        if index == from { return clamped(offset) }
        let to = target(offset), room = heights[from] + spacing
        if index > from, index <= to { return -room }
        if index < from, index >= to { return room }
        return 0
    }

    /// `list` with the element at `from` at `to`.
    public static func moved<Element>(_ list: [Element], from: Int, to: Int) -> [Element] {
        guard list.indices.contains(from), list.indices.contains(to), from != to else { return list }
        var next = list
        next.insert(next.remove(at: from), at: to)
        return next
    }
}
