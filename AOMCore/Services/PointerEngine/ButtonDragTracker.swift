import CoreGraphics
import Foundation

/// 9.5: a mouse button that is held and moved scrolls, or goes to another
/// desktop. Pressed and let go without moving it stays the click it was.
/// Pure: points and times in, what to do out.
public struct ButtonDragTracker {
    public enum Use: Int, CaseIterable, Sendable {
        case none, scroll, desktops

        public var title: String {
            switch self {
            case .none: "Nothing"
            case .scroll: "Scrolls"
            case .desktops: "Switches desktops"
            }
        }
    }

    public enum Way: Equatable, Sendable { case nextDesktop, previousDesktop, missionControl, appWindows }

    public enum Output: Equatable, Sendable {
        /// AOM's not to touch.
        case pass
        /// Kept from the app.
        case take
        /// It was a click after all.
        case click
        case scroll(dx: Double, dy: Double)
        case go(Way)
        /// Let go while it moved: points a second.
        case glide(dx: Double, dy: Double)
    }

    /// Less than this is a hand that shook.
    static let threshold = 5.0
    /// To the first desktop, and from one to the next.
    static let firstDesktop = 60.0, nextDesktop = 260.0
    static let leastGlide = 220.0

    public private(set) var button: Int?
    public var isCancelled: Bool { button != nil && use == .none }
    private var use = Use.none
    private var last = CGPoint.zero
    private var start = CGPoint.zero
    private var isMoving = false
    private var hasGone = false
    private var samples: [(time: TimeInterval, dx: Double, dy: Double)] = []

    public init() {}

    public mutating func down(_ button: Int, use: Use, at point: CGPoint) -> Output {
        // A second button while one is held is nothing of AOM's.
        guard use != .none, self.button == nil || self.button == button else { return .pass }
        (self.button, self.use, start, last, isMoving, hasGone, samples) = (button, use, point, point, false, false, [])
        return .take
    }

    public mutating func moved(_ button: Int, to point: CGPoint, time: TimeInterval) -> Output {
        guard self.button == button else { return .pass }
        if !isMoving {
            guard hypot(point.x - start.x, point.y - start.y) > Self.threshold else { return .take }
            isMoving = true
        }
        switch use {
        // Cancellation keeps the already swallowed button pair owned
        // until release. It must not become an unmatched native drag.
        case .none: return .take
        case .scroll:
            let dx = Double(point.x - last.x), dy = Double(point.y - last.y)
            last = point
            samples = samples.filter { time - $0.time < 0.08 } + [(time, dx, dy)]
            return .scroll(dx: dx, dy: dy)
        case .desktops:
            let dx = Double(point.x - last.x), dy = Double(point.y - last.y)
            let far = hasGone ? Self.nextDesktop : Self.firstDesktop
            if abs(dx) >= far, abs(dx) > abs(dy) {
                (last, hasGone) = (point, true)
                // As if the desktop were pulled along.
                return .go(dx < 0 ? .nextDesktop : .previousDesktop)
            }
            if !hasGone, abs(dy) >= far {
                (last, hasGone) = (point, true)
                return .go(dy < 0 ? .missionControl : .appWindows)
            }
            return .take
        }
    }

    public mutating func up(_ button: Int, time: TimeInterval) -> Output {
        guard self.button == button else { return .pass }
        defer { reset() }
        guard isMoving else { return .click }
        guard use == .scroll else { return .take }
        let recent = samples.filter { time - $0.time < 0.08 }
        guard let first = recent.first, recent.count > 1 else { return .take }
        let span = max(0.016, time - first.time)
        let dx = recent.reduce(0) { $0 + $1.dx } / span, dy = recent.reduce(0) { $0 + $1.dy } / span
        return hypot(dx, dy) >= Self.leastGlide ? .glide(dx: dx, dy: dy) : .take
    }

    /// Stop effects for this physical press permanently, even if the
    /// setting or foreground policy is restored before it is released.
    public mutating func cancelCurrent() {
        guard button != nil else { return }
        use = .none
        isMoving = true
        samples.removeAll()
    }

    public mutating func reset() {
        button = nil
        samples = []
        isMoving = false
    }
}

/// What a scroll goes on by itself: a little less each moment.
public struct ScrollGlide {
    private var dx: Double, dy: Double
    static let time = 0.32, end = 18.0

    public init(dx: Double, dy: Double) {
        let speed = hypot(dx, dy), most = 6_000.0
        let part = speed > most ? most / speed : 1
        (self.dx, self.dy) = (dx * part, dy * part)
    }

    /// Nil: it has come to rest.
    public mutating func step(_ seconds: Double) -> (dx: Double, dy: Double)? {
        guard hypot(dx, dy) > Self.end else { return nil }
        // The way covered while the speed falls evenly by its share.
        let left = exp(-seconds / Self.time), way = Self.time * (1 - left)
        defer { dx *= left; dy *= left }
        return (dx * way, dy * way)
    }
}
