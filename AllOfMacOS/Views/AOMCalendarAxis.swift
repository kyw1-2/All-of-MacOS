import Foundation

/// The displayed calendar boundaries are also the counting boundaries.
/// Callers supply ascending starts and the first excluded instant: midnight,
/// for example, must not be inferred by adding 86,400 seconds to yesterday.
struct AOMCalendarAxis {
    let starts: [Date]
    let end: Date

    /// Reuse the last bin during a burst. A restored history or a corrected
    /// clock can jump backward, so fall back to the last start <= the date.
    func index(of date: Date, near hint: Int = 0) -> Int? {
        guard let first = starts.first, date >= first, date < end else { return nil }
        if starts.indices.contains(hint), date >= starts[hint],
           hint + 1 == starts.count || date < starts[hint + 1] { return hint }
        var low = 0, high = starts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= date { low = middle } else { high = middle }
        }
        return low
    }

    func counts<S: Sequence>(_ dates: S) -> [Int] where S.Element == Date {
        var result = Array(repeating: 0, count: starts.count)
        var hint = 0
        for date in dates {
            if let i = index(of: date, near: hint) {
                result[i] += 1
                hint = i
            }
        }
        return result
    }
}
