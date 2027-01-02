import AOMCore
import AppKit
import ApplicationServices

/// 9.4: "Stash windows at the edge". The window in front slides behind the
/// side of its display and leaves a strip; the pointer resting there, or its
/// app coming to the front, brings it back for as long as it is used. Every
/// window goes back to its place when AOM quits, the Mac sleeps or a display
/// changes. Without a stashed window nothing runs.
@MainActor
final class WindowStash: ObservableObject {
    static let shared = WindowStash()

    struct Item: Identifiable {
        let id = UUID()
        let target: WindowManager.Target
        let appName: String
        let bundleID: String
        let title: String
        let original: CGRect
        let side: WindowStashPlan.Side
        /// The display it was on, as the window server has it.
        let display: CGRect
        var hidden: CGRect
        var shown: CGRect
        let closes: WindowNews?
    }

    @Published private(set) var items: [Item] = []
    /// The one that is out now, and whether something was done in it.
    private var out: (id: UUID, used: Bool, before: NSRunningApplication?)?
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var leaving: DispatchWorkItem?
    /// The arrangement the edges are of.
    private var displays: [CGRect] = []
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.stash", qos: .userInteractive)
    private let defaults: UserDefaults
    private var owed: [Saved] = []
    private var failedReturns: [Saved] = []
    private var unreadable: Any?
    private var inTransit: [UUID: Item] = [:]

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static let savedKey = "AOMStashedWindows"
    private static let slide: TimeInterval = 0.16

    // MARK: Away and back

    /// The window in front goes away, or comes back for good if it was away.
    func toggleFront() {
        guard EverydaySettings.stashes else {
            GestureHUD.shared.show(title: "Stashing is off", detail: "Turn it on in Settings › Windows", icon: "sidebar.squares.right")
            return
        }
        guard let target = WindowManager.shared.captureTarget(), let frame = WindowManager.shared.frame(of: target, within: 0.3) else {
            GestureHUD.shared.show(title: "No window to stash", detail: "Bring one to the front first", icon: "sidebar.squares.right")
            return
        }
        guard !inTransit.values.contains(where: { Self.same($0.target, target) }) else { return }
        if let item = items.first(where: { Self.same($0.target, target) }) { takeBack(item.id); return }
        stash(target, frame)
    }

    private static func same(_ a: WindowManager.Target, _ b: WindowManager.Target) -> Bool { a.pid == b.pid && CFEqual(a.window, b.window) }

    /// It waits at an edge now.
    func holds(_ target: WindowManager.Target) -> Bool {
        items.contains { Self.same($0.target, target) } || inTransit.values.contains { Self.same($0.target, target) }
    }

    func beginSlide(_ item: Item) {
        inTransit[item.id] = item
        save()
    }

    private func stash(_ target: WindowManager.Target, _ frame: CGRect) {
        let app = NSRunningApplication(processIdentifier: target.pid), name = app?.localizedName ?? "The window"
        let screens = WindowManager.shared.screens()
        func refuse(_ why: String) { GestureHUD.shared.show(title: "\(name) not stashed", detail: why, icon: "sidebar.squares.right") }
        guard let bundleID = app?.bundleIdentifier, !AOMApp.isOwn(bundleID) else { return refuse("Not for AOM's own windows") }
        guard AOMAX.attribute(target.window, "AXFullScreen") as? Bool != true else { return refuse("It fills the screen; leave full screen first") }
        guard let index = WindowGeometry.screenIndex(for: frame, screens: screens.map(\.frame)) else { return refuse("It is on no display") }
        let display = screens[index].frame
        let others = screens.indices.filter { $0 != index }.map { screens[$0].frame }
        guard let side = WindowStashPlan.side(for: frame, on: display, others: others) else { return refuse("There is a display on both sides") }
        let hidden = WindowStashPlan.hidden(frame, on: display, side: side)
        let closes = WindowNews(of: target.window, pid: target.pid, onlyWhenItCloses: true) { WindowStash.shared.closed(target) }
        let pending = Item(target: target, appName: name, bundleID: bundleID, title: AOMAX.string(target.window, kAXTitleAttribute) ?? "",
                           original: frame, side: side, display: display, hidden: hidden,
                           shown: WindowStashPlan.shown(frame, in: screens[index].visible, side: side), closes: closes)
        beginSlide(pending)
        watchChanges()
        move(target, from: frame, to: hidden) { [weak self] landed in
            guard let self, var item = self.inTransit[pending.id] else { return }
            // Some apps keep their windows on the display.
            guard let landed, abs(landed.minX - hidden.minX) < 24 else {
                self.move(target, from: landed ?? hidden, to: frame) { [weak self] restored in
                    guard let self, self.inTransit.removeValue(forKey: pending.id) != nil else { return }
                    if restored == nil { self.failedReturns.append(Self.record(pending)) }
                    self.changed()
                }
                return refuse("The app keeps its window on the display")
            }
            self.inTransit[pending.id] = nil
            item.hidden = landed
            self.items.append(item)
            self.changed()
            self.giveKeysToTheNext(after: target.pid)
            GestureHUD.shared.show(title: "\(name) stashed", detail: "Rest the pointer at the \(side.rawValue) edge to see it", icon: "sidebar.squares.\(side.rawValue)")
        }
    }

    /// What is typed next is not for a window that nobody sees.
    private func giveKeysToTheNext(after pid: pid_t) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        let own = ProcessInfo.processInfo.processIdentifier
        let next = SwitcherWindowReader.serverWindows().first { window in
            window.isOnScreen && window.layer == 0 && window.pid != pid && window.pid != own && window.alpha > 0
                && !items.contains { $0.target.pid == window.pid && SwitcherWindowList.close($0.hidden, window.frame, tolerance: 12) }
        }
        next.flatMap { NSRunningApplication(processIdentifier: $0.pid) }?.activate(options: [])
    }

    /// Back to where it was.
    func takeBack(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: index)
        if out?.id == id { endOut() }
        inTransit[id] = item
        changed()
        let target = item.target, destination = Self.home(of: item).origin
        queue.async { [weak self] in
            AXUIElementSetMessagingTimeout(target.window, 0.5)
            let restored = Self.write(destination, to: target.window)
            AXUIElementSetMessagingTimeout(target.window, 0)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.cameBack(id, restored) } }
        }
    }

    private func cameBack(_ id: UUID, _ restored: Bool) {
        guard let item = inTransit.removeValue(forKey: id) else { return }
        // One that stayed behind the edge keeps its strip, to be asked again.
        if !restored { items.append(item) }
        changed()
        if restored { Self.raise(item) }
    }

    /// At once and for all: quit, sleep, another arrangement of displays, turned off.
    func takeBackAll() {
        guard !items.isEmpty || !inTransit.isEmpty else { return }
        let all = items + Array(inTransit.values)
        endOut()
        // Keep the recovery record until all the position writes have returned.
        queue.sync {}
        for item in all {
            AXUIElementSetMessagingTimeout(item.target.window, 0.3)
            if !Self.write(Self.home(of: item).origin, to: item.target.window) {
                failedReturns.append(Self.record(item))
            }
            AXUIElementSetMessagingTimeout(item.target.window, 0)
        }
        inTransit = [:]
        items = []
        changed()
    }

    /// Where it was; on a display that is gone, the middle of the first one.
    private static func home(of item: Item) -> CGRect {
        let screens = WindowManager.shared.screens()
        guard !screens.contains(where: { $0.frame.intersects(item.original.insetBy(dx: 40, dy: 40)) }), let first = screens.first?.visible else { return item.original }
        return WindowGeometry.moved(item.original, into: first, maximize: false)
    }

    private func closed(_ target: WindowManager.Target) {
        if let id = inTransit.first(where: { Self.same($0.value.target, target) })?.key {
            inTransit[id] = nil
            changed()
        }
        guard let item = items.first(where: { Self.same($0.target, target) }) else { return }
        if out?.id == item.id { endOut() }
        items.removeAll { $0.id == item.id }
        changed()
    }

    private static func raise(_ item: Item) {
        _ = AXUIElementPerformAction(item.target.window, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: item.target.pid)?.activate(options: [])
    }

    // MARK: A look at it

    private func rested(on side: WindowStashPlan.Side, of display: CGRect) {
        let pointer = Self.pointer
        let here = items.filter { $0.side == side && $0.display == display }
        guard let index = WindowStashPlan.pick(pointer.y, among: here.map(\.hidden)) else { return }
        // On another Space its strip isn't there to rest on.
        let item = here[index]
        guard SwitcherWindowReader.serverWindows().contains(where: { $0.pid == item.target.pid && $0.isOnScreen && SwitcherWindowList.close($0.frame, item.hidden, tolerance: 12) })
        else { return }
        bringOut(item.id)
    }

    private func bringOut(_ id: UUID) {
        guard out?.id != id, let item = items.first(where: { $0.id == id }) else { return }
        if let other = out?.id { putAway(other) }
        let front = NSWorkspace.shared.frontmostApplication
        out = (id, false, front?.processIdentifier == item.target.pid ? nil : front)
        Self.raise(item)
        move(item.target, from: item.hidden, to: item.shown) { [weak self] landed in
            guard let self, let landed, let index = self.items.firstIndex(where: { $0.id == id }) else { return }
            self.items[index].shown = landed
        }
        watchOut()
    }

    private func putAway(_ id: UUID) {
        guard let state = out, state.id == id, let item = items.first(where: { $0.id == id }) else { return }
        endOut()
        // Where the hand left it: another height is kept, further in is taken back.
        let now = WindowManager.shared.frame(of: item.target, within: 0.2) ?? item.shown
        guard abs(now.minX - item.shown.minX) < WindowStashPlan.takenBack else {
            items.removeAll { $0.id == id }
            changed()
            return
        }
        let hidden = WindowStashPlan.hidden(now, on: item.display, side: item.side)
        if let index = items.firstIndex(where: { $0.id == id }) { (items[index].hidden, items[index].shown) = (hidden, now) }
        changed()
        // The app before it gets the keys back, unless another was chosen meanwhile.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == item.target.pid { state.before?.activate(options: []) }
        move(item.target, from: now, to: hidden) { _ in }
    }

    private static var pointer: CGPoint {
        let point = NSEvent.mouseLocation
        return CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }

    /// Only while one is out.
    private func watchOut() {
        guard monitors.isEmpty else { return }
        func on(_ mask: NSEvent.EventTypeMask, _ act: @escaping (WindowStash) -> Void) {
            if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
                MainActor.assumeIsolated { if let self { act(self) } }
            }) { monitors.append(monitor) }
        }
        on([.mouseMoved, .leftMouseDragged]) { $0.pointerMoved() }
        on([.leftMouseDown, .rightMouseDown, .keyDown]) { stash in
            guard let id = stash.out?.id, let item = stash.items.first(where: { $0.id == id }),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == item.target.pid else { return }
            // It is worked in: it stays until something else is in front.
            stash.out?.used = true
            stash.leaving?.cancel()
        }
    }

    private func pointerMoved() {
        guard let state = out, !state.used, let item = items.first(where: { $0.id == state.id }) else { return }
        let inside = item.shown.insetBy(dx: -24, dy: -24).contains(Self.pointer)
        if inside {
            leaving?.cancel()
            leaving = nil
        } else if leaving == nil {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.putAway(state.id) } }
            leaving = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }

    private func endOut() {
        out = nil
        leaving?.cancel()
        leaving = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    /// An app came to the front: its stashed window with it, and another's goes.
    private func activated(_ app: NSRunningApplication?) {
        guard let app else { return }
        if let id = out?.id, let item = items.first(where: { $0.id == id }) {
            if item.target.pid == app.processIdentifier { return }
            putAway(id)
        }
        // Only when the window it brings is the stashed one.
        guard items.contains(where: { $0.target.pid == app.processIdentifier }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.out == nil, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                      let front = WindowManager.shared.captureTarget(pid: app.processIdentifier),
                      let item = self.items.first(where: { Self.same($0.target, front) }) else { return }
                self.bringOut(item.id)
                self.out?.used = true
            }
        }
    }

    // MARK: What waits for them

    private func changed() {
        let edges = Set(items.map { "\($0.side.rawValue)" })
        for side in [WindowStashPlan.Side.left, .right] {
            AOMRestZones.shared.set(edges.contains(side.rawValue) ? zone(side) : nil, for: "stash.\(side.rawValue)")
        }
        save()
        watchChanges()
    }

    private func watchChanges() {
        guard !items.isEmpty || !inTransit.isEmpty else {
            observers.forEach { $0.removeObserver($1) }
            observers = []
            return
        }
        guard observers.isEmpty else { return }
        displays = WindowManager.shared.screens().map(\.frame)
        let workspace = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor (WindowStash, Notification) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { if let self { act(self, note) } }
            }))
        }
        on(workspace, NSWorkspace.didActivateApplicationNotification) { stash, note in
            stash.activated(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
        on(workspace, NSWorkspace.didTerminateApplicationNotification) { stash, note in
            guard let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
            for item in stash.items + Array(stash.inTransit.values) where item.target.pid == pid { stash.closed(item.target) }
        }
        on(workspace, NSWorkspace.willSleepNotification) { stash, _ in stash.takeBackAll() }
        on(.default, NSApplication.didChangeScreenParametersNotification) { stash, _ in
            if WindowManager.shared.screens().map(\.frame) != stash.displays { stash.takeBackAll() }
        }
    }

    private func zone(_ side: WindowStashPlan.Side) -> AOMRestZones.Zone {
        let here = items.filter { $0.side == side }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return .init(area: { screen in
            let strips = here.filter { SwishSnap.appKitRect($0.display, primaryTop: top) == screen }.map { SwishSnap.appKitRect($0.hidden, primaryTop: top) }
            guard let low = strips.map(\.minY).min(), let high = strips.map(\.maxY).max() else { return .null }
            let width = WindowStashPlan.sliver
            return CGRect(x: side == .left ? screen.minX : screen.maxX - width, y: low, width: width, height: high - low).intersection(screen)
        }, delay: 0.2, rank: 1) {
            let point = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) else { return }
            WindowStash.shared.rested(on: side, of: WindowGeometry.accessibilityFrame(screen.frame, primaryTop: top))
        }
    }

    // MARK: Moving

    /// Slides by position alone, off the main thread; an app that answers
    /// slowly gets fewer steps, not a longer slide.
    private func move(_ target: WindowManager.Target, from: CGRect?, to: CGRect, then done: @escaping @MainActor (CGRect?) -> Void) {
        let slides = from != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        queue.async {
            AXUIElementSetMessagingTimeout(target.window, 0.5)
            defer { AXUIElementSetMessagingTimeout(target.window, 0) }
            if slides, let from {
                let start = ProcessInfo.processInfo.systemUptime
                while true {
                    let part = (ProcessInfo.processInfo.systemUptime - start) / Self.slide
                    guard part < 1 else { break }
                    let way = WindowStashPlan.eased(part)
                    let point = CGPoint(x: from.minX + (to.minX - from.minX) * way, y: from.minY + (to.minY - from.minY) * way)
                    guard Self.write(point, to: target.window) else { break }
                    Thread.sleep(forTimeInterval: 0.008)
                }
            }
            Self.write(to.origin, to: target.window)
            let landed = AOMAX.windowFacts(target.window)?.frame
            DispatchQueue.main.async { MainActor.assumeIsolated { done(landed) } }
        }
    }

    @discardableResult
    nonisolated private static func write(_ point: CGPoint, to window: AXUIElement) -> Bool {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
    }

    // MARK: After a crash

    struct Saved: Codable {
        let pid: pid_t
        let bundleID: String
        let hidden: CGRect
        let original: CGRect
    }

    private static func record(_ item: Item) -> Saved {
        Saved(pid: item.target.pid, bundleID: item.bundleID, hidden: item.hidden, original: item.original)
    }

    private func save() {
        let saved = (items + Array(inTransit.values)).map(Self.record) + owed + failedReturns
        if let unreadable {
            guard !saved.isEmpty else { return }
            defaults.set(unreadable, forKey: Self.savedKey + ".unreadable." + UUID().uuidString)
            self.unreadable = nil
        }
        guard !saved.isEmpty else { defaults.removeObject(forKey: Self.savedKey); return }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        defaults.set(data, forKey: Self.savedKey)
    }

    nonisolated static func restore(_ saved: [Saved], from snapshot: [WindowManager.OpenWindow], screens: [(frame: CGRect, visible: CGRect)] = [],
                                    write: (CGPoint, WindowManager.OpenWindow) -> Bool) -> [Saved] {
        var windows = snapshot
        return saved.filter { one in
            guard let index = windows.firstIndex(where: {
                $0.target.pid == one.pid && $0.bundleID == one.bundleID && SwitcherWindowList.close($0.frame, one.hidden, tolerance: 12)
            }) else { return true }
            return !write(Workspaces.reachable(one.original, screens: screens).origin, windows.remove(at: index))
        }
    }

    /// At launch: windows that an AOM that crashed left behind the edge.
    func recover() {
        guard let object = defaults.object(forKey: Self.savedKey) else { return }
        guard let data = object as? Data, let saved = try? JSONDecoder().decode([Saved].self, from: data) else {
            unreadable = object
            GestureLog.shared.log("Stash: saved window positions could not be read.", level: .error)
            return
        }
        owed = saved.filter { NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier == $0.bundleID }
        guard !owed.isEmpty else { save(); return }
        guard AXIsProcessTrusted() else { return }
        WindowManager.shared.readWindows(holdsPlacing: false) { [weak self] windows in
            guard let self, let windows, AXIsProcessTrusted() else { return }
            let previous = self.owed
            let available = windows.filter { !self.holds($0.target) }
            let screens = WindowManager.shared.screens()
            self.queue.async { [weak self] in
                let pending = Self.restore(previous, from: available, screens: screens) { point, window in
                    let target = window.target.window
                    AXUIElementSetMessagingTimeout(target, 0.3)
                    defer { AXUIElementSetMessagingTimeout(target, 0) }
                    return Self.write(point, to: target)
                }
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    self?.owed = pending
                    self?.save()
                } }
            }
        }
    }
}
