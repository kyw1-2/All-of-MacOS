import AOMCore
import AppKit

/// Direction-sensitive $1-style recognizer. No ML, network, or idle timers.
enum DrawingRecognizer {
    static let points = 48
    private static func interpolate(_ source: [DrawingPoint], distances: [Double],
                                    total: Double, at fraction: Double) -> DrawingPoint {
        guard total > 0.00001 else { return source[0] }
        let length = fraction * total
        var accumulated = 0.0
        for (i, segment) in distances.enumerated() {
            if accumulated + segment >= length {
                let t = segment > 0 ? (length - accumulated) / segment : 0
                return DrawingPoint(x: source[i].x + (source[i+1].x - source[i].x) * t,
                                    y: source[i].y + (source[i+1].y - source[i].y) * t)
            }
            accumulated += segment
        }
        return source.last!
    }
    static func normalized(_ raw: [DrawingPoint]) -> [DrawingPoint]? {
        guard raw.count >= 8 && raw.count <= 1024,
              raw.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let xs = raw.map(\.x), ys = raw.map(\.y)
        let minX = xs.min() ?? 0, minY = ys.min() ?? 0
        let width = (xs.max() ?? 0) - minX
        let height = (ys.max() ?? 0) - minY
        let scale = max(width, height)
        guard scale > 0.00001 else { return nil }
        let normalized = raw.map { DrawingPoint(x: ($0.x - minX)/scale,
                                                 y: ($0.y - minY)/scale) }
        let distances = zip(normalized, normalized.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let total = distances.reduce(0, +)
        return (0..<points).map {
            interpolate(normalized, distances: distances, total: total, at: Double($0) / Double(points - 1))
        }
    }
    /// 0 = identical, larger values = less similar. Stroke direction is preserved.
    static func distance(_ candidate: [DrawingPoint], _ template: [DrawingPoint]) -> Double? {
        guard let a = normalized(candidate), let b = normalized(template) else { return nil }
        return zip(a,b).reduce(0.0) { $0 + hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y) } / Double(points)
    }
    static func certainty(from distance: Double) -> Double {
        max(0, min(1, 1 - distance / 0.7))
    }
    static func score(_ input: [DrawingPoint], template: [DrawingPoint], directionIndependent: Bool) -> Double? {
        guard let forward = distance(input, template) else { return nil }
        guard directionIndependent, let reverse = distance(input, Array(template.reversed())) else { return forward }
        return min(forward, reverse)
    }
    /// The gesture's own certainty decides. 9.16: a fixed limit of 70% stood
    /// beside it, so the slider's half below that changed nothing.
    static func bestMatch(_ input: [DrawingPoint], among triggers: [Trigger]) -> Trigger? {
        let scores = triggers.compactMap { trigger -> (Trigger,Double)? in
            let distances = trigger.drawingSamples.compactMap {
                score(input, template: $0, directionIndependent: trigger.drawingIgnoreDirection)
            }
            guard let distance = distances.min(),
                  certainty(from: distance) >= trigger.drawingCertainty else { return nil }
            return (trigger, distance)
        }.sorted { $0.1 < $1.1 }
        guard let best = scores.first else { return nil }
        // Ambiguous templates should not accidentally execute a competing action.
        if scores.count > 1 && scores[1].1 - best.1 < 0.045 { return nil }
        return best.0
    }
}

/// A stroke while it is drawn. When it has 256 points every other one goes
/// and half as many are taken from there, so they stay evenly apart and the
/// end is kept. 9.2 (re-review 07-21): after 256, two to four seconds, the
/// rest was left out and the last place joined by a straight line.
struct DrawingStroke {
    static let limit = 256
    private(set) var points: [DrawingPoint] = []
    private var seen = 0
    private var every = 1

    mutating func add(_ point: DrawingPoint) {
        defer { seen += 1 }
        guard seen % every == 0 else { return }
        points.append(point)
        guard points.count == Self.limit else { return }
        points = stride(from: 0, to: points.count, by: 2).map { points[$0] }
        every *= 2
    }

    /// Where it ended, which always counts.
    mutating func end(at point: DrawingPoint) { points.append(point) }
}

/// Drawing mode: hold Control+Option and drag the trackpad pointer with one finger.
/// Observes gestures only when enabled drawing triggers exist. Does not swallow events.
///
/// 9.2 (re-review 07-20): it hears clicks, and drags only from a click with
/// both keys to its end. It woke at every move of every drag in every app.
final class DrawingGestureMonitor {
    private var clicks: [Any] = []
    private var drags: [Any] = []
    private var triggers: [Trigger] = []
    private var groups: [ActivationGroup] = []
    private var stroke = DrawingStroke()
    private var started: CGPoint?
    private var startedApp: String?
    private var drawing = false

    func registerTriggers(_ all: [Trigger], groups: [ActivationGroup]) {
        stop()
        triggers = all.filter { trigger in
            guard trigger.isEnabled, !trigger.drawingSamples.isEmpty else { return false }
            if case .drawingPattern = trigger.input { return true }
            return false
        }
        self.groups = groups
        guard !triggers.isEmpty else { return }
        clicks = monitors(for: .leftMouseDown)
    }

    /// In AOM's windows and in every other app's.
    private func monitors(for events: NSEvent.EventTypeMask) -> [Any] {
        let own = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            self?.process(event)
            return event
        }
        let others = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            self?.process(event)
        }
        return [own, others].compactMap { $0 }
    }

    /// A place on the screen as the shapes count it. 9.2: theirs grow
    /// downwards and the screen's upwards, so Up matched Down, Down matched
    /// Up, and of the rest only Left and Right were recognized.
    static func sample(at point: CGPoint) -> DrawingPoint { DrawingPoint(x: Double(point.x), y: -Double(point.y)) }

    private func reset() {
        stroke = DrawingStroke(); started = nil; startedApp = nil; drawing = false
        drags.forEach(NSEvent.removeMonitor)
        drags = []
    }
    private func process(_ event: NSEvent) {
        guard TriggerSuppression.shared.allows(kind: .drawing) else { reset(); return }
        let flags = event.modifierFlags
        let active = flags.contains(.control) && flags.contains(.option)
        switch event.type {
        case .leftMouseDown:
            reset()
            guard active, AutomationGate.isOn else { return }
            started = NSEvent.mouseLocation
            startedApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            drawing = true
            stroke.add(Self.sample(at: NSEvent.mouseLocation))
            drags = monitors(for: [.leftMouseDragged, .leftMouseUp])
        case .leftMouseDragged:
            guard drawing else { return }
            guard active, startedApp == NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { reset(); return }
            stroke.add(Self.sample(at: NSEvent.mouseLocation))
        case .leftMouseUp:
            defer { reset() }
            guard drawing, active, let origin = started,
                  startedApp == NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                  stroke.points.count >= 8 else { return }
            let last = NSEvent.mouseLocation
            stroke.end(at: Self.sample(at: last))
            let path = stroke.points
            let minX = path.map(\.x).min() ?? 0, maxX = path.map(\.x).max() ?? 0
            let minY = path.map(\.y).min() ?? 0, maxY = path.map(\.y).max() ?? 0
            guard hypot(maxX-minX,maxY-minY) >= 35, hypot(Double(last.x-origin.x), Double(last.y-origin.y)) >= 0 else { return }
            let front = startedApp
            let candidates = triggers.filter { DrawingRecognizer.bestMatch(path, among: [$0]) != nil }
            guard !candidates.isEmpty else { return }
            let scoped = TriggerResolver.resolve(candidates, payload: true, frontBundleID: front,
                payloadOf: { _ in true }, appBundleIDOf: { $0.appBundleID },
                groups: groups, activationGroupIDOf: { $0.activationGroupID })
            guard let winner = DrawingRecognizer.bestMatch(path, among: scoped) else {
                AutomationRuns.missedScope(candidates.map { ($0.id, $0.appBundleID, $0.activationGroupID) })
                return
            }
            ActionExecutor.fire(triggerID: winner.id, fallbackActions: winner.actions)
            LiveTouchState.shared.flashTrigger(winner.id)
            GestureHUDSignal.post(name: winner.displayName, actions: winner.actions)
        default: break
        }
    }
    func stop() {
        clicks.forEach(NSEvent.removeMonitor)
        clicks = []
        reset()
    }
    deinit { stop() }
}
