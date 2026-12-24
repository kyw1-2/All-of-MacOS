import Foundation

/// The zones of a display as one drawing (9.4): two that touch share a border,
/// and moving it moves both, so a layout made by hand has no gap and no overlap.
/// Everything is a share of the usable display, 0 to 1 from the top left.
public enum AOMZoneGrid {
    /// A line two or more zones share.
    public struct Border: Equatable, Hashable, Identifiable, Sendable {
        /// An upright line moves left and right; a level one up and down.
        public let isUpright: Bool
        public let position: Double
        public let from: Double
        public let to: Double
        /// The zones that end at it, and the ones that begin there.
        public let before: [Int]
        public let after: [Int]

        public var id: String { "\(isUpright ? "u" : "l")\(before)\(after)" }
    }

    /// The least a zone keeps (`WindowGeometry.normalizedRect`).
    public static let smallest = 0.05
    /// Edges this close are the same edge: a third typed as 33.3 % is one.
    static let same = 0.004

    // MARK: Borders

    public static func borders(_ zones: [CGRect]) -> [Border] { lines(zones, isUpright: true) + lines(zones, isUpright: false) }

    private static func lines(_ zones: [CGRect], isUpright: Bool) -> [Border] {
        let all = zones.map { isUpright ? $0 : turned($0) }
        var pairs: [(first: Int, second: Int)] = []
        for first in all.indices {
            for second in all.indices where second != first && abs(all[first].maxX - all[second].minX) <= same
                && min(all[first].maxY, all[second].maxY) - max(all[first].minY, all[second].minY) > same {
                pairs.append((first, second))
            }
        }
        // Pairs with a zone in common are one line: a half beside two quarters.
        var groups: [(before: Set<Int>, after: Set<Int>)] = []
        for pair in pairs {
            var group: (before: Set<Int>, after: Set<Int>) = ([pair.first], [pair.second])
            groups.removeAll { other in
                guard !other.before.isDisjoint(with: group.before) || !other.after.isDisjoint(with: group.after) else { return false }
                group.before.formUnion(other.before); group.after.formUnion(other.after)
                return true
            }
            groups.append(group)
        }
        return groups.map { group in
            let ends = group.before.map { all[$0] } + group.after.map { all[$0] }
            return Border(isUpright: isUpright, position: Double(group.before.map { all[$0].maxX }.max() ?? 0),
                          from: Double(ends.map(\.minY).min() ?? 0), to: Double(ends.map(\.maxY).max() ?? 1),
                          before: group.before.sorted(), after: group.after.sorted())
        }
        .sorted { ($0.position, $0.from) < ($1.position, $1.from) }
    }

    /// The zones after the border went to `position`: the ones on either side
    /// meet there, and none gets smaller than the least.
    public static func moved(_ border: Border, to position: Double, in zones: [CGRect]) -> [CGRect] {
        guard border.before.allSatisfy(zones.indices.contains), border.after.allSatisfy(zones.indices.contains) else { return zones }
        var all = zones.map { border.isUpright ? $0 : turned($0) }
        let least = (border.before.map { all[$0].minX }.max() ?? 0) + smallest
        let most = (border.after.map { all[$0].maxX }.min() ?? 1) - smallest
        guard least <= most else { return zones }
        let place = min(max(position, least), most)
        for index in border.before { all[index].size.width = place - all[index].minX }
        for index in border.after {
            all[index].size.width = all[index].maxX - place
            all[index].origin.x = place
        }
        return all.map { border.isUpright ? $0 : turned($0) }
    }

    private static func turned(_ rect: CGRect) -> CGRect { CGRect(x: rect.minY, y: rect.minX, width: rect.height, height: rect.width) }

    // MARK: Dividing

    /// A zone in two at a point in it; nil where a half would be too small.
    public static func split(_ zone: CGRect, at point: CGPoint, isUpright: Bool) -> (CGRect, CGRect)? {
        let place = isUpright ? point.x : point.y
        let start = isUpright ? zone.minX : zone.minY, end = isUpright ? zone.maxX : zone.maxY
        guard place - start >= smallest - 0.000_1, end - place >= smallest - 0.000_1 else { return nil }
        return isUpright
            ? (CGRect(x: zone.minX, y: zone.minY, width: place - zone.minX, height: zone.height),
               CGRect(x: place, y: zone.minY, width: zone.maxX - place, height: zone.height))
            : (CGRect(x: zone.minX, y: zone.minY, width: zone.width, height: place - zone.minY),
               CGRect(x: zone.minX, y: place, width: zone.width, height: zone.maxY - place))
    }

    // MARK: Together

    public static func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        min(a.maxX, b.maxX) - max(a.minX, b.minX) > same && min(a.maxY, b.maxY) - max(a.minY, b.minY) > same
    }

    /// The zones drawn with the chosen one: those that stand beside it without
    /// covering it or each other, the ones that touch it first. A set of halves,
    /// thirds and quarters is several layouts in one list.
    public static func company(of chosen: Int, in zones: [CGRect]) -> [Int] {
        guard zones.indices.contains(chosen) else { return [] }
        let touching = Set(borders(zones).filter { $0.before.contains(chosen) || $0.after.contains(chosen) }.flatMap { $0.before + $0.after })
        var company = [chosen]
        for index in zones.indices.filter(touching.contains) + zones.indices.filter({ !touching.contains($0) })
        where index != chosen && !company.contains(where: { overlap(zones[$0], zones[index]) }) {
            company.append(index)
        }
        return company.sorted()
    }

    /// Two zones as one, where they make a whole rectangle: a window let go on
    /// the border between them takes both.
    public static func joined(_ a: CGRect, _ b: CGRect) -> CGRect? {
        guard !overlap(a, b) else { return nil }
        let both = a.union(b)
        return abs(both.width * both.height - a.width * a.height - b.width * b.height) <= same ? both : nil
    }

    // MARK: Snapping

    /// Where a border likes to stand: the halves, thirds and quarters of the
    /// display, and in line with the other zones.
    public static func guides(_ zones: [CGRect], isUpright: Bool) -> [Double] {
        let edges = zones.flatMap { isUpright ? [Double($0.minX), Double($0.maxX)] : [Double($0.minY), Double($0.maxY)] }
        return Array(Set([0, 0.25, 1.0 / 3, 0.5, 2.0 / 3, 0.75, 1] + edges)).sorted()
    }

    /// The nearest guide within reach, or the place itself; `isOff` is the key
    /// held that turns snapping round.
    public static func snapped(_ position: Double, to guides: [Double], reach: Double, isOff: Bool = false) -> Double {
        guard !isOff, let nearest = guides.min(by: { abs($0 - position) < abs($1 - position) }), abs(nearest - position) <= reach else { return position }
        return nearest
    }

    // MARK: Where to let go

    /// Where a window is dropped for a zone made by dividing: along its top, as
    /// a window is held by its title bar and that is where the bar ends up.
    public static func drop(for zone: CGRect) -> CGRect {
        CGRect(x: zone.minX, y: zone.minY, width: zone.width, height: min(max(0.12, smallest), zone.height))
    }

    public static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= same && abs(a.minY - b.minY) <= same && abs(a.maxX - b.maxX) <= same && abs(a.maxY - b.maxY) <= same
    }
}
