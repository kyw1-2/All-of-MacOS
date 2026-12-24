import Foundation

/// 9.4: a length of time set on a ruler that is pulled under a line, a minute
/// a tick (Tide's timer, a wind-up kitchen timer). Pure: which minute stands
/// under the line, where the fives hold, and what typed figures mean.
public enum AOMTimeRulerModel {
    /// How near a five holds the ruler, in minutes.
    public static let hold = 0.6
    /// A figure typed after this many seconds begins a new number.
    public static let typing = 1.2

    /// The minutes under the line after the ruler was pulled `moved` points
    /// from `start`; pulling it to the left goes forward.
    public static func position(start: Double, moved: Double, step: Double, range: ClosedRange<Int>) -> Double {
        guard step > 0 else { return start }
        return min(Double(range.upperBound), max(Double(range.lowerBound), start - moved / step))
    }

    /// The whole minute a place stands for: a five near by, else the nearest.
    public static func minute(_ position: Double, range: ClosedRange<Int>) -> Int {
        let five = (position / 5).rounded() * 5
        let value = abs(position - five) <= hold ? five : position.rounded()
        return min(range.upperBound, max(range.lowerBound, Int(value)))
    }

    /// An arrow's minute; five with Shift, on a round five.
    public static func moved(_ minutes: Int, forward: Bool, byFive: Bool, range: ClosedRange<Int>) -> Int {
        let next = !byFive ? minutes + (forward ? 1 : -1)
            : forward ? (minutes / 5 + 1) * 5 : Int((Double(minutes) / 5).rounded(.up)) * 5 - 5
        return min(range.upperBound, max(range.lowerBound, next))
    }

    /// The number so far with one more figure; nil while it is under the least
    /// ("3" on the way to "37"). Too large a number begins again with it.
    public static func typed(_ digits: String, _ next: Character, range: ClosedRange<Int>) -> (digits: String, minutes: Int?) {
        let joined = digits + String(next)
        let kept = (Int(joined) ?? .max) <= range.upperBound ? joined : String(next)
        let value = Int(kept).flatMap { range.contains($0) ? $0 : nil }
        return (kept, value)
    }
}
