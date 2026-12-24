import AOMCore
import AppKit

/// 7.28 (DeepSeek roadmap-16 §2.7, HazeOver): everything behind the front
/// window is dimmed. One click-through overlay per display, just above
/// normal windows, with a hole where the front window is. Ordering an
/// overlay between another app's windows depends on window-server rules AOM
/// can't rely on, so the hole is drawn instead: the front window always
/// stays bright, whatever the stacking. Full-screen spaces get no overlay.
/// Off by default; the timer runs only while it is on.
///
/// 9.2 (re-review 09-9): the app in front tells when its window moves, changes
/// its size or gives way to another, and the window server is asked about that
/// one window. Every window on the screen was listed three times a second.
@MainActor
final class WindowDimmer {
    static let shared = WindowDimmer()
    static let enabledKey = "AOMWindowDimEnabled"
    static let intensityKey = "AOMWindowDimIntensity"
    static let excludedKey = "AOMWindowDimExcluded"
    static let intensityRange: ClosedRange<Double> = 0.1...0.7
    static let defaultIntensity = 0.35
    static let interval: TimeInterval = 0.35
    /// While the app in front tells: for what it might leave out.
    static let slowInterval: TimeInterval = 2

    private var overlays: [(window: NSWindow, dark: DarkScreen)] = []
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var front: (id: CGWindowID, pid: pid_t)?
    private var news: WindowNews?
    private var listening: DispatchWorkItem?
    private var looking: DispatchWorkItem?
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
        look(every: Self.interval)
        rebuild()
    }

    private func look(every interval: TimeInterval) {
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { WindowDimmer.shared.update(force: false) }
        }
        timer.tolerance = interval / 4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate(); timer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        paused = false
        follow(nil)
        overlays.forEach { $0.window.orderOut(nil) }
        overlays.removeAll()
        lastHole = nil
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { start() } else { stop() }
        GestureHUD.shared.show(title: on ? "Dimming behind the front window" : "Window dimming off", icon: "circle.lefthalf.filled")
    }

    func toggle() { setEnabled(!isEnabled) }

    /// After its preferences were put back.
    func readAgain() {
        if !isEnabled { stop() } else if timer == nil { start() } else { update(force: true) }
    }

    /// After a slider move: draw again at the new strength.
    func intensityChanged() { update(force: true) }

    private func rebuild() {
        overlays.forEach { $0.window.orderOut(nil) }
        overlays = NSScreen.screens.map(Self.makeOverlay)
        lastHole = nil
        update(force: true)
    }

    private static func makeOverlay(for screen: NSScreen) -> (window: NSWindow, dark: DarkScreen) {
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
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        let dark = DarkScreen(alpha: CGFloat(shared.intensity), scale: screen.backingScaleFactor)
        view.layer?.addSublayer(dark.root)
        window.contentView = view
        window.setFrame(screen.frame, display: false)
        return (window, dark)
    }

    /// Set while the Mac or its displays sleep (7.28.1).
    private var paused = false

    private func resume() {
        paused = false
        update(force: true)
    }

    private func update(force: Bool) {
        guard isEnabled, timer != nil, !paused else { return }
        guard let app = NSWorkspace.shared.frontmostApplication,
              !(app.bundleIdentifier.map(excluded.contains) ?? false) else {
            follow(nil)
            look(every: Self.slowInterval) // another app in front is told of
            hideAll()
            return
        }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let window = Self.frontWindow(list, pid: app.processIdentifier) else {
            follow(nil)
            look(every: Self.interval)
            hideAll()
            return
        }
        if front?.id != window.id { follow((window.id, app.processIdentifier)) }
        dim(around: window.frame, force: force)
    }

    /// A window of the app in front: heard a moment after it came there, so
    /// that passing by an app asks nothing of it.
    private func follow(_ window: (id: CGWindowID, pid: pid_t)?) {
        front = window
        news = nil
        listening?.cancel()
        listening = nil
        guard window != nil else { return }
        look(every: Self.interval)
        let work = DispatchWorkItem { MainActor.assumeIsolated { WindowDimmer.shared.listen() } }
        listening = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func listen() {
        guard timer != nil, let front, front.pid != ProcessInfo.processInfo.processIdentifier, AOMPermissionCache.accessibilityTrusted,
              let window = AOMAX.focusedWindow(pid: front.pid) else { return }
        news = WindowNews(of: window, pid: front.pid) { WindowDimmer.shared.heard() }
        if news?.tellsOfMoves == true { look(every: Self.slowInterval) }
    }

    private func heard() {
        guard isEnabled, !paused, let front else { return }
        if let info = WindowInfoQuery.descriptions(for: [front.id])?.first,
           (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true, let frame = Self.frame(info) {
            dim(around: frame, force: false)
        }
        // Another window may have come to the front: one look at all of them
        // when the news has stopped, not at every step of a drag.
        looking?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { WindowDimmer.shared.update(force: false) } }
        looking = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func dim(around topLeft: CGRect, force: Bool) {
        let hole = AOMScreenCoords.toAppKit(topLeft)
        let alpha = intensity
        guard force || hole != lastHole || alpha != lastAlpha else { return }
        lastHole = hole
        lastAlpha = alpha
        for (window, dark) in overlays {
            let frame = window.frame
            dark.alpha = CGFloat(alpha)
            dark.show(hole: frame.intersects(hole) ? hole.offsetBy(dx: -frame.minX, dy: -frame.minY) : nil,
                      radius: AOMRadius.well, in: CGRect(origin: .zero, size: frame.size))
            if !window.isVisible { window.orderFrontRegardless() }
        }
    }

    private func hideAll() {
        lastHole = nil
        overlays.forEach { $0.window.orderOut(nil) }
    }

    private static func frame(_ info: [String: Any]) -> CGRect? {
        (info[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
    }

    /// Pure: `pid`'s frontmost real window (its frame in top-left coordinates)
    /// in a front-to-back CGWindowList: layer 0, visible, larger than
    /// 60 × 60 pt. Nil when the app shows none (the Finder desktop).
    static func frontWindow(_ list: [[String: Any]], pid: pid_t) -> (id: CGWindowID, frame: CGRect)? {
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 else { continue }
            if let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha < 0.05 { continue }
            guard let frame = frame(info), frame.width >= 60, frame.height >= 60 else { continue }
            return ((info[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0, frame)
        }
        return nil
    }
}
