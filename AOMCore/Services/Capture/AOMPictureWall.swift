import Foundation

/// 9.4: pictures laid out as pictures. Every line is as wide as the page and
/// each picture in it keeps its own proportions, as Photos and Eagle do, so a
/// phone's screen is narrow and a wide window is wide. Same-size cards with
/// the picture small in a grey well came before. Pure: how high each line is
/// and how wide what stands in it, and where the arrows go from there.
public struct AOMPictureWall: Equatable, Sendable {
    public struct Line: Identifiable, Equatable, Sendable {
        public var id: Int { range.lowerBound }
        /// Places in the whole list.
        public let range: Range<Int>
        public let height: Double
        public let widths: [Double]
    }

    /// Lines by group: a group begins a line of its own.
    public let groups: [[Line]]
    private let gap: Double

    /// A long capture shows its beginning and a very wide one stands in a
    /// field of this shape: past these a picture is a thread, not a picture.
    public static let shapes: ClosedRange<Double> = 0.62...3.2

    public static func shape(width: Double, height: Double) -> Double {
        guard width > 0, height > 0 else { return 1.5 }
        return min(shapes.upperBound, max(shapes.lowerBound, width / height))
    }

    /// `shapes`: width over height of each, in order. `target`: about how high
    /// a line is; the last one of a group is no higher and may end early.
    public init(shapes: [Double], groups: [Range<Int>], width: Double, target: Double, gap: Double) {
        self.gap = gap
        self.groups = groups.map { Self.lines(shapes, in: $0, width: width, target: target, gap: gap) }
    }

    private static func lines(_ shapes: [Double], in range: Range<Int>, width: Double, target: Double, gap: Double) -> [Line] {
        guard width > 0, target > 0 else { return [] }
        var lines: [Line] = []
        var start = range.lowerBound, sum = 0.0
        func height(_ sum: Double, _ count: Int) -> Double { (width - gap * Double(count - 1)) / sum }
        func close(at end: Int, height: Double) {
            lines.append(Line(range: start..<end, height: height, widths: shapes[start..<end].map { $0 * height }))
            start = end
            sum = 0
        }
        for index in range {
            let count = index - start + 1
            let with = height(sum + shapes[index], count)
            guard with <= target else { sum += shapes[index]; continue }
            // Full with this one or just before it, whichever is nearer.
            if count > 1, height(sum, count - 1) / target < target / with {
                close(at: index, height: height(sum, count - 1))
                sum = shapes[index]
                // One alone can fill a line.
                if height(sum, 1) <= target { close(at: index + 1, height: height(sum, 1)) }
            } else {
                sum += shapes[index]
                close(at: index + 1, height: with)
            }
        }
        if start < range.upperBound {
            close(at: range.upperBound, height: min(target, height(sum, range.upperBound - start)))
        }
        return lines
    }

    /// The first place of the line something stands in: what a list can scroll to.
    public func line(of index: Int) -> Line? {
        groups.lazy.flatMap { $0 }.first { $0.range.contains(index) }
    }

    /// Up or down: what is above or below the middle of the picture. At the
    /// first and the last line it stays.
    public func vertical(from index: Int, down: Bool) -> Int {
        let lines = groups.flatMap { $0 }
        guard let at = lines.firstIndex(where: { $0.range.contains(index) }),
              lines.indices.contains(at + (down ? 1 : -1)) else { return index }
        let middle = middle(of: index, in: lines[at])
        let next = lines[at + (down ? 1 : -1)]
        return next.range.min { abs(self.middle(of: $0, in: next) - middle) < abs(self.middle(of: $1, in: next) - middle) } ?? index
    }

    private func middle(of index: Int, in line: Line) -> Double {
        let place = index - line.range.lowerBound
        return line.widths[..<place].reduce(0, +) + gap * Double(place) + line.widths[place] / 2
    }
}

/// The days something was taken on, newest first: the marks of a gallery's
/// date rail and where each day begins.
public enum AOMDayRail {
    public struct Day: Identifiable, Equatable, Sendable {
        public var id: Date { day }
        public let day: Date
        /// The first of that day in the list.
        public let first: Int
        public let count: Int
    }

    public static func days(_ dates: [Date], calendar: Calendar = .current) -> [Day] {
        var days: [Day] = []
        for (index, date) in dates.enumerated() {
            let day = calendar.startOfDay(for: date)
            if let last = days.last, last.day == day {
                days[days.count - 1] = Day(day: day, first: last.first, count: last.count + 1)
            } else {
                days.append(Day(day: day, first: index, count: 1))
            }
        }
        return days
    }

    /// The day under a point of a rail `height` high that shows `count` days
    /// from its top, each `step` high.
    public static func index(at y: Double, step: Double, count: Int) -> Int? {
        guard count > 0, step > 0 else { return nil }
        return min(count - 1, max(0, Int(y / step)))
    }
}
