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
        if let item = items.first(where: { Self.same($0.target, target) }) { takeBack(item.id); return }
        stash(target, frame)
    }

    private static func same(_ a: WindowManager.Target, _ b: WindowManager.Target) -> Bool { a.pid == b.pid && CFEqual(a.window, b.window) }

    /// It waits at an edge now.
    func holds(_ target: WindowManager.Target) -> Bool { items.contains { Self.same($0.target, target) } }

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
        move(target, from: frame, to: hidden) { [weak self] landed in
            guard let self else { return }
            // Some apps keep their windows on the display.
            guard let landed, abs(landed.minX - hidden.minX) < 24 else {
                self.move(target, from: landed ?? hidden, to: frame) { _ in }
                return refuse("The app keeps its window on the display")
            }
            let closes = WindowNews(of: target.window, pid: target.pid, onlyWhenItCloses: true) { WindowStash.shared.closed(target) }
            self.items.append(Item(target: target, appName: name, bundleID: bundleID, title: AOMAX.string(target.window, kAXTitleAttribute) ?? "",
                                   original: frame, side: side, display: display, hidden: landed,
                                   shown: WindowStashPlan.shown(frame, in: screens[index].visible, side: side), closes: closes))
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
        changed()
        move(item.target, from: nil, to: Self.home(of: item)) { _ in Self.raise(item) }
    }

    /// At once and for all: quit, sleep, another arrangement of displays, turned off.
    func takeBackAll() {
        guard !items.isEmpty else { return }
        let all = items
        endOut()
        items = []
        changed()
        // After a slide under way.
        queue.sync {}
        for item in all {
            AXUIElementSetMessagingTimeout(item.target.window, 0.3)
            Self.write(Self.home(of: item).origin, to: item.target.window)
        }
    }

    /// Where it was; on a display that is gone, the middle of the first one.
    private static func home(of item: Item) -> CGRect {
        let screens = WindowManager.shared.screens()
        guard !screens.contains(where: { $0.frame.intersects(item.original.insetBy(dx: 40, dy: 40)) }), let first = screens.first?.visible else { return item.original }
        return WindowGeometry.moved(item.original, into: first, maximize: false)
    }

    private func closed(_ target: WindowManager.Target) {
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
        guard !items.isEmpty else {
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
            for item in stash.items where item.target.pid == pid { stash.closed(item.target) }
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

    private struct Saved: Codable {
        let pid: pid_t
        let bundleID: String
        let hidden: CGRect
        let original: CGRect
    }

    private func save() {
        guard !items.isEmpty else { UserDefaults.standard.removeObject(forKey: Self.savedKey); return }
        let saved = items.map { Saved(pid: $0.target.pid, bundleID: $0.bundleID, hidden: $0.hidden, original: $0.original) }
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.savedKey)
    }

    /// At launch: windows that an AOM that crashed left behind the edge.
    func recover() {
        guard let data = UserDefaults.standard.data(forKey: Self.savedKey) else { return }
        UserDefaults.standard.removeObject(forKey: Self.savedKey)
        let saved = ((try? JSONDecoder().decode([Saved].self, from: data)) ?? []).filter {
            NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier == $0.bundleID
        }
        guard !saved.isEmpty else { return }
        WindowManager.shared.readWindows(holdsPlacing: false) { windows in
            for one in saved {
                guard let window = windows?.first(where: { $0.target.pid == one.pid && SwitcherWindowList.close($0.frame, one.hidden, tolerance: 12) }) else { continue }
                Self.write(one.original.origin, to: window.target.window)
            }
        }
    }
}
