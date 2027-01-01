import AOMCore
import AppKit
import Combine

/// 9.5 (A3): windows go back to a monitor that is plugged in again, or that
/// comes back after sleep. While two displays are connected the places are
/// written down ten seconds after the last click or change of app, one list
/// for each set of displays, in memory alone. Nothing is written while a
/// display goes. Undo Last Window Placement takes the return back.
@MainActor
final class WindowReturn: AOMExtraService {
    private var known: [String: [WindowReturnPlan.Place]] = [:]
    /// Where the windows were once a display had gone.
    private var pushed: [WindowReturnPlan.Place]?
    private var displays: [String] = []
    private var isChanging = false
    private var isAsleep = false
    private var screen: AnyCancellable?
    private var epoch = 0
    private var writing: DispatchWorkItem?
    private var settling: DispatchWorkItem?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var monitor: Any?

    private static let quiet: TimeInterval = 10
    private static let settled: TimeInterval = 3

    func start() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview, observers.isEmpty else { return }
        displays = DisplayTopology.currentIDs
        let workspace = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ work: @escaping @MainActor () -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { work() } }))
        }
        on(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.displaysChange() }
        on(workspace, NSWorkspace.didActivateApplicationNotification) { [weak self] in self?.writeSoon() }
        on(workspace, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in
            self?.epoch &+= 1
            self?.writeSoon()
        }
        on(.default, PermissionWatchdog.accessibilityLost) { [weak self] in self?.epoch &+= 1 }
        on(workspace, NSWorkspace.screensDidWakeNotification) { [weak self] in self?.displaysChange() }
        screen = AOMScreenUse.shared.$isInUse.sink { [weak self] active in
            guard let self else { return }
            self.isAsleep = !active
            if !active {
                self.epoch &+= 1
                self.writing?.cancel(); self.settling?.cancel()
                self.monitor.map(NSEvent.removeMonitor); self.monitor = nil
            } else if self.isChanging || DisplayTopology.currentIDs != self.displays {
                self.displaysChange()
            } else {
                self.watchClicks()
                self.writeSoon()
            }
        }
    }

    func stop() {
        screen = nil
        epoch &+= 1
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        writing?.cancel()
        settling?.cancel()
        (known, pushed, isChanging) = ([:], nil, false)
    }

    /// A window that is carried or resized ends with the button let go. With
    /// one display there is nothing to write down, and nothing listens.
    private func watchClicks() {
        if displays.count > 1, monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in MainActor.assumeIsolated { self?.writeSoon() } }
        } else if displays.count < 2, let old = monitor {
            NSEvent.removeMonitor(old)
            monitor = nil
        }
    }

    // MARK: Writing down

    private func writeSoon() {
        guard displays.count > 1, !isChanging, !isAsleep else { return }
        writing?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.write() } }
        writing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.quiet, execute: work)
    }

    private func write() {
        guard !isChanging, !isAsleep, !ScreenLock.isLocked, DisplayTopology.currentIDs == displays else { return }
        let now = Self.places(), seen = Set(now.map(\.window)), key = displays.joined(separator: "+")
        // A window on another Space keeps the place it had when it was seen.
        let alive = Set(SwitcherWindowReader.serverWindows().map(\.windowID))
        known[key] = now + (known[key] ?? []).filter { !seen.contains($0.window) && alive.contains($0.window) }
    }

    /// The windows on the screen now, as the window server has them.
    private static func places() -> [WindowReturnPlan.Place] {
        let screens = WindowManager.shared.screens(), ids = NSScreen.screens.map { DisplayTopology.identifier($0) ?? "" }
        let own = ProcessInfo.processInfo.processIdentifier
        return SwitcherWindowReader.serverWindows().compactMap { window in
            guard window.isOnScreen, window.layer == 0, window.alpha > 0, window.pid != own, window.frame.width > 80, window.frame.height > 60,
                  !Workspaces.shared.isParked(window.pid, at: window.frame),
                  let index = WindowGeometry.screenIndex(for: window.frame, screens: screens.map(\.frame)), ids.indices.contains(index), !ids[index].isEmpty else { return nil }
            let room = screens[index].visible, frame = window.frame
            return .init(window: window.windowID, pid: window.pid, display: ids[index],
                         part: CGRect(x: (frame.minX - room.minX) / room.width, y: (frame.minY - room.minY) / room.height,
                                      width: frame.width / room.width, height: frame.height / room.height))
        }
    }

    // MARK: Putting back

    private func displaysChange() {
        epoch &+= 1
        isChanging = true
        writing?.cancel()
        settling?.cancel()
        guard !isAsleep, !observers.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.displaysSettled() } }
        settling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settled, execute: work)
    }

    private func displaysSettled() {
        // It goes on once the screens are awake, or unlocked: macOS moves
        // windows until then.
        guard !isAsleep, !ScreenLock.isLocked else { return }
        let now = DisplayTopology.currentIDs, before = displays
        displays = now
        isChanging = false
        watchClicks()
        if now.count < before.count {
            pushed = Self.places()
        } else if let places = known[now.joined(separator: "+")] {
            putBack(places)
        }
        if now.count > 1 { writeSoon() }
    }

    nonisolated static func matches(pid: pid_t, frame: CGRect, among windows: [(pid_t, CGRect)]) -> [Int] {
        windows.indices.filter { windows[$0].0 == pid && WindowGeometry.close(windows[$0].1, frame) }
    }

    /// Windows of one app that lie on one another can't be told apart. That
    /// matters only when they don't all go to the same place.
    nonisolated static func goTogether(_ windows: [CGWindowID], with move: WindowReturnPlan.Place, moves: [WindowReturnPlan.Place]) -> Bool {
        windows.contains(move.window) && windows.allSatisfy { window in
            moves.contains { $0.window == window && $0.display == move.display && $0.part == move.part }
        }
    }

    private func putBack(_ before: [WindowReturnPlan.Place]) {
        let now = Self.places()
        let moves = WindowReturnPlan.moves(before: before, pushed: pushed, now: now, displays: Set(displays))
        pushed = nil
        guard !moves.isEmpty, AXIsProcessTrusted() else { return }
        let frames = Dictionary(SwitcherWindowReader.serverWindows().map { ($0.windowID, $0.frame) }, uniquingKeysWith: { first, _ in first })
        let screens = WindowManager.shared.screens(), ids = NSScreen.screens.map { DisplayTopology.identifier($0) ?? "" }
        let request = epoch
        WindowManager.shared.readWindows(holdsPlacing: false) { [weak self] windows in
            guard let self, self.epoch == request, !self.isAsleep, !ScreenLock.isLocked, AXIsProcessTrusted(),
                  self.displays == DisplayTopology.currentIDs, let windows else { return }
            let live = SwitcherWindowReader.serverWindows().filter { $0.layer == 0 && $0.isOnScreen }
            let serverFrames = live.map { ($0.pid, $0.frame) }
            let appFrames = windows.map { ($0.target.pid, $0.frame) }
            var used = Set<Int>()
            let placements = moves.compactMap { move -> (WindowManager.Target, CGRect)? in
                guard let frame = frames[move.window], let screen = ids.firstIndex(of: move.display), screens.indices.contains(screen),
                      case let rows = Self.matches(pid: move.pid, frame: frame, among: serverFrames),
                      Self.goTogether(rows.map { live[$0].windowID }, with: move, moves: moves),
                      case let same = Self.matches(pid: move.pid, frame: frame, among: appFrames), same.count == rows.count,
                      let index = same.first(where: { used.insert($0).inserted }) else { return nil }
                return (windows[index].target, WindowGeometry.snapFrame(normalized: move.part, visible: screens[screen].visible))
            }
            guard !placements.isEmpty else { return }
            WindowManager.shared.applyPlacements(placements) { moved, _ in
                guard moved > 0 else { return }
                AOMExtraNotice.say(moved == 1 ? "1 Window Back" : "\(moved) Windows Back", "Where it was on the monitor", symbol: AOMExtra.windowReturn.symbol, key: "windowReturn")
            }
        }
    }
}
