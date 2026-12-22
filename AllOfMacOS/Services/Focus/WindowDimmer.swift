import AOMCore
import AppKit

/// 7.28 (DeepSeek roadmap-16 §2.7, HazeOver): everything behind the front
/// window is dimmed. One click-through overlay per display, just above
/// normal windows, with a hole where the front window is. Ordering an
/// overlay between another app's windows depends on window-server rules AOM
/// can't rely on, so the hole is drawn instead: the front window always
/// stays bright, whatever the stacking. Full-screen spaces get no overlay.
/// Off by default; the timer runs only while it is on.
@MainActor
final class WindowDimmer {
    static let shared = WindowDimmer()
    static let enabledKey = "AOMWindowDimEnabled"
    static let intensityKey = "AOMWindowDimIntensity"
    static let excludedKey = "AOMWindowDimExcluded"
    static let intensityRange: ClosedRange<Double> = 0.1...0.7
    static let defaultIntensity = 0.35
    static let interval: TimeInterval = 0.35

    private var overlays: [NSWindow] = []
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var lastHole: CGRect?
    private var lastAlpha: Double = -1

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    var intensity: Double {
        let stored = UserDefaults.standard.object(forKey: Self.intensityKey) as? Double ?? Self.defaultIntensity
        return min(Self.intensityRange.upperBound, max(Self.intensityRange.lowerBound, stored))
    }

    var excluded: [String] {
        get { UserDefaults.standard.stringArray(forKey: Self.excludedKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: Self.excludedKey) }
    }

    func start() {
        guard isEnabled, timer == nil, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { WindowDimmer.shared.update(force: true) }
            },
            center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { WindowDimmer.shared.update(force: true) }
            },
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { WindowDimmer.shared.rebuild() }
            },
            // 7.28.1 (check 7): no window-list reads while the Mac or its
            // displays sleep; one fresh read on wake.
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { WindowDimmer.shared.paused = true }
            },
            center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { WindowDimmer.shared.paused = true }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { WindowDimmer.shared.resume() }
            },
            center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { WindowDimmer.shared.resume() }
            },
        ]
        rebuild()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { _ in
            MainActor.assumeIsolated { WindowDimmer.shared.update(force: false) }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate(); timer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        paused = false
        overlays.forEach { $0.orderOut(nil) }
        overlays.removeAll()
        lastHole = nil
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { start() } else { stop() }
        GestureHUD.shared.show(title: on ? "Dimming behind the front window" : "Window dimming off", icon: "circle.lefthalf.filled")
    }

    func toggle() { setEnabled(!isEnabled) }

    /// After a slider move: draw again at the new strength.
    func intensityChanged() { update(force: true) }

    private func rebuild() {
        overlays.forEach { $0.orderOut(nil) }
        overlays = NSScreen.screens.map(Self.makeOverlay)
        lastHole = nil
        update(force: true)
    }

    private static func makeOverlay(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        // No .fullScreenAuxiliary: a full-screen app's space stays undimmed.
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.setAccessibilityElement(false)
        window.contentView = DimOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
        window.setFrame(screen.frame, display: false)
        return window
    }

    /// Set while the Mac or its displays sleep (7.28.1).
    private var paused = false

    private func resume() {
        paused = false
        update(force: true)
    }

    private func update(force: Bool) {
        guard isEnabled, !paused else { return }
        guard let app = NSWorkspace.shared.frontmostApplication,
              !(app.bundleIdentifier.map(excluded.contains) ?? false) else { hideAll(); return }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let topLeft = Self.frontWindowRect(list, pid: app.processIdentifier) else { hideAll(); return }
        let hole = AOMScreenCoords.toAppKit(topLeft)
        let alpha = intensity
        guard force || hole != lastHole || alpha != lastAlpha else { return }
        lastHole = hole
        lastAlpha = alpha
        for window in overlays {
            guard let view = window.contentView as? DimOverlayView else { continue }
            let frame = window.frame
            view.alpha = CGFloat(alpha)
            view.hole = frame.intersects(hole) ? hole.offsetBy(dx: -frame.minX, dy: -frame.minY) : nil
            if !window.isVisible { window.orderFrontRegardless() }
        }
    }

    private func hideAll() {
        lastHole = nil
        overlays.forEach { $0.orderOut(nil) }
    }

    /// Pure: the frame (top-left coordinates) of `pid`'s frontmost real
    /// window in a front-to-back CGWindowList: layer 0, visible, larger than
    /// 60 × 60 pt. Nil when the app shows none (the Finder desktop).
    static func frontWindowRect(_ list: [[String: Any]], pid: pid_t) -> CGRect? {
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 else { continue }
            if let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha < 0.05 { continue }
            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= 60, rect.height >= 60 else { continue }
            return rect
        }
        return nil
    }
}

/// Black at the chosen strength, with a rounded hole for the front window.
final class DimOverlayView: NSView {
    var hole: NSRect? { didSet { if hole != oldValue { needsDisplay = true } } }
    var alpha: CGFloat = 0.35 { didSet { if alpha != oldValue { needsDisplay = true } } }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()
        let path = NSBezierPath(rect: bounds)
        if let hole {
            path.append(NSBezierPath(roundedRect: hole, xRadius: AOMRadius.well, yRadius: AOMRadius.well))
            path.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(alpha).setFill()
        path.fill()
    }
}
