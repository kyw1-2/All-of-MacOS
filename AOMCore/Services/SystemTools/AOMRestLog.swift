import Foundation

/// 9.4: when the Mac slept or AOM was closed, so that Recap can tell a quiet
/// hour from one in which nothing could run. Pure: the times come from
/// outside. Kept for the weeks Recap can show, on this Mac only.
public struct AOMRestLog: Codable, Equatable, Sendable {
    public static let kept: TimeInterval = 35 * 86_400

    /// Ended rests, oldest first, none touching the next.
    public private(set) var rests: [DateInterval] = []
    /// Since when nothing runs, while it goes on.
    public private(set) var since: Date?

    public init() {}

    public mutating func begin(_ now: Date) {
        // Quitting while the Mac goes to sleep is one rest.
        if since == nil { since = now }
    }

    public mutating func end(_ now: Date) {
        defer { since = nil }
        rests.removeAll { now.timeIntervalSince($0.end) > Self.kept }
        // A clock that was set back says nothing.
        guard let since, since < now else { return }
        var rest = DateInterval(start: max(since, now.addingTimeInterval(-Self.kept)), end: now)
        while let last = rests.last, last.end >= rest.start {
            rest = DateInterval(start: min(last.start, rest.start), end: max(last.end, rest.end))
            rests.removeLast()
        }
        rests.append(rest)
    }

    /// Whether more than half of `span` was rest.
    public func covers(_ span: DateInterval) -> Bool {
        guard span.duration > 0 else { return false }
        return rests.reduce(0) { $0 + ($1.intersection(with: span)?.duration ?? 0) } > span.duration / 2
    }
}
