import AppKit

/// 7.27: AppKit (bottom-left origin) ↔ Quartz/AX (top-left origin) in one
/// place, and the screens' frames cached until the display set changes. The
/// flip was written out by hand in a dozen files, each asking `NSScreen` again.
public enum AOMScreenCoords {
    private static let lock = NSLock()
    private static var cachedFrames: [NSRect]?
    /// 7.27.1: registered once, outside `lock` (it used to be added while
    /// holding it, and the handler takes the same lock).
    private static let observer: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: nil) { _ in invalidate() }

    /// Every screen's frame in AppKit coordinates, the primary first.
    public static var screenFrames: [NSRect] {
        lock.lock()
        if let cachedFrames { lock.unlock(); return cachedFrames }
        lock.unlock()
        // Off main, read directly and leave the cache to main (no main.sync,
        // which could deadlock a thread main is waiting for).
        guard Thread.isMainThread else { return NSScreen.screens.map(\.frame) }
        _ = observer
        let frames = NSScreen.screens.map(\.frame)
        lock.lock()
        cachedFrames = frames
        lock.unlock()
        return frames
    }

    public static func invalidate() { lock.lock(); cachedFrames = nil; lock.unlock() }

    /// The primary screen's height: the flip axis between the two systems.
    public static var primaryHeight: CGFloat { screenFrames.first?.height ?? 0 }

    public static func toAppKit(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// 7.27: a counter that moves whenever this process changes UserDefaults,
/// so hot paths can cache settings instead of reading them per frame.
public enum AOMDefaultsGeneration {
    private static let lock = NSLock()
    private static var value: UInt64 = 0
    /// 7.27.1: a one-time registration outside `lock`, as above.
    private static let observer: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in bump() }

    public static var current: UInt64 {
        _ = observer
        lock.lock(); defer { lock.unlock() }
        return value
    }

    public static func bump() { lock.lock(); value &+= 1; lock.unlock() }
}
