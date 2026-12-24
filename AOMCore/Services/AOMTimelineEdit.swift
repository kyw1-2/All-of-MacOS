import Foundation

/// 9.4 (U9): what a drag on the recording editor's timeline does to its parts.
/// Pure, in seconds of the recording itself.
public enum AOMTimelineEdit {
    /// A part is never made shorter than this.
    public static let shortest = 0.2
    public enum Edge: Equatable, Sendable { case start, end }

    public struct Trim: Equatable, Sendable {
        public var clips: [AOMStudioClip]
        /// The edge was pulled further than a part may shrink.
        public var isShortest: Bool
    }

    /// One edge of a part moved to `time`: not over the part beside it, not out
    /// of the recording.
    public static func trimmed(_ clips: [AOMStudioClip], id: UUID, edge: Edge, to time: Double, duration: Double) -> Trim {
        guard time.isFinite, let index = clips.firstIndex(where: { $0.id == id }) else { return Trim(clips: clips, isShortest: false) }
        var next = clips
        let clip = clips[index], others = clips.filter { $0.id != id }
        switch edge {
        case .start:
            let floor = others.map(\.end).filter { $0 <= clip.start + 0.001 }.max() ?? 0
            let ceiling = max(clip.start, clip.end - shortest)
            next[index].start = min(max(time, floor), ceiling)
            return Trim(clips: next, isShortest: time > ceiling)
        case .end:
            let ceiling = others.map(\.start).filter { $0 >= clip.end - 0.001 }.min() ?? duration
            let floor = min(clip.end, clip.start + shortest)
            next[index].end = max(min(time, ceiling), floor)
            return Trim(clips: next, isShortest: time < floor)
        }
    }

    /// What of the recording is in no part.
    public static func cuts(_ clips: [AOMStudioClip], duration: Double) -> [ClosedRange<Double>] {
        var cursor = 0.0, out: [ClosedRange<Double>] = []
        for clip in clips.sorted(by: { $0.start < $1.start }) {
            if clip.start - cursor >= 0.05 { out.append(cursor...clip.start) }
            cursor = max(cursor, clip.end)
        }
        if duration - cursor >= 0.05 { out.append(cursor...duration) }
        return out
    }

    /// A cut brought back: the parts on its two sides become one again when
    /// they still follow each other, else the nearer one grows.
    public static func restoring(_ cut: ClosedRange<Double>, in clips: [AOMStudioClip]) -> [AOMStudioClip] {
        var next = clips
        let before = clips.firstIndex { abs($0.end - cut.lowerBound) < 0.051 }
        let after = clips.firstIndex { abs($0.start - cut.upperBound) < 0.051 }
        if let before, let after, after == before + 1 {
            next[before].end = clips[after].end
            next.remove(at: after)
        } else if let before {
            next[before].end = cut.upperBound
        } else if let after {
            next[after].start = cut.lowerBound
        } else {
            next.insert(AOMStudioClip(start: cut.lowerBound, end: cut.upperBound),
                        at: clips.firstIndex { $0.start >= cut.upperBound } ?? clips.count)
        }
        return next
    }

    /// The next place up or down where a part begins or ends.
    public static func seam(_ clips: [AOMStudioClip], from time: Double, forward: Bool) -> Double? {
        let seams = clips.flatMap { [$0.start, $0.end] }
        return forward ? seams.filter { $0 > time + 0.02 }.min() : seams.filter { $0 < time - 0.02 }.max()
    }

    public static func moved(_ key: AOMKeystrokeEvent, to time: Double, duration: Double) -> AOMKeystrokeEvent {
        var key = key
        if time.isFinite { key.time = min(max(0, time), max(0, duration - shortest)) }
        return key
    }

    /// The label's right end pulled to `time`.
    public static func ending(_ key: AOMKeystrokeEvent, at time: Double) -> AOMKeystrokeEvent {
        var key = key
        if time.isFinite { key.duration = min(10, max(shortest, time - key.time)) }
        return key
    }

    /// The stretch the enlarged band shows: around `time`, inside the recording.
    public static func window(around time: Double, duration: Double) -> ClosedRange<Double> {
        guard duration > 0 else { return 0...1 }
        let span = min(duration, max(6, duration / 8))
        let start = min(max(0, time - span / 2), duration - span)
        return start...(start + span)
    }

    /// "12 pauses, 0:41 shorter".
    public static func words(pauses: Int, seconds: Double) -> String {
        let shorter = seconds < 10 ? String(format: "%.1f s", max(0, seconds)) : String(format: "%d:%02d", Int(seconds.rounded()) / 60, Int(seconds.rounded()) % 60)
        return "\(pauses) pause\(pauses == 1 ? "" : "s"), \(shorter) shorter"
    }
}
