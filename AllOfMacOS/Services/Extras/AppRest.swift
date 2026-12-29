import AOMCore
import AppKit
import CoreAudio
import Darwin

extension NSRunningApplication {
    /// Quits it. One that rests has to be up to be asked.
    @discardableResult
    func askToQuit() -> Bool {
        AppRest.release(processIdentifier)
        return terminate()
    }
}

/// 9.5: apps the person chose rest while another one is in front. They get the
/// processor's leftovers (macOS's own background class), or stand still until
/// they are needed. Nothing is changed for good: AOM wakes them when it quits,
/// and a guard does if AOM is killed.
@MainActor
final class AppRest: ObservableObject, AOMExtraService {
    static let shared = AppRest()

    enum Way: String, CaseIterable {
        case slow, stop
        var title: String {
            switch self {
            case .slow: "Slow Down"
            case .stop: "Stop"
            }
        }
    }

    nonisolated static let wayKey = "AOMAppRest.way"
    nonisolated static let delayKey = "AOMAppRest.delay"
    nonisolated static let apps = AOMAppList(key: "AOMAppRest.apps")
    nonisolated static let delays = [0, 30, 60, 300]
    nonisolated static let usualDelay = 60
    /// How long a stopped app is up when it is only asked something.
    nonisolated static let visit: TimeInterval = 10

    struct Rest: Equatable, Sendable {
        /// The app first, then all that belongs to it.
        var pids: [pid_t]
        var isStopped: Bool
        /// Up for a moment, until then.
        var upUntil: Date?
    }

    /// Read from any thread: whoever asks an app something wakes it first.
    nonisolated static let resting = AOMLocked<[pid_t: Rest]>([:])

    /// The names of those that rest now, for its row in Settings.
    @Published private(set) var names: [String] = []

    private var observers: [NSObjectProtocol] = []
    private var gate: NSKeyValueObservation?
    private var waits: [pid_t: DispatchWorkItem] = [:]
    /// Chosen apps that make or record sound, and so don't rest.
    private var heard: Set<pid_t> = []
    private var sound: AOMSoundWatch?
    private let clicks = EventMonitorBag()
    private var isRunning = false
    private var isListening = false
    private var isPlanning = false
    private var lastDragLook: TimeInterval = 0
    private let guardian = KeyMappingGuard()
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.app-rest", qos: .utility)

    private var way: Way { UserDefaults.standard.string(forKey: Self.wayKey).flatMap(Way.init(rawValue:)) ?? .slow }
    private var delay: TimeInterval { TimeInterval(UserDefaults.standard.object(forKey: Self.delayKey) as? Int ?? Self.usualDelay) }

    // MARK: On and off

    func start() {
        isRunning = true
        AOMAX.willAsk = { AppRest.touch($0) }
        let center = NSWorkspace.shared.notificationCenter
        func hear(_ name: Notification.Name, _ work: @escaping @MainActor (AppRest, pid_t?) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated { if let self { work(self, pid) } }
            })
        }
        // macOS tells of an app that comes to the front also while it stands still.
        hear(NSWorkspace.didActivateApplicationNotification) { rest, pid in
            if let pid { rest.wake(pid) }
            rest.planSoon()
        }
        hear(NSWorkspace.didLaunchApplicationNotification) { rest, _ in rest.planSoon() }
        hear(NSWorkspace.didTerminateApplicationNotification) { rest, pid in if let pid { rest.wake(pid) } }
        // An app that stands still can't say that it is ready for sleep.
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.willPowerOffNotification, NSWorkspace.sessionDidResignActiveNotification] {
            hear(name) { rest, _ in rest.wakeAll() }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] { hear(name) { rest, _ in rest.planAll() } }
        gate = AutomationGate.observe { [weak self] in
            guard let self else { return }
            if AutomationGate.isOn { self.planAll() } else { self.wakeAll() }
        }
        sound = AOMSoundWatch([kAudioProcessPropertyIsRunningOutput, kAudioProcessPropertyIsRunningInput]) { [weak self] in self?.listen() }
        planAll()
    }

    func stop() {
        isRunning = false
        AOMAX.willAsk = { _ in }
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        gate = nil
        sound = nil
        heard = []
        wakeAll()
        // AOM may be about to end.
        queue.sync {}
    }

    func settingsChanged() {
        let stops = way == .stop
        for (pid, rest) in Self.resting.value where rest.isStopped != stops || !isChosen(pid) { wake(pid) }
        planAll()
    }

    // MARK: Who rests

    /// Pure: whether an app may rest now.
    nonisolated static func mayRest(_ bundleID: String?, chosen: [String], isFront: Bool, isHeard: Bool, isPaused: Bool) -> Bool {
        guard let bundleID, !isFront, !isHeard, !isPaused, !FocusIdlePolicy.isProtected(bundleID) else { return false }
        return chosen.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    /// Pure: the app and all that runs for it, the app first. `others` are the
    /// other apps and AOM: they and what runs for them are left alone.
    nonisolated static func family(of root: pid_t, others: Set<pid_t>, parents: [pid_t: pid_t], responsible: (pid_t) -> pid_t?) -> [pid_t] {
        let owners = FocusSystemProbes.rootAssignments(roots: others.union([root]), parents: parents)
        let own = parents.keys.filter { pid in
            guard pid != root, pid > 1 else { return false }
            if let owner = owners[pid] { return owner == root }
            // What launchd started for it: Safari's pages, for one.
            return parents[pid] == 1 && responsible(pid) == root
        }
        return [root] + own.sorted()
    }

    /// The app macOS holds responsible for a program that launchd started.
    nonisolated private static func responsible(_ pid: pid_t) -> pid_t? {
        guard #available(macOS 14.2, *) else { return nil }
        return AppAudioEngine.responsiblePID?(pid)
    }

    private func isChosen(_ pid: pid_t) -> Bool {
        guard isRunning, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
        return Self.mayRest(app.bundleIdentifier, chosen: Self.apps.ids(), isFront: app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                            isHeard: heard.contains(pid), isPaused: !AutomationGate.isOn)
    }

    /// Once the app that was in front knows that it no longer is.
    private func planSoon() {
        guard !isPlanning else { return }
        isPlanning = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                self?.isPlanning = false
                self?.planAll()
            }
        }
    }

    private func planAll() {
        let known = Self.resting.value
        if !Self.apps.ids().isEmpty {
            for app in NSWorkspace.shared.runningApplications where Self.apps.contains(app.bundleIdentifier) {
                let pid = app.processIdentifier
                if known[pid] == nil, waits[pid] == nil, isChosen(pid) { plan(pid, after: delay) }
            }
        }
        for (pid, wait) in waits where !isChosen(pid) {
            wait.cancel()
            waits[pid] = nil
        }
    }

    private func plan(_ pid: pid_t, after seconds: TimeInterval) {
        waits[pid]?.cancel()
        let wait = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.lookAtFamily(pid) } }
        waits[pid] = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.3, seconds), execute: wait)
    }

    private func lookAtFamily(_ pid: pid_t) {
        waits[pid] = nil
        guard isChosen(pid) else { return }
        let others = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
            .union([getpid()]).subtracting([pid])
        let stops = way == .stop
        queue.async {
            // 9.6.2: when nobody can say whether it plays or records, it isn't
            // stopped, only slowed down.
            let sound = AOMInUse.sound(), heard = sound.map { $0.playing.union($0.recording) } ?? []
            let stops = stops && sound != nil
            let family = heard.contains(pid) ? [] : Self.family(of: pid, others: others, parents: FocusSystemProbes.parentMap(), responsible: { Self.responsible($0) })
            AOMMain.async { [weak self] in
                guard let self else { return }
                if family.isEmpty { self.heard.insert(pid); return }
                self.layDown(pid, Rest(pids: family, isStopped: stops))
            }
        }
    }

    /// On the main thread, where the news of an app in front comes too.
    private func layDown(_ pid: pid_t, _ found: Rest) {
        guard isChosen(pid) else { return }
        var rest = found, all = Self.resting.value
        all[pid] = rest
        // Nobody would wake it if AOM ended now: it is only slowed down then.
        if !guardian.protect(Self.waking(all), command: ["/bin/sh", "-c"]) { rest.isStopped = false }
        Self.resting.withValue { $0[pid] = rest }
        Self.apply(rest)
        changed()
    }

    // MARK: Down and up

    nonisolated static func apply(_ rest: Rest) {
        for pid in rest.pids {
            if rest.isStopped { kill(pid, SIGSTOP) } else { setpriority(PRIO_DARWIN_PROCESS, id_t(pid), PRIO_DARWIN_BG) }
        }
    }

    /// The helpers first: the app would take one that stands still for a hung one.
    nonisolated static func lift(_ rest: Rest) {
        for pid in rest.pids.reversed() {
            if rest.isStopped { kill(pid, SIGCONT) } else { setpriority(PRIO_DARWIN_PROCESS, id_t(pid), 0) }
        }
    }

    /// Pure: the shell command that wakes all of them, nil without any.
    nonisolated static func waking(_ resting: [pid_t: Rest]) -> String? {
        let list = resting.sorted { $0.key < $1.key }.map(\.value)
        let stopped = list.filter(\.isStopped).flatMap { $0.pids.reversed() }, slowed = list.filter { !$0.isStopped }.flatMap(\.pids)
        var parts: [String] = []
        if !stopped.isEmpty { parts.append("kill -CONT " + stopped.map(String.init).joined(separator: " ")) }
        if !slowed.isEmpty { parts.append("for p in " + slowed.map(String.init).joined(separator: " ") + "; do /usr/sbin/taskpolicy -B -p $p; done") }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    private func wake(_ pid: pid_t) {
        waits.removeValue(forKey: pid)?.cancel()
        guard let rest = Self.resting.withValue({ $0.removeValue(forKey: pid) }) else { return }
        Self.lift(rest)
        if !rest.isStopped { liftNewcomers(of: pid, but: rest) }
        changed()
    }

    private func wakeAll() {
        waits.values.forEach { $0.cancel() }
        waits = [:]
        for pid in Self.resting.value.keys { wake(pid) }
    }

    /// What a slowed app started meanwhile was slow from the start.
    private func liftNewcomers(of pid: pid_t, but rest: Rest) {
        queue.async {
            let new = Self.family(of: pid, others: [getpid()], parents: FocusSystemProbes.parentMap(), responsible: { Self.responsible($0) })
            // It may be down again already.
            guard Self.resting.value[pid] == nil else { return }
            for child in new where !rest.pids.contains(child) && Self.resting.value[child] == nil { setpriority(PRIO_DARWIN_PROCESS, id_t(child), 0) }
        }
    }

    /// Wakes a stopped app for a moment, from any thread; one that isn't, isn't touched.
    nonisolated static func touch(_ pid: pid_t) {
        let until = Date().addingTimeInterval(visit)
        let woken = resting.withValue { all -> (rest: Rest, isFirst: Bool)? in
            guard var rest = all[pid], rest.isStopped else { return nil }
            let isFirst = rest.upUntil == nil
            rest.upUntil = until
            all[pid] = rest
            return (rest, isFirst)
        }
        guard let woken, woken.isFirst else { return }
        lift(woken.rest)
        AOMMain.async { shared.layDownAgain(pid, at: until) }
    }

    /// Wakes an app that is asked to quit, and leaves it up: it may have to save first.
    nonisolated static func release(_ pid: pid_t) {
        guard resting.value[pid] != nil else { return }
        touch(pid)
        AOMMain.async { shared.wake(pid) }
    }

    private func layDownAgain(_ pid: pid_t, at date: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, date.timeIntervalSinceNow)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let until = Self.resting.value[pid]?.upUntil else { return }
                if until.timeIntervalSinceNow > 0.1 { return self.layDownAgain(pid, at: until) }
                // Looked at anew: it may have started something, or play now.
                Self.resting.withValue { $0[pid] = nil }
                self.changed()
                self.lookAtFamily(pid)
            }
        }
    }

    // MARK: What wakes one

    /// A stopped app doesn't notice a click on its window, or a file dragged to it.
    private func followClicks() {
        let wanted = Self.resting.value.values.contains(where: \.isStopped)
        guard wanted != isListening else { return }
        isListening = wanted
        guard wanted else { clicks.removeAll(); return }
        clicks.addGlobal([.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged]) { [weak self] event in
            MainActor.assumeIsolated { self?.pressed(event) }
        }
    }

    private func pressed(_ event: NSEvent) {
        if event.type == .leftMouseDragged {
            guard event.timestamp - lastDragLook > 0.2 else { return }
            lastDragLook = event.timestamp
        }
        let point = NSEvent.mouseLocation, screens = NSScreen.screens
        let isOnMenuBar = screens.contains { $0.frame.insetBy(dx: -1, dy: -1).contains(point) && point.y > $0.visibleFrame.maxY }
        // The Dock and the menu bar may be about any of them.
        if isOnMenuBar || (event.type != .leftMouseDragged && AOMDockPlace.isNearEdge(point, screens: screens.map(\.frame))) {
            Self.resting.value.keys.forEach { Self.touch($0) }
            return
        }
        let place = event.cgEvent?.location ?? CGPoint(x: point.x, y: AOMScreenCoords.primaryHeight - point.y)
        guard let owner = WindowHitSnapshot.current()?.hit(place)?.identity.ownerPID else { return }
        for (pid, rest) in Self.resting.value where rest.pids.contains(owner) { Self.touch(pid) }
    }

    /// Some app began or stopped making sound.
    private func listen() {
        guard !heard.isEmpty || !Self.resting.value.isEmpty else { return }
        queue.async {
            guard let now = AOMInUse.sound().map({ $0.playing.union($0.recording) }) else { return }
            AOMMain.async { [weak self] in
                guard let self else { return }
                for pid in Self.resting.value.keys where now.contains(pid) {
                    self.wake(pid)
                    self.heard.insert(pid)
                }
                let silent = self.heard.subtracting(now)
                guard !silent.isEmpty else { return }
                self.heard.subtract(silent)
                self.planAll()
            }
        }
    }

    private func changed() {
        let all = Self.resting.value
        guardian.protect(Self.waking(all), command: ["/bin/sh", "-c"])
        followClicks()
        let now = all.keys.compactMap { NSRunningApplication(processIdentifier: $0)?.localizedName }.sorted()
        if names != now { names = now }
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    func showForPreview(_ names: [String]) { self.names = names }
#endif
}

/// App Rest only checks for Dock clicks near screen edges.
enum AOMDockPlace {
    /// As deep as the largest Dock with its magnification.
    static let deepest: CGFloat = 180

    /// Near enough to a screen's edge to be on the Dock at all, so that a click
    /// anywhere else asks nothing.
    static func isNearEdge(_ point: CGPoint, screens: [CGRect]) -> Bool {
        screens.contains { screen in
            screen.insetBy(dx: -1, dy: -1).contains(point)
                && (point.y - screen.minY <= deepest || point.x - screen.minX <= deepest || screen.maxX - point.x <= deepest)
        }
    }
}
