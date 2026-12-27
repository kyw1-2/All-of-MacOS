import AppKit

/// 9.2 ("I open the launcher, I take a capture, and AOM's window jumps up"): a
/// window nobody sees that has AOM's keys while AOM is in front for anything
/// but its main window.
///
/// macOS raises an app's main window by itself in two moments: when the app
/// comes forward and no other window of it waits for the keys, and when the
/// window that has them closes. With AOM's window open behind other apps, that
/// was every question, file picker, capture editor and link. The fixes since
/// 7.43 put the window back afterwards, so it flashed at best. With this window
/// there to take the keys, macOS never looks for the main one.
///
/// It comes before AOM activates itself, or when another app brings AOM
/// forward, and goes when AOM is no longer in front or the person opens the
/// main window. Left with the keys, it gives them back to the app they came from.
@MainActor
public final class AOMStandIn {
    public static let shared = AOMStandIn { AOMOverlayActivation.mainWindow }

    private final class Window: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
        /// A key typed in the moment before the keys are back does nothing.
        override func keyDown(with event: NSEvent) {}
    }

    private struct Used { weak var window: NSWindow? }

    /// How long AOM has to show the window it came forward for; the same when
    /// another app brought it forward (a link); and how soon the keys go back
    /// once a window of AOM's is gone: time for the next one to open.
    public nonisolated static let ownPatience: TimeInterval = 2
    static let outsidePatience: TimeInterval = 0.5
    static let closingPatience: TimeInterval = 0.05
    /// How often each app is asked to take the keys back.
    static let rounds = 3

    private let mainWindow: () -> NSWindow?
    private var window: Window?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?

    public private(set) var isUp = false
    /// AOM came forward by itself, for a window of its own.
    private var cameByItself = false
    private var expectedUntil: TimeInterval = -.infinity
    /// The app in front when AOM came forward.
    private var front: NSRunningApplication?
    /// AOM's windows that had the keys since then, the last one last.
    private var used: [Used] = []
    private var somethingShowed = false
    /// How many apps were asked to take the keys back.
    private var tries = 0

    private var mainWindowIsChosen = false
    private var askedForMainWindow: TimeInterval = -.infinity

    init(mainWindow: @escaping () -> NSWindow?) { self.mainWindow = mainWindow }

    /// Whether AOM is the app in front. `NSApp.isActive` also says yes while a
    /// panel of AOM's has the keys over another app.
    public static var isInFront: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    public func owns(_ window: NSWindow) -> Bool { window === self.window }

    /// Once the main window is known.
    public func install() {
        guard observers.isEmpty else { return }
        mainWindowIsChosen = Self.isInFront
        func on(_ name: Notification.Name, _ work: @escaping @MainActor (AOMStandIn, NSWindow?) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated { if let self { work(self, window) } }
            })
        }
        on(NSApplication.willBecomeActiveNotification) { me, _ in me.appComesForward() }
        on(NSApplication.didResignActiveNotification) { me, _ in me.mainWindowIsChosen = false; me.leave() }
        on(NSWindow.didBecomeKeyNotification) { $0.keysWent(to: $1) }
        on(NSWindow.didResignKeyNotification) { $0.keysLeft($1) }
        on(NSWindow.willCloseNotification) { me, window in
            if me.used.contains(where: { $0.window === window }) { me.giveBack(from: window) }
        }
    }

    // MARK: What AOM does

    /// Before AOM activates itself to show a window other than the main one.
    /// `patience`: how long that window may take.
    public func come(patience: TimeInterval = ownPatience) {
        guard !(Self.isInFront && mainWindowIsChosen) else { return }
        let onItsWay = now < expectedUntil
        expectedUntil = now + patience
        if isUp, onItsWay || Self.isInFront {
            tries = 0
            wait(patience)
        } else {
            up(byItself: true, patience: patience)
        }
    }

    /// `window` is done: if nothing else of AOM's has the keys, they go back now.
    public func giveBack(from window: NSWindow? = nil) {
        guard isUp, tries == 0 else { return }
        settle(leaving: window)
    }

    /// The person opens the main window: from here on its place is its own.
    public func mainWindowAsked() {
        askedForMainWindow = now
        mainWindowIsChosen = Self.isInFront
        leave()
    }

    /// The person closed the main window: the app behind it gets the keys.
    public func mainWindowClosed() {
        mainWindowIsChosen = false
        guard Self.isInFront, !isUp else { return }
        up(byItself: false, patience: Self.closingPatience)
    }

    // MARK: What macOS does

    private func appComesForward() {
        guard now - askedForMainWindow > 3 else { return }
        let own = now < expectedUntil
        if own, isUp { return }
        if !own, let main = mainWindow(), main.isVisible,
           Self.topWindow(in: Self.windowList(), of: ProcessInfo.processInfo.processIdentifier) == main.windowNumber {
            // Clicked, or nothing is over it: there is nothing to raise.
            mainWindowIsChosen = true
            leave()
            return
        }
        up(byItself: own, patience: own ? expectedUntil - now : Self.outsidePatience)
    }

    private func keysWent(to window: NSWindow?) {
        guard let window else { return }
        if window === self.window {
            if somethingShowed, tries == 0 { wait(Self.closingPatience) }
            return
        }
        if window === mainWindow() {
            mainWindowIsChosen = true
            askedForMainWindow = -.infinity
            leave()
            return
        }
        guard isUp else { return }
        somethingShowed = true
        tries = 0
        // A panel that has the keys over another app is done when it goes.
        guard !window.styleMask.contains(.nonactivatingPanel) else { return }
        used.removeAll { $0.window == nil || $0.window === window }
        used.append(Used(window: window))
    }

    private func keysLeft(_ window: NSWindow?) {
        guard isUp, somethingShowed, tries == 0, let window, window !== self.window else { return }
        wait(Self.closingPatience)
    }

    /// Runs `work` once AOM is in front, or after `limit` if it doesn't come. A
    /// menu that is open while AOM comes forward closes at once.
    public static func onceInFront(limit: TimeInterval = 0.3, _ work: @escaping @MainActor () -> Void) {
        guard !isInFront, limit > 0 else { work(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            MainActor.assumeIsolated { onceInFront(limit: limit - 0.02, work) }
        }
    }

    // MARK: Up and away

    private func up(byItself: Bool, patience: TimeInterval) {
        isUp = true
        cameByItself = byItself
        somethingShowed = false
        tries = 0
        used = []
        // AOM has no menu bar of its own, so its owner is the app at work
        // even once AOM is in front.
        front = Self.isInFront ? NSWorkspace.shared.menuBarOwningApplication : NSWorkspace.shared.frontmostApplication
        let window = self.window ?? Self.make()
        self.window = window
        // On the screen the person works on.
        window.setFrameOrigin((NSScreen.main ?? NSScreen.screens.first)?.frame.origin ?? .zero)
        window.orderFrontRegardless()
        // What already has the keys (a card, the launcher) keeps them, and a
        // question that waits for its answer gets them.
        let main = mainWindow()
        let others = NSApp.windows.filter { $0 !== main && $0 !== window }
        if let question = NSApp.modalWindow, question.isVisible, question !== main {
            if !question.isKeyWindow { question.makeKey() }
        } else if !others.contains(where: \.isKeyWindow) {
            window.makeKey()
        }
        if !others.contains(where: \.isMainWindow) { window.makeMain() }
        wait(patience)
    }

    private func leave() {
        timer?.invalidate()
        timer = nil
        guard isUp else { return }
        isUp = false
        front = nil
        used = []
        window?.orderOut(nil)
    }

    /// Not while a menu or a question is open: the timer waits for the default mode.
    private func wait(_ time: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: time, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.settle() } }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .default)
    }

    /// Nothing of AOM's has the keys: a window that had them gets them, else
    /// the app they came from.
    private func settle(leaving: NSWindow? = nil) {
        guard isUp, let window else { return }
        // Another app is in front, so the keys are its own once this is gone.
        guard Self.isInFront else { leave(); return }
        guard !NSApp.windows.contains(where: { $0.isKeyWindow && $0.isVisible && $0 !== window && $0 !== leaving }) else { return }
        func takesKeys(_ window: NSWindow) -> Bool {
            window.isVisible && window.isOnActiveSpace && window.canBecomeKey && window !== leaving
        }
        let main = mainWindow()
        if let last = used.last(where: { $0.window.map { takesKeys($0) && $0 !== main } ?? false })?.window {
            last.makeKey()
            return
        }
        let own = ProcessInfo.processInfo.processIdentifier
        let list = Self.windowList().filter { $0[kCGWindowNumber as String] as? Int != leaving?.windowNumber }
        func canTake(_ app: NSRunningApplication) -> Bool { !app.isTerminated && !app.isHidden && app.processIdentifier != own }
        // Not after AOM came by itself: what it covered was not in use.
        if !cameByItself || !(front.map(canTake) ?? false), let number = Self.topWindow(in: list, of: own),
           let top = NSApp.windows.first(where: { $0.windowNumber == number }), takesKeys(top) {
            top.makeKey()
            return
        }
        let behind = Self.ownerOfTopWindow(in: list, except: own).flatMap(NSRunningApplication.init(processIdentifier:))
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        // The next one is asked only if the one before didn't come forward.
        var apps: [NSRunningApplication] = []
        for app in [front, behind, finder] { if let app, canTake(app), !apps.contains(app) { apps.append(app) } }
        // 9.6.2: nobody took them. They are offered again for a while, then this
        // window goes: it stayed, and what was typed went nowhere.
        guard !apps.isEmpty, tries < apps.count * Self.rounds else { leave(); return }
        let app = apps[tries % apps.count]
        tries += 1
        NSApp.yieldActivation(to: app)
        _ = app.activate(options: [])
        wait(0.3)
    }

    // MARK: The window list

    private static func windowList() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    /// Pure: the first ordinary window of a list that runs front to back.
    private nonisolated static func first(in list: [[String: Any]], of wanted: (pid_t) -> Bool) -> [String: Any]? {
        list.first { info in
            info[kCGWindowLayer as String] as? Int == 0 && info[kCGWindowAlpha as String] as? Double ?? 1 > 0
                && (info[kCGWindowOwnerPID as String] as? pid_t).map(wanted) ?? false
        }
    }

    /// Pure: the number of the window in front of all others, if it is `pid`'s.
    nonisolated static func topWindow(in list: [[String: Any]], of pid: pid_t) -> Int? {
        guard let top = first(in: list, of: { _ in true }), top[kCGWindowOwnerPID as String] as? pid_t == pid else { return nil }
        return top[kCGWindowNumber as String] as? Int
    }

    /// Pure: whose window is in front, one app's left out.
    nonisolated static func ownerOfTopWindow(in list: [[String: Any]], except pid: pid_t) -> pid_t? {
        first(in: list) { $0 != pid }?[kCGWindowOwnerPID as String] as? pid_t
    }

    private static func make() -> Window {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.sharingType = .none
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        window.setAccessibilityHidden(true)
        return window
    }
}
