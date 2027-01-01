import Foundation


/// Local cursor metadata saved alongside an AOM-owned screen recording.
/// Screen coordinates are normalized into the video frame; raw app/window titles
/// or ordinary typed text are never collected.
public struct AOMCursorPoint: Codable, Equatable, Sendable {
    public var time: Double
    public var x: Double
    public var y: Double
    /// Missing in legacy sidecars means visible.
    public var visible: Bool? = nil

    public init(time: Double, x: Double, y: Double, visible: Bool? = nil) {
        self.time = time; self.x = x; self.y = y; self.visible = visible
    }
}

public struct AOMCursorTrack: Codable, Sendable {
    public var points: [AOMCursorPoint]
    // Optional fields preserve compatibility with pre-Studio sidecars.
    public var clicks: [AOMClickEvent]? = nil
    public var keystrokes: [AOMKeystrokeEvent]? = nil
    /// 7.63: where typing and scrolling happened, for Smart Zoom suggestions.
    public var activity: [AOMActivityEvent]? = nil
    /// True when the system pointer is already in the video and the
    /// points exist only for the cursor highlight, so no second pointer is
    /// drawn over it. nil in older sidecars, whose points replace the pointer.
    public var pointerInVideo: Bool? = nil

    public static func sidecarURL(for movie: URL) -> URL {
        movie.appendingPathExtension("aom-cursor.json")
    }

    public var isValid: Bool {
        zip(clicks ?? [], (clicks ?? []).dropFirst()).allSatisfy { $0.0.time <= $0.1.time } &&
        zip(keystrokes ?? [], (keystrokes ?? []).dropFirst()).allSatisfy { $0.0.time <= $0.1.time } &&
        (clicks ?? []).count <= 60_000 && (clicks ?? []).allSatisfy { $0.isValid } &&
        (keystrokes ?? []).count <= 60_000 && (keystrokes ?? []).allSatisfy { $0.isValid } &&
        zip(activity ?? [], (activity ?? []).dropFirst()).allSatisfy { $0.0.time <= $0.1.time } &&
        (activity ?? []).count <= 60_000 && (activity ?? []).allSatisfy { $0.isValid } &&
        points.count <= 60_000 && points.allSatisfy {
            $0.time.isFinite && $0.time >= 0 && $0.x.isFinite && $0.y.isFinite &&
            (0...1).contains($0.x) && (0...1).contains($0.y)
        } && zip(points, points.dropFirst()).allSatisfy { $0.0.time <= $0.1.time }
    }

    /// Upper bound for a sidecar on disk. A full track (60,000 cursor points,
    /// clicks and keystrokes each) encodes to about 16 MB; the old 8 MB bound
    /// rejected long recordings with heavy typing and reported it as a full
    /// disk.
    public static let maximumBytes = 24_000_000

    public enum Failure: LocalizedError, Equatable {
        case invalid
        case tooLarge(bytes: Int)
        public var errorDescription: String? {
            switch self {
            case .invalid: return "The input track has unordered or out-of-range samples."
            case .tooLarge(let bytes):
                return "The input track is \(bytes / 1_000_000) MB, above the \(AOMCursorTrack.maximumBytes / 1_000_000) MB limit."
            }
        }
    }

    public static func read(for movie: URL) -> AOMCursorTrack? {
        let url = sidecarURL(for: movie)
        guard url.isFileURL, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // Bound the read itself, rather than allocating an arbitrary-sized file
        // and checking its size afterwards.
        guard let data = try? handle.read(upToCount: maximumBytes + 1), data.count <= maximumBytes,
              let track = try? JSONDecoder().decode(AOMCursorTrack.self, from: data),
              track.isValid else { return nil }
        return track
    }

    public func write(for movie: URL, replacingExisting: Bool = true) throws {
        guard movie.isFileURL else { throw CocoaError(.fileWriteInvalidFileName) }
        guard isValid else { throw Failure.invalid }
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maximumBytes else { throw Failure.tooLarge(bytes: data.count) }
        let url = Self.sidecarURL(for: movie)
        if replacingExisting { try data.write(to: url, options: .atomic); return }
        let staged = AOMFileSlot(url).staged()
        defer { try? FileManager.default.removeItem(at: staged) }
        try data.write(to: staged, options: .withoutOverwriting)
        try AOMFileSlot.nameNew(staged.path, url.path)
    }

    /// Smooth three local samples before interpolating a pair. Constraining to
    /// valid input prevents a corrupt sidecar from producing extreme transforms.
    public func smoothedPosition(at seconds: Double) -> CGPoint? {
        guard seconds.isFinite, !points.isEmpty else { return nil }
        // The recorder always appends in timestamp order, so binary search is
        // O(log n) per encoded video frame rather than resorting all samples.
        let count = points.count
        guard count <= 60_000,
              points[0].time.isFinite, points[0].time >= 0 else { return nil }
        func filtered(_ i: Int) -> CGPoint {
            let a = points[i]
            let prior = points[max(0, i - 1)]
            let b = prior.visible == false ? a : prior
            let older = points[max(0, i - 2)]
            let c = prior.visible == false || older.visible == false ? b : older
            return CGPoint(x: 0.6 * a.x + 0.3 * b.x + 0.1 * c.x,
                           y: 0.6 * a.y + 0.3 * b.y + 0.1 * c.y)
        }
        if seconds < points[0].time { return nil }
        if seconds >= points[count - 1].time {
            guard points[count - 1].visible != false,
                  seconds - points[count - 1].time <= 0.25 else { return nil }
            return filtered(count - 1)
        }
        var lo = 1, hi = count - 1
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if points[mid].time < seconds { lo = mid + 1 }
            else { hi = mid }
        }
        let before = points[lo - 1], after = points[lo]
        if seconds == after.time {
            return after.visible == false ? nil : filtered(lo)
        }
        guard before.visible != false else { return nil }
        if after.visible == false { return filtered(lo - 1) }
        let span = after.time - before.time
        guard span > 0, span.isFinite else { return filtered(lo) }
        let t = CGFloat(min(1, max(0, (seconds - before.time) / span)))
        let from = filtered(lo - 1), to = filtered(lo)
        return CGPoint(x: from.x + (to.x - from.x) * t,
                       y: from.y + (to.y - from.y) * t)
    }

    public init(points: [AOMCursorPoint], clicks: [AOMClickEvent]? = nil, keystrokes: [AOMKeystrokeEvent]? = nil,
                activity: [AOMActivityEvent]? = nil, pointerInVideo: Bool? = nil) {
        self.points = points; self.clicks = clicks; self.keystrokes = keystrokes; self.activity = activity
        self.pointerInVideo = pointerInVideo
    }
}

/// Bounded cursor sampling that always covers the whole recording.
///
/// The recorder samples the pointer every 50 ms, and a track holds at most
/// 60,000 points — 50 minutes. Until 3.3.0 later samples were dropped
/// silently, so the last 15 minutes of a 65-minute recording had no pointer
/// at all (audit F06: `smoothedPosition(at: 3001)` was nil). Now, when the
/// buffer fills, the sampler keeps every other point and doubles its spacing:
/// 50 ms resolution up to 50 minutes, 100 ms up to 100 minutes, 200 ms up to
/// 200 minutes, and so on, always within the sidecar limits. Points on either
/// side of a visibility change are kept on the first thinning pass, so
/// hidden intervals keep their edges.
public struct AOMCursorSampler {
    public static let capacity = 60_000
    /// 7.22 (DeepSeek 7.21 report §4.4): the recorder samples at 60 Hz. The
    /// buffer thins to 30 Hz after about 16 minutes, 15 Hz after 33, …
    public static let recordingSpacing: Double = 1.0 / 60
    public let capacity: Int
    /// The recorder's sampling interval (50 ms).
    public let baseSpacing: Double
    public private(set) var points: [AOMCursorPoint] = []
    /// The target spacing between kept samples; doubles with each thinning.
    public private(set) var spacing: Double
    /// Samples come from a run-loop timer and arrive 48–55 ms apart, not at
    /// exactly 50 ms. Spacing is enforced with half a sampling interval of
    /// slack, so jitter never drops a sample before the first thinning and
    /// the average spacing after it stays at the target.
    private var minimumGap: Double { spacing - baseSpacing * 0.5 }

    public init(spacing: Double = 0.05, capacity: Int = AOMCursorSampler.capacity) {
        baseSpacing = max(0.001, spacing)
        self.spacing = baseSpacing
        self.capacity = max(16, capacity)
        points.reserveCapacity(min(self.capacity, 4_096))
    }

    public mutating func removeAll() {
        points.removeAll(keepingCapacity: true)
        spacing = baseSpacing
    }

    public mutating func append(_ point: AOMCursorPoint) {
        guard point.time.isFinite, point.x.isFinite, point.y.isFinite else { return }
        if let last = points.last {
            guard point.time >= last.time else { return }
            let changed = (point.visible ?? true) != (last.visible ?? true)
            // Closer than the current spacing only visibility changes are kept.
            guard changed || point.time - last.time >= minimumGap else { return }
        }
        points.append(point)
        if points.count >= capacity { thin() }
    }

    private mutating func thin() {
        var preserveTransitions = true
        repeat {
            spacing *= 2
            points = Self.thinned(points, spacing: minimumGap, preserveTransitions: preserveTransitions)
            // A pointer that flickers in and out of the area on every sample
            // has nothing to drop but transitions; the next pass ignores them
            // so the track stays bounded whatever the input.
            preserveTransitions = false
        } while points.count > capacity * 3 / 4 && spacing < 3_600 // 7.27: never past an hour
    }

    /// Keeps the first and last point, visibility transitions (optionally)
    /// and every point at least `spacing` after the previous kept one.
    public static func thinned(_ points: [AOMCursorPoint], spacing: Double, preserveTransitions: Bool) -> [AOMCursorPoint] {
        guard points.count > 2 else { return points }
        var kept: [AOMCursorPoint] = []
        kept.reserveCapacity(points.count / 2 + 16)
        var lastKept = -Double.infinity
        for index in points.indices {
            let point = points[index]
            let visible = point.visible ?? true
            let edge = index == points.startIndex || index == points.index(before: points.endIndex)
            let transition = preserveTransitions && (
                (index > points.startIndex && (points[index - 1].visible ?? true) != visible) ||
                (index + 1 < points.endIndex && (points[index + 1].visible ?? true) != visible))
            if edge || transition || point.time - lastKept >= spacing {
                kept.append(point)
                lastKept = point.time
            }
        }
        return kept
    }
}

public struct AOMClickEvent: Codable, Equatable, Sendable {
    public var time: Double
    public var x: Double
    public var y: Double
    public var button: Int = 0
    public var isValid: Bool { time.isFinite && time >= 0 && x.isFinite && y.isFinite && (0...1).contains(x) && (0...1).contains(y) && (0...2).contains(button) }

    public init(time: Double, x: Double, y: Double, button: Int = 0) { self.time = time; self.x = x; self.y = y; self.button = button }
}

/// 7.63 (Ghidra report §2 #4, CleanShot X 5's Smart Zoom): a moment of
/// typing (at the text caret, else the pointer) or scrolling (at the pointer).
/// The time and place only — never a key.
public struct AOMActivityEvent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case typing, scrolling }
    public var time: Double
    public var x: Double
    public var y: Double
    public var kind: Kind
    public var isValid: Bool { time.isFinite && time >= 0 && x.isFinite && y.isFinite && (0...1).contains(x) && (0...1).contains(y) }

    public init(time: Double, x: Double, y: Double, kind: Kind) { self.time = time; self.x = x; self.y = y; self.kind = kind }
}

public struct AOMKeystrokeEvent: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var time: Double
    public var label: String
    public var duration: Double = 1.4
    public var isValid: Bool { time.isFinite && time >= 0 && duration.isFinite && (0.1...10).contains(duration) && !label.isEmpty && label.count <= 80 }

    public init(id: UUID = UUID(), time: Double, label: String, duration: Double = 1.4) {
        self.id = id; self.time = time; self.label = label; self.duration = duration
    }
}


/// 7.22 (DeepSeek 7.21 report §4.4): the One Euro filter (Casiez, Roussel and
/// Vogel, CHI 2012) over a recorded track — strong smoothing while the
/// pointer is nearly still (no hand jitter in a zoomed shot), little lag
/// while it moves fast. Coordinates are normalised to the frame, so `beta`
/// is the pixel-space 0.007 scaled by a typical 1,200 px frame.
public enum AOMOneEuroFilter {
    public static func filter(_ points: [AOMCursorPoint], minCutoff: Double = 1.0, beta: Double = 8.0,
                       derivativeCutoff: Double = 1.0) -> [AOMCursorPoint] {
        guard points.count > 2 else { return points }
        func alpha(_ cutoff: Double, _ dt: Double) -> Double {
            let tau = 1 / (2 * Double.pi * cutoff)
            return 1 / (1 + tau / dt)
        }
        var out = points
        var x = points[0].x, y = points[0].y
        var dx = 0.0, dy = 0.0
        var lastTime = points[0].time
        for index in points.indices.dropFirst() {
            let point = points[index]
            let previous = points[index - 1]
            // A hidden stretch (pointer outside the area) restarts the filter
            // where the pointer comes back, instead of sliding in from the edge.
            if point.visible == false || previous.visible == false {
                x = point.x; y = point.y; dx = 0; dy = 0; lastTime = point.time
                continue
            }
            let dt = max(1e-3, point.time - lastTime)
            lastTime = point.time
            let rawDX = (point.x - x) / dt, rawDY = (point.y - y) / dt
            let ad = alpha(derivativeCutoff, dt)
            dx += ad * (rawDX - dx); dy += ad * (rawDY - dy)
            let speed = (dx * dx + dy * dy).squareRoot()
            let a = alpha(minCutoff + beta * speed, dt)
            x += a * (point.x - x); y += a * (point.y - y)
            out[index].x = min(1, max(0, x)); out[index].y = min(1, max(0, y))
        }
        return out
    }
}
