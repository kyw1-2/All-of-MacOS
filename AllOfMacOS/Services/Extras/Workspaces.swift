import AOMCore
import AppKit
import ApplicationServices

/// 9.5: nine workspaces on the desktop that shows: each holds some windows,
/// and a key shows those of another one at once, without the slide between
/// macOS's Spaces. The windows of the others wait behind a corner of the
/// display. Every window goes back to its place when this is turned off or AOM
/// quits, and at the next start if AOM crashed. Without it nothing runs.
@MainActor
final class Workspaces: ObservableObject, AOMExtraService {
    static let shared = Workspaces()
    static let keysKey = "AOMWorkspaces.keys"
    private static let savedKey = "AOMWorkspaces.parked"

    /// What is held with the digits. With ⇧ as well the window in front goes there.
    enum Keys: String, CaseIterable {
        case controlOption, optionCommand, controlCommand, none

        var title: String {
            switch self {
            case .controlOption: "⌃⌥ and 1–9"
            case .optionCommand: "⌥⌘ and 1–9"
            case .controlCommand: "⌃⌘ and 1–9"
            case .none: "No keys"
            }
        }

        /// Carbon's `controlKey`, `optionKey` and `cmdKey`.
        var flags: Int? {
            switch self {
            case .controlOption: 0x1800
            case .optionCommand: 0x0900
            case .controlCommand: 0x1100
            case .none: nil
            }
        }

        static func chosen(_ defaults: UserDefaults = .standard) -> Keys { defaults.string(forKey: keysKey).flatMap(Keys.init) ?? .controlOption }
    }

    struct Item: Identifiable {
        let id = UUID()
        let target: WindowManager.Target
        let bundleID: String
        let appName: String
        /// Where it was, and where it waits.
        let home: CGRect
        var parked: CGRect
    }

    @Published private(set) var current = 1
    @Published private(set) var away: [Int: [Item]] = [:]
    @Published private(set) var refusedKeys = 0
    /// The window that had the keys as each one was left.
    private var last: [Int: WindowManager.Target] = [:]
    private var isOn = false
    private var quitting = false
    private var isMoving = false
    /// Counts the times it was turned off: what a move from before one brings is dropped.
    private var epoch = 0
    /// Windows that didn't go back when they were asked to; tried again later.
    private var owed: [Saved] = []
    private var recoveryPending = false
    private var recoveryRead = 0
    private var unreadableRecovery = false
    /// Chosen while windows were still on their way.
    private var next: Int?
    private var keys: Keys?
    /// An app comes to the front with a workspace, which is no wish to go elsewhere.
    private var deaf = Date.distantPast
    private var displays: [CGRect] = []
    private var settling: DispatchWorkItem?
    private var needsRepark = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.workspaces", qos: .userInteractive, attributes: .concurrent)

    // MARK: On and off

    func start() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview, !isOn, !quitting else { return }
        isOn = true
        recover()
        displays = WindowManager.shared.screens().map(\.frame)
        let workspace = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor (Workspaces, Notification) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { note in MainActor.assumeIsolated { act(.shared, note) } }))
        }
        on(workspace, NSWorkspace.didActivateApplicationNotification) { all, note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            all.activated(app)
            // 9.30: it answers now, or shows itself again.
            if all.owed.contains(where: { $0.pid == app.processIdentifier }) { all.restoreOwed() }
        }
        on(workspace, NSWorkspace.didTerminateApplicationNotification) { all, note in
            guard let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
            all.away = all.away.mapValues { $0.filter { $0.target.pid != pid } }.filter { !$0.value.isEmpty }
            all.owed.removeAll { $0.pid == pid }
            all.save()
        }
        on(.default, NSApplication.didChangeScreenParametersNotification) { all, _ in all.displaysChanged() }
        on(.default, PermissionWatchdog.accessibilityLost) { all, _ in
            all.recoveryRead &+= 1
        }
        on(.default, PermissionWatchdog.accessibilityRecovered) { all, _ in
            if all.recoveryPending { all.restoreOwed() }
        }
        settingsChanged()
    }

    func stop() {
        guard isOn else { return }
        disconnect()
        // An ordinary switch-off must finish before the next start.
        queue.sync(flags: .barrier) {}
        finishStop(failed: away.values.joined().filter { !Self.write(Self.home(of: $0).origin, to: $0.target.window, within: 0.3) })
    }

    private func disconnect() {
        isOn = false
        epoch &+= 1
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        settling?.cancel()
        needsRepark = false
        AOMDigitHotKeys.workspaces.unregister()
        keys = nil
    }

    private func finishStop(failed: [Item]) {
        owed += failed.map(Saved.init)
        (current, away, last, next, isMoving, refusedKeys) = (1, [:], [:], nil, false, 0)
        save()
    }

    /// Only after the quit question. AppKit runs a modal loop for terminateLater.
    func deferQuit(untilRestored done: @escaping @MainActor () -> Void) -> Bool {
        quitting = true
        guard isOn else { return false }
        disconnect()
        let items = Array(away.values.joined())
        guard !items.isEmpty else { return false }
        save()
        queue.async(flags: .barrier) { [self] in
            Self.onQuitLoop {
                let screens = WindowManager.shared.screens()
                let destinations = items.map { Self.home(of: $0, screens: screens).origin }
                Self.restore(items, on: self.queue) { i in
                    Self.write(destinations[i], to: items[i].target.window, within: 0.3)
                } completion: { failed in
                    self.finishStop(failed: failed)
                    done()
                }
            }
        }
        return true
    }

    nonisolated private static func onQuitLoop(_ body: @escaping @MainActor () -> Void) {
        RunLoop.main.perform(inModes: [.default, .modalPanel]) { MainActor.assumeIsolated { body() } }
    }

    static func restore(_ items: [Item], on queue: DispatchQueue, write: @escaping @Sendable (Int) -> Bool,
                        completion: @escaping @MainActor ([Item]) -> Void) {
        let group = DispatchGroup(), failed = AOMLocked(Set<Int>())
        for batch in Dictionary(grouping: items.indices, by: { items[$0].target.pid }).values {
            queue.async(group: group) {
                for i in batch where !write(i) { failed.withValue { _ = $0.insert(i) } }
            }
        }
        group.notify(queue: queue) {
            let indices = failed.value.sorted()
            Self.onQuitLoop { completion(indices.map { items[$0] }) }
        }
    }

    func settingsChanged() {
        let chosen = Keys.chosen()
        guard isOn, chosen != keys else { return }
        keys = chosen
        guard let flags = chosen.flags else {
            AOMDigitHotKeys.workspaces.unregister()
            refusedKeys = 0
            return
        }
        AOMDigitHotKeys.workspaces.onPress = { set, index in set == 0 ? Workspaces.shared.go(to: index + 1) : Workspaces.shared.sendFront(to: index + 1) }
        // Carbon's `shiftKey`.
        refusedKeys = AOMDigitHotKeys.workspaces.register(count: WorkspacePlan.count, modifiers: [flags, flags | 0x0200])
    }

    // MARK: Going and sending

    @discardableResult
    func go(to number: Int) -> Bool {
        guard isOn, !unreadableRecovery, (1...WorkspacePlan.count).contains(number) else { return false }
        guard AXIsProcessTrusted() else {
            AOMExtraNotice.warn("Workspaces Can’t Move Windows", AOMPermission.accessibility.recoveryHint, key: "workspaces")
            return false
        }
        guard !isMoving else { if number != current { next = number }; return true }
        if number == current {
            guard let pending = away[number], !pending.isEmpty else { return true }
            isMoving = true
            bringBack(pending, to: number) { [self] in arrived() }
            return true
        }
        isMoving = true
        let epoch = epoch
        WindowManager.shared.readWindows(holdsPlacing: false) { [self] windows in
            guard epoch == self.epoch else { return }
            guard isOn, AXIsProcessTrusted(), let windows else { finishMove(); return }
            let from = current, comes = away[number] ?? []
            let front = WindowManager.shared.captureTarget()
            last[from] = front.flatMap { front in windows.first { Self.same($0.target, front) }?.target }
            let leaves = parkable(windows.filter { !WindowStash.shared.holds($0.target) })
            deaf = Date().addingTimeInterval(0.6)
            current = number
            // What comes is there before what goes has gone: no bare desktop in between.
            // 9.6.2: written down before they go. Turned off, or gone, in the
            // middle of it, AOM left them behind the corner and knew of none.
            let pending = away[from] ?? []
            if !leaves.isEmpty { away[from] = pending + leaves; save() }
            bringBack(comes, to: number) { [self] in
                move(leaves.map { ($0, $0.parked) }) { [self] landed in
                    guard epoch == self.epoch else { return }
                    var failed: [Item] = []
                    var kept = pending
                    for (item, frame) in zip(leaves, landed) {
                        if let frame, Self.stillParked(frame, at: item.parked) {
                            var parked = item
                            parked.parked = frame
                            kept.append(parked)
                        } else { failed.append(item) }
                    }
                    undoParking(failed, in: from) { [self] unresolved in
                        let live = Set((away[from] ?? []).map(\.id))
                        let gone = (kept + unresolved).filter { live.contains($0.id) }
                        away[from] = gone.isEmpty ? nil : gone
                        arrived()
                    }
                }
            }
        }
        return true
    }

    nonisolated static func stillParked(_ frame: CGRect?, at parked: CGRect) -> Bool {
        guard let frame else { return true }
        return abs(frame.minX - parked.minX) < 40 && abs(frame.minY - parked.minY) < 60
    }

    /// A timed-out park may have moved the window. Keep the saved home until
    /// the compensating move has finished, including across stop and restart.
    private func undoParking(_ items: [Item], in number: Int, then done: @escaping @MainActor ([Item]) -> Void) {
        let epoch = epoch
        move(items.map { ($0, Self.home(of: $0)) }) { [self] landed in
            guard epoch == self.epoch else { return }
            let live = Set((away[number] ?? []).map(\.id))
            done(zip(items, landed).compactMap { item, frame in
                live.contains(item.id) && Self.stillParked(frame, at: item.parked) ? item : nil
            })
        }
    }

    private func bringBack(_ items: [Item], to number: Int, then done: @escaping @MainActor () -> Void) {
        let epoch = epoch
        move(items.map { ($0, Self.home(of: $0)) }) { [self] landed in
            guard epoch == self.epoch else { return }
            let remaining = Set((away[number] ?? []).map(\.id))
            var pending: [Item] = [], back: [Item] = []
            for (item, frame) in zip(items, landed) where remaining.contains(item.id) {
                if Self.stillParked(frame, at: item.parked) { pending.append(item) } else { back.append(item) }
            }
            away[number] = pending.isEmpty ? nil : pending
            raise(number, among: back)
            done()
        }
    }

    /// The window in front goes to another workspace; this one stays.
    @discardableResult
    func sendFront(to number: Int) -> Bool {
        guard isOn, !unreadableRecovery, !isMoving, AXIsProcessTrusted(), number != current, (1...WorkspacePlan.count).contains(number),
              let front = WindowManager.shared.captureTarget() else { return false }
        isMoving = true
        let epoch = epoch
        WindowManager.shared.readWindows(holdsPlacing: false) { [self] windows in
            guard epoch == self.epoch else { return }
            let item = parkable((windows ?? []).filter { Self.same($0.target, front) })
            guard isOn, let one = item.first else {
                finishMove()
                AOMExtraNotice.say("Can’t Send This Window", "It has to be an ordinary one", symbol: AOMExtra.workspaces.symbol, key: "workspaces")
                return
            }
            deaf = Date().addingTimeInterval(0.6)
            away[number, default: []].append(one)
            save()
            move([(one, one.parked)]) { [self] landed in
                guard epoch == self.epoch else { return }
                guard let index = away[number]?.firstIndex(where: { $0.id == one.id }) else { finishMove(); return }
                if let frame = landed.first ?? nil, Self.stillParked(frame, at: one.parked) {
                    away[number]?[index].parked = frame
                    last[number] = one.target
                    giveKeysToTheNext()
                    AOMExtraNotice.say("To Workspace \(number)", one.appName, symbol: "\(number).square", key: "workspaces")
                    save()
                    finishMove()
                } else {
                    undoParking([one], in: number) { [self] unresolved in
                        if unresolved.isEmpty { away[number]?.removeAll { $0.id == one.id } }
                        if away[number]?.isEmpty == true { away[number] = nil }
                        save()
                        finishMove()
                    }
                }
            }
        }
        return true
    }

    private func arrived() {
        save()
        let apps = apps(in: current)
        AOMExtraNotice.say("Workspace \(current)", apps.isEmpty ? "Empty" : apps.prefix(3).joined(separator: ", "), symbol: "\(current).square", key: "workspaces", for: 1)
        finishMove()
    }

    private func finishMove() {
        isMoving = false
        if needsRepark {
            needsRepark = false
            displaysChanged()
        }
        if let number = next {
            next = nil
            go(to: number)
        }
    }

    /// The items for windows that go behind the corner.
    private func parkable(_ windows: [WindowManager.OpenWindow]) -> [Item] {
        let displays = WindowManager.shared.screens().map(\.frame)
        return windows.compactMap { window in
            guard let point = WorkspacePlan.parking(for: window.frame, displays: displays) else { return nil }
            return Item(target: window.target, bundleID: window.bundleID, appName: NSRunningApplication(processIdentifier: window.target.pid)?.localizedName ?? window.bundleID,
                        home: window.frame, parked: CGRect(origin: point, size: window.frame.size))
        }
    }

    /// The keys go with the eye.
    private func raise(_ number: Int, among items: [Item]) {
        let front = last[number].flatMap { last in items.first { Self.same($0.target, last) } } ?? items.first
        guard let front else {
            // What is typed next is not for a window that nobody sees.
            NSRunningApplication.runningApplications(withBundleIdentifier: FilesFinder.bundleID).first?.activate(options: [])
            return
        }
        _ = AXUIElementPerformAction(front.target.window, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: front.target.pid)?.activate(options: [])
    }

    private func giveKeysToTheNext() {
        let own = ProcessInfo.processInfo.processIdentifier
        let next = SwitcherWindowReader.serverWindows().first { $0.isOnScreen && $0.layer == 0 && $0.alpha > 0 && $0.pid != own && !isParked($0.pid, at: $0.frame) }
        next.flatMap { NSRunningApplication(processIdentifier: $0.pid) }?.activate(options: [])
    }

    /// An app chosen in the Dock or with ⌘⇥ whose window waits elsewhere.
    private func activated(_ app: NSRunningApplication) {
        guard Date() > deaf, !isMoving, away.values.contains(where: { $0.contains { $0.target.pid == app.processIdentifier } }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
            guard isOn, !isMoving, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  let front = WindowManager.shared.captureTarget(pid: app.processIdentifier),
                  let number = away.first(where: { $0.value.contains { Self.same($0.target, front) } })?.key else { return }
            last[number] = front
            go(to: number)
        }
    }

    private static func same(_ a: WindowManager.Target, _ b: WindowManager.Target) -> Bool { a.pid == b.pid && CFEqual(a.window, b.window) }

    func holds(_ target: WindowManager.Target) -> Bool { away.values.contains { $0.contains { Self.same($0.target, target) } } }

    /// A window chosen in the switcher: true when it waited elsewhere and its
    /// workspace comes with it.
    func reveal(_ window: AXUIElement?, pid: pid_t) -> Bool {
        guard isOn, let window, let found = away.first(where: { $0.value.contains { $0.target.pid == pid && CFEqual($0.target.window, window) } }) else { return false }
        last[found.key] = found.value.first { CFEqual($0.target.window, window) }?.target
        return go(to: found.key)
    }

    /// Of a window the window server tells of.
    func isParked(_ pid: pid_t, at frame: CGRect) -> Bool {
        !away.isEmpty && away.values.contains { $0.contains { $0.target.pid == pid && SwitcherWindowList.close($0.parked, frame, tolerance: 12) } }
    }

    // MARK: Moving

    /// Each app's windows one after the other, the apps side by side, by
    /// position alone. Tells where each landed.
    private func move(_ items: [(Item, CGRect)], then done: @escaping @MainActor ([CGRect?]) -> Void) {
        guard !items.isEmpty else { done([]); return }
        let group = DispatchGroup(), landed = AOMLocked([CGRect?](repeating: nil, count: items.count))
        for places in Dictionary(grouping: items.indices, by: { items[$0].0.target.pid }).values {
            queue.async(group: group) {
                for index in places {
                    let window = items[index].0.target.window
                    guard Self.write(items[index].1.origin, to: window, within: 0.3) else { continue }
                    let frame = AOMAX.windowFacts(window)?.frame
                    landed.withValue { $0[index] = frame }
                }
            }
        }
        group.notify(queue: .main) { MainActor.assumeIsolated { done(landed.value) } }
    }

    @discardableResult
    nonisolated private static func write(_ point: CGPoint, to window: AXUIElement, within patience: Float) -> Bool {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        AXUIElementSetMessagingTimeout(window, patience)
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
    }

    /// Where it was; on a display that is gone, the middle of the first one.
    private static func home(of item: Item) -> CGRect {
        home(of: item, screens: WindowManager.shared.screens())
    }

    private static func home(of item: Item, screens: [(frame: CGRect, visible: CGRect)]) -> CGRect {
        reachable(item.home, screens: screens)
    }

    /// Pure. 9.30: also for what a crashed AOM left: its monitor may be gone by now.
    nonisolated static func reachable(_ home: CGRect, screens: [(frame: CGRect, visible: CGRect)]) -> CGRect {
        guard !screens.contains(where: { $0.frame.intersects(home.insetBy(dx: 40, dy: 40)) }), let first = screens.first?.visible else { return home }
        return WindowGeometry.moved(home, into: first, maximize: false)
    }

    /// The corner may be in the middle of the desktop now.
    private func displaysChanged() {
        settling?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isOn else { return }
                guard !self.isMoving else { self.needsRepark = true; return }
                let now = WindowManager.shared.screens().map(\.frame)
                guard !now.isEmpty, now != self.displays else { return }
                self.displays = now
                let moves = self.away.filter { $0.key != self.current }.values.joined().compactMap { item -> (Item, CGRect)? in
                    guard let point = WorkspacePlan.parking(for: item.home, displays: now) else { return nil }
                    return (item, CGRect(origin: point, size: item.parked.size))
                }
                self.isMoving = true
                let epoch = self.epoch
                self.move(moves) { landed in
                    guard epoch == self.epoch else { return }
                    var frames: [UUID: CGRect] = [:]
                    for (move, frame) in zip(moves, landed) { frames[move.0.id] = frame }
                    self.away = Self.reparked(self.away, frames: frames)
                    self.save()
                    self.finishMove()
                }
            }
        }
        settling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    nonisolated static func reparked(_ away: [Int: [Item]], frames: [UUID: CGRect]) -> [Int: [Item]] {
        away.mapValues { items in
            items.map { item in
                var item = item
                if let frame = frames[item.id] { item.parked = frame }
                return item
            }
        }
    }

    // MARK: Told

    /// The apps with a window in it, the one in front first.
    func apps(in number: Int) -> [String] {
        var seen = Set<String>()
        if number != current { return (away[number] ?? []).map(\.appName).filter { seen.insert($0).inserted } }
        let own = ProcessInfo.processInfo.processIdentifier
        return SwitcherWindowReader.serverWindows()
            .filter { $0.isOnScreen && $0.layer == 0 && $0.alpha > 0 && $0.pid != own && $0.frame.width > 80 && !isParked($0.pid, at: $0.frame) }
            .compactMap { NSRunningApplication(processIdentifier: $0.pid)?.localizedName }.filter { seen.insert($0).inserted }
    }

    /// For the menu of AOM's icon; nil while it is off.
    static func menuItem() -> NSMenuItem? {
        guard shared.isOn else { return nil }
        let item = NSMenuItem(title: "Workspaces", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: AOMExtra.workspaces.symbol, accessibilityDescription: nil)
        let menu = NSMenu(title: "Workspaces")
        for number in WorkspacePlan.listed(occupied: Set(shared.away.keys), current: shared.current) {
            let apps = shared.apps(in: number)
            let row = SystemToolMenuItem(title: "Workspace \(number)" + (apps.isEmpty ? "" : " · " + MenuBarTokenLine.cut(apps.joined(separator: ", "), to: 40))) {
                MainActor.assumeIsolated { _ = Workspaces.shared.go(to: number) }
            }
            row.state = number == shared.current ? .on : .off
            menu.addItem(row)
        }
        item.submenu = menu
        return item
    }

    // MARK: After a crash

    private struct Saved: Codable {
        init(_ item: Item) { (pid, bundleID, parked, home) = (item.target.pid, item.bundleID, item.parked, item.home) }

        let pid: pid_t
        let bundleID: String
        let parked: CGRect
        let home: CGRect
    }

    private func save() {
        guard !unreadableRecovery else { return }
        let saved = away.values.joined().map(Saved.init) + owed
        guard !saved.isEmpty else { UserDefaults.standard.removeObject(forKey: Self.savedKey); return }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        UserDefaults.standard.set(data, forKey: Self.savedKey)
    }

    // The snapshot does not change when an AX write moves a window. Two
    // same-sized windows of one app can occupy exactly the same corner.
    nonisolated static func takeParkedWindow(pid: pid_t, parked: CGRect, from windows: inout [WindowManager.OpenWindow]) -> WindowManager.OpenWindow? {
        guard let index = windows.firstIndex(where: {
            $0.target.pid == pid && SwitcherWindowList.close($0.frame, parked, tolerance: 12)
        }) else { return nil }
        return windows.remove(at: index)
    }

    /// Pure: 9.30: a window that wasn't read (its app is hidden or didn't answer
    /// in time) but still stands behind the corner. It was forgotten, and
    /// stayed there for good.
    nonisolated static func stillWaits(pid: pid_t, parked: CGRect, among windows: [(pid: pid_t, frame: CGRect)]) -> Bool {
        windows.contains { $0.pid == pid && SwitcherWindowList.close($0.frame, parked, tolerance: 12) }
    }

    /// Windows that an AOM that crashed left behind the corner.
    func recover() {
        unreadableRecovery = false
        recoveryPending = false
        guard let object = UserDefaults.standard.object(forKey: Self.savedKey) else { owed = []; return }
        guard let data = object as? Data, let records = try? JSONDecoder().decode([Saved].self, from: data) else {
            unreadableRecovery = true
            AOMExtraNotice.warn("Workspaces Can’t Move Windows", "The saved window positions couldn’t be read.", key: "workspaces")
            return
        }
        owed = records.filter {
            NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier == $0.bundleID
        }
        guard !owed.isEmpty else { save(); return }
        recoveryPending = true
        restoreOwed()
    }

    private func restoreOwed() {
        guard AXIsProcessTrusted() else { return }
        recoveryRead &+= 1
        let request = recoveryRead
        let epoch = epoch
        WindowManager.shared.readWindows(holdsPlacing: false) { [self] windows in
            // Nothing was read: they stay written down.
            guard epoch == self.epoch, request == recoveryRead, AXIsProcessTrusted(), var windows else { return }
            recoveryPending = false
            // What waits in a workspace now is no window of the time before.
            windows.removeAll { holds($0.target) }
            let standing = SwitcherWindowReader.serverWindows().filter { $0.layer == 0 && !isParked($0.pid, at: $0.frame) }.map { (pid: $0.pid, frame: $0.frame) }
            let screens = WindowManager.shared.screens()
            owed = owed.filter { one in
                guard let window = Self.takeParkedWindow(pid: one.pid, parked: one.parked, from: &windows) else {
                    return Self.stillWaits(pid: one.pid, parked: one.parked, among: standing)
                }
                return !Self.write(Self.reachable(one.home, screens: screens).origin, to: window.target.window, within: 0.3)
            }
            save()
        }
    }
}
