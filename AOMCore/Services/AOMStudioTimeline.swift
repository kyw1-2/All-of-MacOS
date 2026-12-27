import Foundation

/// Source-video seconds throughout the editor, preview and export. Trimming
/// changes the playback range, never the meaning of an existing edit.
public struct AOMStudioZoomKeyframe: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var time: Double
    public var magnification: Double
    public var focusX: Double
    /// Normalized top-left coordinates, matching the captured cursor track.
    public var focusY: Double

    public init(id: UUID = UUID(), time: Double, magnification: Double,
         focusX: Double = 0.5, focusY: Double = 0.5) {
        self.id = id
        self.time = time
        self.magnification = magnification
        self.focusX = focusX
        self.focusY = focusY
    }
}

public enum AOMStudioTimeline {
    public struct Focus: Equatable {
        public var magnification: Double
        public var x: Double
        public var y: Double
    }

    public static func sampledFocus(at time: Double,
                             keyframes: [AOMStudioZoomKeyframe]) -> Focus {
        let origin = Focus(magnification: 1, x: 0.5, y: 0.5)
        guard time.isFinite else { return origin }
        // Find the two neighbors directly, without allocating a dictionary or
        // sorting on every video frame. Equal timestamps replace the previous
        // candidate, preserving the editor's last-edit-wins policy.
        var before: AOMStudioZoomKeyframe?
        var after: AOMStudioZoomKeyframe?
        for frame in keyframes where frame.time.isFinite && frame.time >= 0 &&
            frame.time < 86_400 && frame.magnification.isFinite &&
            frame.focusX.isFinite && frame.focusY.isFinite {
            if frame.time < time {
                if before == nil || frame.time >= before!.time { before = frame }
            } else if after == nil || frame.time <= after!.time { after = frame }
        }
        func focus(_ frame: AOMStudioZoomKeyframe) -> Focus {
            Focus(magnification: min(4, max(1, frame.magnification)),
                  x: min(1, max(0, frame.focusX)), y: min(1, max(0, frame.focusY)))
        }
        let previous = before.map(focus) ?? origin
        guard let after else { return previous }
        let next = focus(after)
        let previousTime = before?.time ?? 0
        let span = after.time - previousTime
        if span <= 0 { return next }
        let position = min(1, max(0, (time - previousTime) / span))
        let smooth = position * position * (3 - 2 * position)
        return Focus(magnification: previous.magnification + (next.magnification - previous.magnification) * smooth,
                     x: previous.x + (next.x - previous.x) * smooth,
                     y: previous.y + (next.y - previous.y) * smooth)
    }

    /// 7.22: the zoomed camera follows the pointer. The pointer is averaged
    /// over the last 240 ms (≈ a 120 ms low-pass), and blended in as the zoom
    /// rises, so entering and leaving a zoom still lands on the keyframes.
    public static func following(_ focus: Focus, time: Double, track: AOMCursorTrack, window: Double = 0.24) -> Focus {
        guard focus.magnification > 1.001, time.isFinite else { return focus }
        var sum = CGPoint.zero
        var count = 0
        for step in 0..<5 {
            if let point = track.smoothedPosition(at: max(0, time - window * Double(step) / 4)) {
                sum.x += point.x; sum.y += point.y; count += 1
            }
        }
        guard count > 0 else { return focus }
        let weight = min(1, (focus.magnification - 1) / 0.3)
        let x = Double(sum.x) / Double(count), y = Double(sum.y) / Double(count)
        return Focus(magnification: focus.magnification,
                     x: focus.x + (x - focus.x) * weight,
                     y: focus.y + (y - focus.y) * weight)
    }

    /// Validated event tracks are sorted and key badges last at most ten
    /// seconds. A newer short badge can expire before an older long one.
    public static func activeKeystroke(at time: Double, events: [AOMKeystrokeEvent]) -> AOMKeystrokeEvent? {
        guard time.isFinite else { return nil }
        var lower = 0, upper = events.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if events[middle].time <= time { lower = middle + 1 }
            else { upper = middle }
        }
        var index = lower
        while index > 0 {
            index -= 1
            let event = events[index]
            guard event.time > time - 10 else { break }
            if time < event.time + event.duration { return event }
        }
        return nil
    }

    /// Clamp the viewport rather than exposing empty pixels near screen edges.
    public static func viewportCenter(for focus: Focus) -> CGPoint {
        let margin = 0.5 / focus.magnification
        return CGPoint(x: min(1 - margin, max(margin, focus.x)),
                       y: min(1 - margin, max(margin, focus.y)))
    }

    /// Shared video/cursor projection, expressed in normalized top-left space.
    public static func projectedPoint(_ point: CGPoint, focus: Focus, padding: Double) -> CGPoint {
        let center = viewportCenter(for: focus)
        let inset = min(0.2, max(0, padding))
        let factor = 1 - 2 * inset
        return CGPoint(x: inset + (0.5 + (point.x - center.x) * focus.magnification) * factor,
                       y: inset + (0.5 + (point.y - center.y) * focus.magnification) * factor)
    }

    /// Event tracks are sorted once when captured/loaded. Bound per-frame work
    /// to the current ripple interval rather than scanning an entire recording.
    /// `duration` is how long a click mark lasts (3.3.3: user-set, 0.65 s before).
    public static func activeClicks(at time: Double, clicks: [AOMClickEvent], duration: Double = 0.65) -> ArraySlice<AOMClickEvent> {
        guard time.isFinite, duration.isFinite, duration > 0 else { return [] }
        func boundary(_ threshold: Double, inclusive: Bool) -> Int {
            var lower = 0, upper = clicks.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if clicks[middle].time < threshold || (!inclusive && clicks[middle].time == threshold) { lower = middle + 1 }
                else { upper = middle }
            }
            return lower
        }
        let begin = boundary(time - duration, inclusive: false)
        let end = boundary(time, inclusive: false)
        return clicks[begin..<max(begin, end)]
    }

    /// Independent, editable zoom suggestions from clicks, typing and
    /// scrolling, else from sustained pointer dwell. No keys, window names or
    /// proprietary scene model required.
    public static func suggestedZooms(track: AOMCursorTrack, start: Double, end: Double,
                               magnification: Double = 1.8) -> [AOMStudioZoomKeyframe] {
        guard start.isFinite, end.isFinite, start >= 0, end > start,
              track.isValid, magnification.isFinite else { return [] }
        let zoom = min(3, max(1.2, magnification))
        // Clicks carry explicit interaction context; group repeated actions at
        // the same target and leave room for the entrance/exit transitions.
        // 7.63 (Ghidra report §2 #4, CleanShot X 5): typing and scrolling join
        // them, and a scene of either lasts through 3 s pauses and follows the
        // caret down a paragraph.
        struct Mark { let time: Double, x: Double, y: Double, pause: Double, reach: Double }
        let clicks = ((track.clicks ?? []).map { Mark(time: $0.time, x: $0.x, y: $0.y, pause: 1.4, reach: 0.12) }
            + (track.activity ?? []).map { Mark(time: $0.time, x: $0.x, y: $0.y, pause: 3, reach: 0.35) })
            .filter { $0.time >= start && $0.time <= end }.sorted { $0.time < $1.time }
        if !clicks.isEmpty {
            var groups: [[Mark]] = []
            for click in clicks {
                if let last = groups.last?.last, click.time - last.time < max(click.pause, last.pause),
                   hypot(click.x - last.x, click.y - last.y) < max(click.reach, last.reach) {
                    groups[groups.count - 1].append(click)
                } else { groups.append([click]) }
            }
            var frames: [AOMStudioZoomKeyframe] = []
            var available = start
            for (index, group) in groups.prefix(40).enumerated() {
                guard let first = group.first, let last = group.last else { continue }
                let begin = max(available, first.time - 0.3)
                let limit = index + 1 < groups.count ? groups[index + 1][0].time - 0.3 : end
                let peak = min(end, max(begin, first.time + 0.12))
                let hold = min(end, limit, max(peak, last.time + 0.7))
                guard hold >= peak else { continue }
                let finish = min(end, limit, hold + 0.3)
                frames += [AOMStudioZoomKeyframe(time: begin, magnification: 1, focusX: first.x, focusY: first.y),
                           AOMStudioZoomKeyframe(time: peak, magnification: zoom, focusX: first.x, focusY: first.y),
                           AOMStudioZoomKeyframe(time: hold, magnification: zoom, focusX: last.x, focusY: last.y),
                           AOMStudioZoomKeyframe(time: finish, magnification: 1, focusX: last.x, focusY: last.y)]
                available = finish
            }
            return frames
        }
        var result: [AOMStudioZoomKeyframe] = []
        var cluster: [AOMCursorPoint] = []
        var availableAfter = start
        func finishCluster() {
            defer { cluster.removeAll(keepingCapacity: true) }
            guard let first = cluster.first, let last = cluster.last,
                  last.time - first.time >= 0.6, first.time >= availableAfter,
                  first.time + 0.4 < end, result.count < 160 else { return }
            let x = cluster.reduce(0) { $0 + $1.x } / Double(cluster.count)
            let y = cluster.reduce(0) { $0 + $1.y } / Double(cluster.count)
            let begin = max(start, first.time - 0.3)
            let hold = min(last.time, end - 0.3, first.time + 3)
            guard hold > first.time else { return }
            result += [
                AOMStudioZoomKeyframe(time: begin, magnification: 1, focusX: x, focusY: y),
                AOMStudioZoomKeyframe(time: first.time + 0.3, magnification: zoom, focusX: x, focusY: y),
                AOMStudioZoomKeyframe(time: max(first.time + 0.3, hold), magnification: zoom, focusX: x, focusY: y),
                AOMStudioZoomKeyframe(time: min(end, max(first.time + 0.3, hold) + 0.3),
                                     magnification: 1, focusX: x, focusY: y)
            ]
            availableAfter = min(end, hold + 0.8)
        }
        for point in track.points where point.time >= start && point.time <= end {
            guard point.visible != false else { finishCluster(); continue }
            if let first = cluster.first, let last = cluster.last,
               hypot(point.x - first.x, point.y - first.y) > 0.06 || point.time - last.time > 0.25 {
                finishCluster()
            }
            cluster.append(point)
        }
        finishCluster()
        return result
    }
}

/// Ordered, non-destructive source ranges. Reordering never rewrites telemetry.
public struct AOMStudioClip: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var duration: Double { end - start }
    public func isValid(duration: Double) -> Bool {
        start.isFinite && end.isFinite && start >= 0 && end > start && end <= duration + 0.05
    }
    public static func sourceTime(at outputTime: Double, clips: [Self]) -> Double? {
        guard outputTime.isFinite, outputTime >= 0 else { return nil }
        var offset = 0.0
        for clip in clips {
            guard clip.start.isFinite, clip.end.isFinite, clip.duration > 0 else { return nil }
            if outputTime < offset + clip.duration { return clip.start + outputTime - offset }
            offset += clip.duration
        }
        if outputTime == offset { return clips.last?.end }
        return nil
    }

    /// Where a moment of the recording plays when the parts play one after
    /// another; nil for one that was cut out. A part used twice counts where
    /// `near`, the place in the output now, is closest.
    public static func outputTime(of sourceTime: Double, clips: [Self], near: Double) -> Double? {
        var offset = 0.0, found: Double?
        for clip in clips where clip.duration > 0 {
            if sourceTime >= clip.start, sourceTime <= clip.end {
                let here = offset + sourceTime - clip.start
                if found.map({ abs(here - near) < abs($0 - near) }) ?? true { found = here }
            }
            offset += clip.duration
        }
        return found
    }

    public init(id: UUID = UUID(), start: Double, end: Double) { self.id = id; self.start = start; self.end = end }
}

extension AOMStudioTimeline {
    /// 7.23: Screen Studio hides the camera for pauses of 1.388 s or more.
    public static let cameraHideShortestPause = 1.388
    /// Fade out and back in over this long, inside the pause.
    public static let cameraFade = 0.25

    /// Pure: 1 shows the camera, 0 hides it; it fades over `cameraFade` at
    /// each end of a hidden range, never outside it.
    public static func cameraOpacity(at time: Double, hidden: [[Double]]) -> Double {
        var opacity = 1.0
        for range in hidden where range.count == 2 && range[1] > range[0] {
            let start = range[0], end = range[1]
            guard time > start, time < end else { continue }
            let fade = min(cameraFade, (end - start) / 2)
            let value = min(1, min(time - start, end - time) / fade)
            opacity = min(opacity, 1 - value)
        }
        return max(0, opacity)
    }

    /// Pure: the pauses long enough to hide the camera, as [start, end] pairs.
    public static func cameraHiddenRanges(silences: [ClosedRange<Double>]) -> [[Double]] {
        silences.filter { $0.upperBound - $0.lowerBound >= cameraHideShortestPause }.map { [$0.lowerBound, $0.upperBound] }
    }
}

extension AOMStudioTimeline {
    /// 7.23 (Screen Studio's zoom slices): a zoom as a range — in over
    /// `ramp` before `start`, held to `end`, out over `ramp` after it — as
    /// the four keyframes the renderer reads.
    public static func rangeKeyframes(start: Double, end: Double, magnification: Double, focusX: Double, focusY: Double,
                               ramp: Double = 0.4, duration: Double) -> [AOMStudioZoomKeyframe] {
        let a = max(0, min(start, end)), b = min(duration, max(start, end))
        guard b - a >= 0.2 else { return [] }
        return [AOMStudioZoomKeyframe(time: max(0, a - ramp), magnification: 1, focusX: focusX, focusY: focusY),
                AOMStudioZoomKeyframe(time: a, magnification: magnification, focusX: focusX, focusY: focusY),
                AOMStudioZoomKeyframe(time: b, magnification: magnification, focusX: focusX, focusY: focusY),
                AOMStudioZoomKeyframe(time: min(duration, b + ramp), magnification: 1, focusX: focusX, focusY: focusY)]
    }
}

extension AOMOneEuroFilter {
    /// 7.23 (Screen Studio's Smooth ↔ Precise): 0 is precise (little
    /// smoothing, no lag), 1 is smooth; 0.5 is the 7.22 default (1.0, 8.0).
    public static func parameters(smoothing: Double) -> (minCutoff: Double, beta: Double) {
        let s = min(1, max(0, smoothing))
        return (pow(4, 1 - 2 * s), 8 * pow(2, 1 - 2 * s))
    }

    public static func filter(_ points: [AOMCursorPoint], smoothing: Double) -> [AOMCursorPoint] {
        let p = parameters(smoothing: smoothing)
        return filter(points, minCutoff: p.minCutoff, beta: p.beta)
    }
}
