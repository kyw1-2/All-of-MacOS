import AppKit
import Foundation

/// Recognises a shake in a stream of pointer positions: several fast
/// left-right reversals, each stroke long enough to be deliberate. Pure and
/// clock-free (times come with the samples), so traces are unit-tested.
public struct FilesShakeDetector {
    public struct Tuning: Equatable {
        /// Horizontal travel a stroke needs before its reversal counts (points).
        var minimumStroke: CGFloat
        /// Reversals that have to fall inside `window`.
        var reversals: Int
        public var window: TimeInterval
        /// A slower stroke breaks the shake.
        var maximumStrokeTime: TimeInterval
        /// Back-travel below this is jitter, not a reversal (points).
        var jitter: CGFloat = 4
    }

    public static func tuning(for sensitivity: FilesShakeSensitivity) -> Tuning {
        switch sensitivity {
        // design-3.4.0 b.17: three direction changes within half a second.
        case .medium: return Tuning(minimumStroke: 40, reversals: 3, window: 0.5, maximumStrokeTime: 0.25)
        case .low: return Tuning(minimumStroke: 70, reversals: 4, window: 0.6, maximumStrokeTime: 0.25)
        case .high: return Tuning(minimumStroke: 24, reversals: 3, window: 0.7, maximumStrokeTime: 0.35)
        }
    }

    public var tuning: Tuning
    private var lastX: CGFloat?
    private var direction: CGFloat = 0
    private var travel: CGFloat = 0
    private var strokeStart: TimeInterval = 0
    private var opposite: CGFloat = 0
    private var oppositeStart: TimeInterval = 0
    private var reversalTimes: [TimeInterval] = []

    public init(tuning: Tuning) { self.tuning = tuning }
    public init(sensitivity: FilesShakeSensitivity) { self.init(tuning: Self.tuning(for: sensitivity)) }

    public mutating func reset() {
        lastX = nil
        direction = 0
        travel = 0
        opposite = 0
        reversalTimes.removeAll()
    }

    /// Feeds one sample; true when it completes a shake (the detector then
    /// starts over).
    public mutating func add(x: CGFloat, time: TimeInterval) -> Bool {
        defer { lastX = x }
        guard let lastX else { strokeStart = time; return false }
        let dx = x - lastX
        guard abs(dx) >= 0.5 else { return false }
        let sign: CGFloat = dx > 0 ? 1 : -1
        if direction == 0 {
            direction = sign
            travel = abs(dx)
            strokeStart = time
            return false
        }
        if sign == direction {
            // A little back-travel that never added up was jitter: net it out.
            travel = max(0, travel - opposite) + abs(dx)
            opposite = 0
            return false
        }
        // Moving against the stroke: jitter until it adds up.
        if opposite == 0 { oppositeStart = time }
        opposite += abs(dx)
        guard opposite >= tuning.jitter else { return false }
        let strokeTime = oppositeStart - strokeStart
        if travel >= tuning.minimumStroke && strokeTime <= tuning.maximumStrokeTime {
            reversalTimes.append(oppositeStart)
        } else if strokeTime > tuning.maximumStrokeTime {
            reversalTimes.removeAll()
        }
        direction = sign
        travel = opposite
        strokeStart = oppositeStart
        opposite = 0
        reversalTimes.removeAll { oppositeStart - $0 > tuning.window }
        if reversalTimes.count >= tuning.reversals {
            reset()
            return true
        }
        return false
    }
}

/// Watches file drags for a shake (and, when chosen, a Shift press) and opens
/// the Drop Shelf at the pointer. The monitors exist only while one of the two
/// switches is on and AOM may act; outside a drag they do nothing.
@MainActor
public final class FilesShakeMonitor {
    public static let shared = FilesShakeMonitor()

    public var onShake: ((NSPoint) -> Void)?
    private var monitors: [Any] = []
    private var detector = FilesShakeDetector(sensitivity: .medium)
    private var dragBaseline: Int?
    private var dragHandled = false
    /// 9.2 (re-review 10-30): the drag carries something, by the drag pasteboard.
    /// Until it does, a drag (selecting text, moving a window) is only asked
    /// about ten times a second.
    private var dragCarries = false
    private var nextAsk: TimeInterval = 0
    private var shiftEnabled = false
    private var shakeEnabled = false
    private var edgeEnabled = false
    private var isExcluded: (String?) -> Bool = { _ in false }

    public func configure(shake: Bool, shift: Bool, edge: Bool = false, sensitivity: FilesShakeSensitivity,
                          isExcluded: @escaping (String?) -> Bool) {
        self.isExcluded = isExcluded
        detector = FilesShakeDetector(sensitivity: sensitivity)
        shakeEnabled = shake
        shiftEnabled = shift
        edgeEnabled = edge
        stop()
        if shake || shift || edge { install() }
    }

    public func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        dragBaseline = nil
    }

    private func install() {
        guard monitors.isEmpty else { return }
        var mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if shiftEnabled { mask.insert(.flagsChanged) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in
            MainActor.assumeIsolated { FilesShakeMonitor.shared.handle(event) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            MainActor.assumeIsolated { FilesShakeMonitor.shared.handle(event) }
            return event
        }) { monitors.append(local) }
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            // The drag pasteboard changes when a drag starts; remembering its
            // count now tells a new file drag from text selection or a
            // window move, which drag the mouse without it.
            dragBaseline = NSPasteboard(name: .drag).changeCount
            dragHandled = false
            dragCarries = false
            nextAsk = 0
            detector.reset()
        case .leftMouseUp:
            dragBaseline = nil
            detector.reset()
        case .leftMouseDragged:
            guard shakeEnabled || edgeEnabled, !dragHandled, let baseline = dragBaseline else { return }
            if !dragCarries {
                guard event.timestamp >= nextAsk else { return }
                nextAsk = event.timestamp + 0.1
                guard NSPasteboard(name: .drag).changeCount != baseline else { return }
                dragCarries = true
            }
            let location = NSEvent.mouseLocation
            if edgeEnabled, let edge = FilesEdgeDetector.edge(at: location, screens: AOMScreenCoords.screenFrames) {
                // The shelf opens beside the edge, inside the screen, so the drop lands on it.
                trigger(at: FilesEdgeDetector.shelfPoint(for: edge, at: location))
                return
            }
            if shakeEnabled, detector.add(x: location.x, time: event.timestamp) { trigger(at: location) }
        case .flagsChanged:
            guard shiftEnabled, !dragHandled, dragBaseline != nil, NSEvent.pressedMouseButtons & 1 == 1,
                  event.modifierFlags.contains(.shift) else { return }
            trigger(at: NSEvent.mouseLocation)
        default:
            break
        }
    }

    private func trigger(at point: NSPoint) {
        guard let baseline = dragBaseline, Self.isFileDrag(baseline: baseline) else { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard AOMAppHooks.automationAllows(.mouse), !AOMAppHooks.isPausedForApp(front), !isExcluded(front) else { return }
        dragHandled = true
        onShake?(point)
    }

    /// A drag that started after `baseline` and carries files (or promised files).
    static func isFileDrag(baseline: Int, pasteboard: NSPasteboard = NSPasteboard(name: .drag)) -> Bool {
        guard pasteboard.changeCount != baseline else { return false }
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        let fileTypes: Set<String> = [NSPasteboard.PasteboardType.fileURL.rawValue, "NSFilenamesPboardType",
                                      "com.apple.NSFilePromiseItemMetaData", "com.apple.pasteboard.promised-file-url",
                                      "com.apple.pasteboard.promised-file-content-type"]
        return !types.isDisjoint(with: fileTypes)
    }
}

/// 7.23 (DeepSeek design reference §2.5): "against the edge" for a drag —
/// within two points of the left or right edge of a screen, where no other
/// screen continues. Pure, so arrangements are unit-tested.
public enum FilesEdgeDetector {
    public enum Edge: Equatable { case left(CGRect), right(CGRect) }

    public static let margin: CGFloat = 2

    public static func edge(at point: NSPoint, screens: [CGRect]) -> Edge? {
        guard let screen = screens.first(where: { $0.insetBy(dx: -1, dy: 0).contains(point) }) else { return nil }
        func continues(_ x: CGFloat) -> Bool {
            screens.contains { $0 != screen && $0.contains(CGPoint(x: x, y: point.y)) }
        }
        if point.x <= screen.minX + margin, !continues(screen.minX - 4) { return .left(screen) }
        if point.x >= screen.maxX - margin - 1, !continues(screen.maxX + 4) { return .right(screen) }
        return nil
    }

    /// Where the shelf opens for an edge: its width in from the edge, at the pointer's height.
    static func shelfPoint(for edge: Edge, at point: NSPoint, width: CGFloat = 320) -> NSPoint {
        switch edge {
        case .left(let screen): return NSPoint(x: screen.minX + width / 2 + 12, y: point.y)
        case .right(let screen): return NSPoint(x: screen.maxX - width / 2 - 12, y: point.y)
        }
    }
}
