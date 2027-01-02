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
        var members: [AppRestMember]
        var isStopped: Bool
        /// Up for a moment, until then.
        var upUntil: Date?
        var visitToken: UUID?
    }

    /// Family enumeration is a whole process-table read. A request for a
    /// single PID remains in flight after cancellation until its callback
    /// finishes, but can no longer put the app to rest.
    struct FamilyRequests {
        private struct Request { let ticket: UUID; var valid = true }
        private var pending: [pid_t: Request] = [:]

        func contains(_ pid: pid_t) -> Bool { pending[pid] != nil }

        mutating func begin(_ pid: pid_t) -> UUID? {
            guard pending[pid] == nil else { return nil }
            let ticket = UUID()
            pending[pid] = Request(ticket: ticket)
            return ticket
        }

        mutating func invalidate(_ pid: pid_t) { pending[pid]?.valid = false }

        mutating func invalidateAll() {
            for pid in Array(pending.keys) { invalidate(pid) }
        }

        mutating func finish(_ pid: pid_t, ticket: UUID) -> Bool {
            guard let request = pending[pid], ticket == request.ticket else { return false }
            pending[pid] = nil
            return request.valid
        }
    }

    enum VisitExpiry: Equatable { case stale, again(Date), ended }

    /// Called while holding the shared state lock: a newly extended visit
    /// cannot race a separate check and removal by the old timer.
    nonisolated static func expireVisit(_ all: inout [pid_t: Rest], pid: pid_t, ticket: UUID, now: Date) -> VisitExpiry {
        guard let rest = all[pid], rest.visitToken == ticket, let until = rest.upUntil else { return .stale }
        if until > now { return .again(until) }
        all[pid] = nil
        return .ended
    }

    /// Read from any thread: whoever asks an app something wakes it first.
    nonisolated static let resting = AOMLocked<[pid_t: Rest]>([:])

    /// The names of those that rest now, for its row in Settings.
    @Published private(set) var names: [String] = []

    private var observers: [NSObjectProtocol] = []
    private var gate: NSKeyValueObservation?
    private var waits: [pid_t: DispatchWorkItem] = [:]
    private var familyRequests = FamilyRequests()
    private var shutdownTicket: UUID?
    /// Chosen apps that make or record sound, and so don't rest.
    private var heard: Set<pid_t> = []
    private var sound: AOMSoundWatch?
    private let clicks = EventMonitorBag()
    private var isRunning = false
    struct Availability {
        var asleep = false
        var inactive = false
        var shuttingDown = false
        var ready: Bool { !asleep && !inactive && !shuttingDown }
    }
    private var availability = Availability()
    private var epoch = 0
    private var isListening = false
    private var isPlanning = false
    private var lastDragLook: TimeInterval = 0
    private let guardian = KeyMappingGuard()
    private var receipt: AppRestReceiptStore.Armed?
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.app-rest", qos: .utility)

    private var way: Way { UserDefaults.standard.string(forKey: Self.wayKey).flatMap(Way.init(rawValue:)) ?? .slow }
    private var delay: TimeInterval { TimeInterval(UserDefaults.standard.object(forKey: Self.delayKey) as? Int ?? Self.usualDelay) }
    private struct Policy: Equatable {
        var way: Way
        var delay: TimeInterval
        var apps: Set<String>
    }
    private var policy: Policy?
    private var configuredPolicy: Policy { Policy(way: way, delay: delay, apps: Set(Self.apps.ids().map { $0.lowercased() })) }

    // MARK: On and off

    func start() {
        guard !isRunning else { return }
        isRunning = true
        policy = configuredPolicy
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
        hear(NSWorkspace.willSleepNotification) { rest, _ in rest.availability.asleep = true; rest.wakeAll() }
        hear(NSWorkspace.willPowerOffNotification) { rest, _ in
            rest.availability.shuttingDown = true
            let ticket = UUID()
            rest.shutdownTicket = ticket
            rest.wakeAll()
            // Nobody says that a shutdown was cancelled.
            DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak rest] in
                MainActor.assumeIsolated {
                    guard let rest, rest.isRunning, rest.availability.shuttingDown, rest.shutdownTicket == ticket else { return }
                    rest.shutdownTicket = nil
                    rest.availability.shuttingDown = false
                    rest.planAll()
                }
            }
        }
        hear(NSWorkspace.sessionDidResignActiveNotification) { rest, _ in rest.availability.inactive = true; rest.wakeAll() }
        hear(NSWorkspace.didWakeNotification) { rest, _ in rest.availability.asleep = false; rest.planAll() }
        hear(NSWorkspace.sessionDidBecomeActiveNotification) { rest, _ in rest.availability.inactive = false; rest.planAll() }
        gate = AutomationGate.observe { [weak self] in
            guard let self else { return }
            if AutomationGate.isOn { self.planAll() } else { self.wakeAll() }
        }
        sound = AOMSoundWatch([kAudioProcessPropertyIsRunningOutput, kAudioProcessPropertyIsRunningInput]) { [weak self] in self?.listen() }
        planAll()
    }

    func stop() {
        isRunning = false
        policy = nil
        shutdownTicket = nil
        availability = Availability()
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
        let updated = configuredPolicy
        if updated != policy {
            policy = updated
            waits.values.forEach { $0.cancel() }
            waits = [:]
            familyRequests.invalidateAll()
        }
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

    /// Take each process's birth and its parent from the same kernel read.
    /// If a parent PID now identifies a newer process than its "child", that
    /// edge is stale. No unreadable member is given a PID-only fallback.
    nonisolated private static func members(of root: AppRestMember, others: Set<pid_t>) -> [AppRestMember]? {
        var parents: [pid_t: pid_t] = [:], processes: [pid_t: AppRestProcess] = [:]
        for pid in PaletteProcesses.allPIDs() {
            guard let record = PaletteProcesses.bsd(pid),
                  let identity = AppRestProcess.sample(pid, from: record) else { continue }
            parents[pid] = record.ppid
            processes[pid] = identity
        }
        guard processes[root.process.pid] == root.process else { return nil }
        let validParents = parents.filter { pid, parent in
            guard let ancestor = processes[parent], let child = processes[pid] else { return true }
            return ancestor.started <= child.started
        }
        let family = Self.family(of: root.process.pid, others: others, parents: validParents, responsible: { Self.responsible($0) })
        let result = family.compactMap { pid -> AppRestMember? in
            guard let process = processes[pid], let path = PaletteProcesses.path(pid) else { return nil }
            return AppRestMember(process: process, executable: path)
        }
        guard result.first == root else { return nil }
        return result
    }

    /// The app macOS holds responsible for a program that launchd started.
    nonisolated private static func responsible(_ pid: pid_t) -> pid_t? {
        guard #available(macOS 14.2, *) else { return nil }
        return AppAudioEngine.responsiblePID?(pid)
    }

    private func isChosen(_ pid: pid_t) -> Bool {
        guard isRunning, availability.ready, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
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
        guard isRunning, availability.ready else { return }
        let known = Self.resting.value
        if !Self.apps.ids().isEmpty {
            for app in NSWorkspace.shared.runningApplications where Self.apps.contains(app.bundleIdentifier) {
                let pid = app.processIdentifier
                if known[pid] == nil, waits[pid] == nil, !familyRequests.contains(pid), isChosen(pid) { plan(pid, after: delay) }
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
        guard isChosen(pid), let root = AppRestMember.current(pid), let ticket = familyRequests.begin(pid) else { return }
        let others = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
            .union([getpid()]).subtracting([pid])
        let stops = way == .stop
        let epoch = epoch
        queue.async {
            // 9.6.2: when nobody can say whether it plays or records, it isn't
            // stopped, only slowed down.
            let family = Self.members(of: root, others: others)
            // The full process table may be slow. Read audio last, as close
            // to admission as possible rather than before that enumeration.
            let sound = AOMInUse.sound(), heard = sound.map { $0.playing.union($0.recording) } ?? []
            let stops = stops && sound != nil
            AOMMain.async { [weak self] in
                guard let self else { return }
                let valid = self.familyRequests.finish(pid, ticket: ticket)
                guard valid, self.epoch == epoch, AppRestMember.current(pid) == root else {
                    self.planAll()
                    return
                }
                if heard.contains(pid) { self.heard.insert(pid); return }
                guard let family else { return }
                self.layDown(pid, Rest(members: family, isStopped: stops && self.way == .stop))
            }
        }
    }

    /// On the main thread, where the news of an app in front comes too.
    private func layDown(_ pid: pid_t, _ found: Rest) {
        guard isChosen(pid), Self.resting.value[pid] == nil, let root = found.members.first,
              AppRestMember.current(pid) == root else { return }
        var all = Self.resting.value
        all[pid] = found
        // An app not protected by a running guard is left as it is.
        guard protect(all) else { return }
        // The state and the process change are one critical section. An AX
        // caller lifting this app must not return before a pending stop.
        Self.resting.withValue { all in
            all[pid] = found
            Self.apply(found)
        }
        changed()
    }

    // MARK: Down and up

    nonisolated static func apply(_ rest: Rest) {
        for member in rest.members where PaletteProcesses.path(member.process.pid) == member.executable {
            member.process.perform(rest.isStopped ? .stop : .slow)
        }
    }

    /// The helpers first: the app would take one that stands still for a hung one.
    nonisolated static func lift(_ rest: Rest) {
        for member in rest.members.reversed() {
            member.process.perform(rest.isStopped ? .resume : .restorePriority)
        }
    }

    /// Strictly typed recovery data. Only its private receipt handle, not
    /// these process IDs, is accepted by the executable's recovery mode.
    nonisolated static func waking(_ resting: [pid_t: Rest]) -> String? {
        let list = resting.sorted { $0.key < $1.key }.map(\.value)
        let entries = list.flatMap { rest in
            rest.members.reversed().map { AppRestRecovery.Entry(process: $0.process, resume: rest.isStopped) }
        }
        return AppRestRecovery.encode(entries)
    }

    @discardableResult private func protect(_ all: [pid_t: Rest]) -> Bool {
        if all.isEmpty {
            guardian.protect(nil)
            receipt?.discard(); receipt = nil
            return true
        }
        guard let executable = Bundle.main.executableURL?.path, let payload = Self.waking(all) else { return false }
        let command = [executable, AppRestRecovery.flag]
        if let receipt, receipt.plan == payload, receipt.isPresent {
            return guardian.protect(receipt.id, command: command)
        }
        guard let store = AppRestReceiptStore.system, let owner = AppRestReceiptStore.ownProcess,
              let next = try? store.arm(payload, owner: owner) else { return false }
        guard guardian.protect(next.id, command: command) else { next.discard(); return false }
        let old = receipt
        receipt = next
        old?.discard()
        return true
    }

    private func wake(_ pid: pid_t) {
        waits.removeValue(forKey: pid)?.cancel()
        familyRequests.invalidate(pid)
        guard let rest = Self.resting.withValue({ all -> Rest? in
            guard let rest = all.removeValue(forKey: pid) else { return nil }
            Self.lift(rest)
            return rest
        }) else { return }
        if !rest.isStopped { liftNewcomers(of: pid, but: rest) }
        changed()
    }

    private func wakeAll() {
        epoch &+= 1
        familyRequests.invalidateAll()
        heard = []
        waits.values.forEach { $0.cancel() }
        waits = [:]
        for pid in Self.resting.value.keys { wake(pid) }
    }

    /// What a slowed app started meanwhile was slow from the start.
    private func liftNewcomers(of pid: pid_t, but rest: Rest) {
        guard let root = rest.members.first, root.process.pid == pid else { return }
        let others = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
            .union([getpid()]).subtracting([pid])
        queue.async {
            guard let family = Self.members(of: root, others: others),
                  AppRestMember.current(pid) == root, Self.resting.value[pid] == nil else { return }
            let previous = Set(rest.members.map { $0.process.pid })
            for child in family where !previous.contains(child.process.pid) && Self.resting.value[child.process.pid] == nil {
                child.process.perform(.restorePriority)
            }
        }
    }

    /// Wakes a stopped app for a moment, from any thread; one that isn't, isn't touched.
    nonisolated static func touch(_ pid: pid_t) {
        let until = Date().addingTimeInterval(visit)
        let started = resting.withValue { all -> UUID? in
            guard var rest = all[pid], rest.isStopped else { return nil }
            rest.upUntil = max(rest.upUntil ?? until, until)
            if rest.visitToken != nil { all[pid] = rest; return nil }
            let token = UUID()
            rest.visitToken = token
            all[pid] = rest
            // Restore before releasing the lock: another AX caller must not
            // observe a visit in progress while the process is still stopped.
            lift(rest)
            return token
        }
        guard let started else { return }
        AOMMain.async { shared.layDownAgain(pid, ticket: started, at: until) }
    }

    /// Wakes an app that is asked to quit, and leaves it up: it may have to save first.
    nonisolated static func release(_ pid: pid_t) {
        guard resting.value[pid] != nil else { return }
        touch(pid)
        AOMMain.async { shared.wake(pid) }
    }

    private func layDownAgain(_ pid: pid_t, ticket: UUID, at date: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, date.timeIntervalSinceNow)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let expiry = Self.resting.withValue { all in Self.expireVisit(&all, pid: pid, ticket: ticket, now: Date()) }
                switch expiry {
                case .stale: return
                case .again(let until): self.layDownAgain(pid, ticket: ticket, at: until)
                case .ended:
                    // Looked at anew: it may have started something, or play now.
                    self.changed()
                    self.lookAtFamily(pid)
                }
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
        for (pid, rest) in Self.resting.value where rest.members.contains(where: { $0.process.pid == owner }) { Self.touch(pid) }
    }

    /// Some app began or stopped making sound.
    private func listen() {
        guard !heard.isEmpty || !Self.resting.value.isEmpty else { return }
        let epoch = epoch
        queue.async {
            guard let now = AOMInUse.sound().map({ $0.playing.union($0.recording) }) else { return }
            AOMMain.async { [weak self] in
                guard let self, self.epoch == epoch else { return }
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
        protect(all)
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
