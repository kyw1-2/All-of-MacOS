import AOMCore
import AppKit
import Combine

/// One rule as the page shows it: the app if it runs, how long it has been
/// idle, what holds it back, what happens next, and its memory.
struct FocusIdleRow: Identifiable, Equatable {
    var rule: FocusIdleRule
    var app: FocusRunningApp?
    var idleSeconds: TimeInterval?
    var exclusion: FocusIdleExclusion?
    var memoryBytes: UInt64?
    var nextAction: FocusIdleAction?
    var nextActionAt: Date?
    var id: UUID { rule.id }

    /// "Idle 42 min · 286 MB · quits in 18 min", "In front · 1.3 GB", "Not open".
    func statusLine(now: Date) -> String {
        guard let app else { return "Not open" }
        var parts: [String] = []
        if let exclusion, exclusion != .ruleOff {
            parts.append(exclusion.description)
        } else if app.isHidden {
            parts.append(idleSeconds.map { "Hidden · idle \(FocusDurationFormat.short($0))" } ?? "Hidden")
        } else if let idleSeconds {
            parts.append("Idle \(FocusDurationFormat.short(idleSeconds))")
        } else {
            parts.append("Open")
        }
        if let memoryBytes { parts.append(FocusByteFormat.string(memoryBytes)) }
        if exclusion == nil, let action = nextAction, let at = nextActionAt, at > now {
            parts.append("\(action == .quit ? "quits" : "hides") in \(FocusDurationFormat.short(at.timeIntervalSince(now)))")
        }
        return parts.joined(separator: " · ")
    }
}

/// Hides and quits idle apps by rule (Quitter), quits the idlest listed apps
/// first while memory pressure is high, and logs what it did. Event driven:
/// app activations feed the idle tracker, and one timer waits for the next
/// threshold. With the feature off it holds no observer, timer or pressure
/// source.
@MainActor
final class FocusIdleAppsController: ObservableObject {
    @Published private(set) var pressure: FocusMemoryPressure = .unknown
    @Published private(set) var swapUsedBytes: UInt64?
    /// Footprints by pid, refreshed while the page shows them and before a quit.
    private(set) var memory: [pid_t: UInt64] = [:]
    private var memoryOwners: [pid_t: FocusRunningApp] = [:]

    private static func sameLaunch(_ first: FocusRunningApp, _ second: FocusRunningApp) -> Bool {
        first.pid == second.pid && first.bundleID == second.bundleID && first.launchDate == second.launchDate
    }
    /// The page's rows, as of `lookedAt`.
    @Published private(set) var shownRows: [FocusIdleRow] = []
    private(set) var lookedAt = Date.distantPast
    @Published private(set) var isActive = false

    let settings: FocusSettingsStore
    let lists: FocusListsStore
    let activity: FocusActivityStore
    private let system: FocusSystem
    private let clock: () -> Date
    private let schedules: Bool

    private(set) var tracker: FocusIdleTracker
    private var observers: [NSObjectProtocol] = []
    private var pauses: AnyCancellable?
    private var screenUse: AnyCancellable?
    private var masterSwitch: NSKeyValueObservation?
    private var evaluationTimer: Timer?
    private var manualSettleTimer: Timer?
    private var pressureSource: DispatchSourceMemoryPressure?
    /// Actions wait this long after wake or unlock, so the first minutes
    /// back belong to the person.
    static let wakeGrace: TimeInterval = 120
    private var actionsAllowedAfter: Date = .distantPast
    private var away = false

    private struct PendingQuit {
        let ticket: UUID
        var bundleID: String
        var name: String
        var launchDate: Date?
        var idleSeconds: TimeInterval?
        var memoryBytes: UInt64?
        var underPressure: Bool
        var manual: Bool
        // Nil until the normal-quit request is actually sent, not while measuring.
        var askedAt: Date?
        var reportedStillOpen = false
    }
    private var pendingQuits: [pid_t: PendingQuit] = [:]
    /// Apps asked to hide and still showing. 9.3.1: one that doesn't hide was
    /// asked again, and written into the activity, at every change of app.
    private var askedToHide: Set<pid_t> = []

    // Memory-pressure episodes: at most 5 quits, 15 s apart, then a pause.
    static let reliefInterval: TimeInterval = 15
    static let reliefLimit = 5
    static let reliefCooldown: TimeInterval = 600
    private var reliefTicket: UUID?
    private var relieving: Bool { reliefTicket != nil }
    private var reliefQuits = 0
    private var reliefDidRequest = false
    private var reliefAllowedAfter: Date = .distantPast

    var onChange: (() -> Void)?

    init(system: FocusSystem, settings: FocusSettingsStore, lists: FocusListsStore, activity: FocusActivityStore,
         clock: @escaping () -> Date = Date.init, schedules: Bool = true) {
        self.system = system
        self.settings = settings
        self.lists = lists
        self.activity = activity
        self.clock = clock
        self.schedules = schedules
        tracker = FocusIdleTracker(startedAt: clock(), frontmost: system.frontmostBundleID)
    }

    var rules: [FocusIdleRule] { lists.lists.idleRules }
    var hasRules: Bool { !rules.isEmpty }
    /// The feature is on and at least one rule can act.
    /// 7.3: the Focus module switch.
    var moduleOn = true
    /// For the line under the switch.
    var isPaused: Bool { system.isAOMPaused }
    var isResting: Bool { isActive && (away || clock() < actionsAllowedAfter) }
    var shouldRun: Bool { moduleOn && settings.settings.idleAppsEnabled && rules.contains { $0.isEnabled && $0.hidesOrQuits } }

    // MARK: Lifecycle

    /// Starts or stops observing to match the settings and rules.
    func refresh() {
        if shouldRun { activate() } else { deactivate() }
        if !settings.settings.memoryPressureEnabled { retirePressureEpisode() }
        updatePressureSource()
        if lookedAt != .distantPast { showRows() }
        onChange?()
    }

    private func activate() {
        guard !isActive else { evaluate(); return }
        isActive = true
        manualSettleTimer?.invalidate()
        manualSettleTimer = nil
        tracker = FocusIdleTracker(startedAt: clock(), frontmost: system.frontmostBundleID)
        actionsAllowedAfter = clock()
        guard schedules else { return }
        let center = NSWorkspace.shared.notificationCenter
        func observe(_ name: Notification.Name, _ handler: @escaping @MainActor (NSRunningApplication?) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { handler(app) }
            })
        }
        observe(NSWorkspace.didActivateApplicationNotification) { [weak self] app in
            self?.appActivated(bundleID: app?.bundleIdentifier, pid: app?.processIdentifier)
        }
        observe(NSWorkspace.didLaunchApplicationNotification) { [weak self] app in
            guard let id = app?.bundleIdentifier else { return }
            self?.appLaunched(bundleID: id)
        }
        observe(NSWorkspace.didTerminateApplicationNotification) { [weak self] app in
            guard let app else { return }
            self?.appTerminated(bundleID: app.bundleIdentifier, pid: app.processIdentifier)
        }
        observe(NSWorkspace.didUnhideApplicationNotification) { [weak self] _ in self?.scheduleEvaluation(after: 1) }
        // AOM or an app paused, or no longer.
        pauses = TriggerSuppression.shared.$pause.dropFirst().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleEvaluation(after: 1) }
        }
        masterSwitch = AutomationGate.observe { [weak self] in self?.scheduleEvaluation(after: 1) }
        followScreen(.shared)
        evaluate()
    }

    func followScreen(_ screen: AOMScreenUse) {
        screenUse = screen.$isInUse.sink { [weak self] inUse in
            guard let self, self.away == inUse else { return }
            if inUse { self.cameBack() } else { self.wentAway() }
        }
    }

    private func deactivate() {
        guard isActive else { return }
        isActive = false
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        pauses = nil
        screenUse = nil
        away = false
        masterSwitch = nil
        evaluationTimer?.invalidate()
        evaluationTimer = nil
        pendingQuits.removeAll()
        askedToHide.removeAll()
        reliefTicket = nil
    }

    // MARK: Events (public for tests)

    func appActivated(bundleID: String?, pid: pid_t?) {
        let now = clock()
        tracker.activated(bundleID, at: now)
        // Someone answered (or cancelled) a quit: start over for that app.
        if let pid, let pending = pendingQuits[pid], pending.askedAt == nil || pending.reportedStillOpen {
            pendingQuits[pid] = nil
        }
        if let pid { askedToHide.remove(pid) }
        scheduleEvaluation(after: 1)
    }

    func appLaunched(bundleID: String) {
        tracker.launched(bundleID, at: clock())
        scheduleEvaluation(after: 1)
    }

    func appTerminated(bundleID: String?, pid: pid_t) {
        if let bundleID { tracker.terminated(bundleID) }
        if let pending = pendingQuits.removeValue(forKey: pid), pending.askedAt != nil {
            activity.add(FocusActivity(date: clock(), kind: pending.underPressure ? .quitUnderPressure : .quit,
                                       appName: pending.name, bundleID: pending.bundleID,
                                       idleSeconds: pending.idleSeconds, memoryBytes: pending.memoryBytes))
            onChange?()
        }
        memory[pid] = nil
        memoryOwners[pid] = nil
    }

    func wentAway() {
        away = true
        reliefTicket = nil
        pendingQuits = pendingQuits.filter { $0.value.manual || $0.value.askedAt != nil }
        evaluationTimer?.invalidate()
        evaluationTimer = nil
        updatePressureSource()
    }

    func cameBack() {
        away = false
        actionsAllowedAfter = clock().addingTimeInterval(Self.wakeGrace)
        updatePressureSource()
        scheduleEvaluation(after: Self.wakeGrace + 1)
    }

    // MARK: Evaluation

    private var hasWaitedForSound = false

    func context(now: Date) -> FocusIdleContext {
        FocusIdleContext(now: now, audio: system.audioActivity(), aomPaused: system.isAOMPaused,
                         pausedApps: system.pausedApps, waitingToQuit: Set(pendingQuits.keys))
    }

    func idleSeconds(for app: FocusRunningApp, now: Date) -> TimeInterval {
        tracker.idleSeconds(for: app.bundleID, launchedAt: app.launchDate, at: now)
    }

    /// Decides for every running app with a rule, acts on what is due and
    /// waits for the next threshold.
    func evaluate() {
        guard isActive, !away else { return }
        let now = clock()
        let running = system.runningApps()
        checkPendingQuits(now: now, running: running)
        let rulesByID = Dictionary(rules.map { ($0.bundleID, $0) }, uniquingKeysWith: { first, _ in first })
        let apps = running.filter { rulesByID[$0.bundleID] != nil }
        askedToHide.formIntersection(apps.lazy.filter { !$0.isHidden }.map(\.pid))
        guard !apps.isEmpty else { evaluationTimer?.invalidate(); evaluationTimer = nil; return }
        let context = context(now: now)
        let decisions = apps.compactMap { app -> FocusIdleDecision? in
            guard let rule = rulesByID[app.bundleID] else { return nil }
            return FocusIdlePolicy.decide(app: app, rule: rule, idleSeconds: idleSeconds(for: app, now: now), context: context)
        }
        let mayAct = !away && now >= actionsAllowedAfter
        if mayAct {
            for decision in decisions {
                switch decision.action {
                case .hide?:
                    guard askedToHide.insert(decision.app.pid).inserted else { break }
                    if system.hide(pid: decision.app.pid) {
                        activity.add(FocusActivity(date: now, kind: .hid, appName: decision.app.name,
                                                   bundleID: decision.app.bundleID, idleSeconds: decision.idleSeconds))
                    } else {
                        activity.add(FocusActivity(date: now, kind: .failed, appName: decision.app.name,
                                                   bundleID: decision.app.bundleID, note: "macOS refused to hide it"))
                    }
                case .quit?:
                    quit(decision, underPressure: false)
                case nil:
                    break
                }
            }
        }
        var next = Self.nextLook(decisions, now: now, mayActFrom: mayAct ? nil : actionsAllowedAfter, hasWaitedForSound: hasWaitedForSound,
                                 isAsking: pendingQuits.values.contains { $0.askedAt != nil && !$0.reportedStillOpen })
        hasWaitedForSound = decisions.contains { $0.isDue && $0.exclusion == .audioUnknown }
        // 9.3.1: macOS tells once that memory runs low. An app that had been
        // idle for too short a time then was never quit while it went on.
        if settings.settings.memoryPressureEnabled, pressure.isHigh {
            if mayAct { relievePressure() }
            let relief = Self.nextRelief(decisions, now: now, minimumIdle: minimumIdle,
                                         allowedAfter: max(reliefAllowedAfter, actionsAllowedAfter))
            next = [next, relief].compactMap { $0 }.min()
        }
        if let next { scheduleEvaluation(at: next) } else { evaluationTimer?.invalidate(); evaluationTimer = nil }
        onChange?()
    }

    /// Pure: when to look again: at the earliest threshold, after a minute
    /// while a sound, a recording or the front holds something due back, at the
    /// end of the wake grace, and while an app was just asked to quit
    /// (`isAsking`). 9.2 (re-review 11-22): an app that stays open to ask about
    /// saving, and a pause, had every listed app looked at each 30 or 60 seconds.
    static func nextLook(_ decisions: [FocusIdleDecision], now: Date, mayActFrom: Date?, hasWaitedForSound: Bool = false, isAsking: Bool) -> Date? {
        var looks = decisions.compactMap(\.nextThreshold)
        if decisions.contains(where: { $0.isDue && $0.exclusion?.endsUntold == true }) { looks.append(now.addingTimeInterval(60)) }
        // The answer about the sound is there in a moment; one that isn't, in a minute.
        if !hasWaitedForSound, decisions.contains(where: { $0.isDue && $0.exclusion == .audioUnknown }) { looks.append(now.addingTimeInterval(3)) }
        if let mayActFrom, decisions.contains(where: \.isDue) { looks.append(max(mayActFrom, now).addingTimeInterval(1)) }
        if isAsking { looks.append(now.addingTimeInterval(30)) }
        return looks.min()
    }

    /// Pure: while memory is low, when the next app that may quit for it has
    /// been idle for long enough, or the pause after five quits is over.
    static func nextRelief(_ decisions: [FocusIdleDecision], now: Date, minimumIdle: TimeInterval, allowedAfter: Date) -> Date? {
        decisions.filter { $0.rule.quitsUnderMemoryPressure && $0.exclusion == nil }
            .map { max(now.addingTimeInterval(minimumIdle - $0.idleSeconds), allowedAfter).addingTimeInterval(1) }
            .filter { $0 > now.addingTimeInterval(1) }.min()
    }

    private var minimumIdle: TimeInterval { TimeInterval(settings.settings.memoryPressureMinimumIdleMinutes) * 60 }

    private func scheduleEvaluation(after seconds: TimeInterval) {
        scheduleEvaluation(at: clock().addingTimeInterval(seconds))
    }

    private func scheduleEvaluation(at date: Date) {
        guard isActive, schedules, !away else { return }
        if let existing = evaluationTimer, existing.isValid, existing.fireDate <= date { return }
        evaluationTimer?.invalidate()
        let timer = Timer(fire: max(date, Date().addingTimeInterval(0.5)), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.evaluationTimer = nil
                self?.evaluate()
            }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        evaluationTimer = timer
    }

    // MARK: Quitting

    /// Measures the app (for "freed"), checks again that nothing protects
    /// it, then asks it to quit the normal way. `manual` (Quit Idle Apps
    /// Now) is not held back by AOM's global pause.
    private func quit(_ decision: FocusIdleDecision, underPressure: Bool, manual: Bool = false,
                      completion: (() -> Void)? = nil) {
        let pid = decision.app.pid
        guard pendingQuits[pid] == nil else { completion?(); return }
        // Reserve it so a second evaluation does not ask twice while measuring.
        let ticket = UUID()
        let episode = reliefTicket
        pendingQuits[pid] = PendingQuit(ticket: ticket, bundleID: decision.app.bundleID, name: decision.app.name,
                                        launchDate: decision.app.launchDate,
                                        // 9.3.1: with the rules off nothing follows who is in front,
                                        // and an app used a minute ago was idle since AOM started.
                                        idleSeconds: isActive ? decision.idleSeconds : nil, memoryBytes: nil,
                                        underPressure: underPressure, manual: manual, askedAt: nil)
        system.appFootprints(for: [pid]) { [weak self] totals in
            guard let self else { return }
            // An older footprint reply must not complete or clear a replacement
            // quit for the same PID (disable/enable, app use, or process reuse).
            guard self.pendingQuits[pid]?.ticket == ticket else { completion?(); return }
            let now = self.clock()
            // 9.6.2: the rules may have been turned off or changed, and the app
            // used, while it was measured.
            guard (!underPressure || (episode != nil && self.reliefTicket == episode)),
                  self.rules.contains(decision.rule),
                  (manual ? decision.rule.mayQuit : self.stillDue(decision, underPressure: underPressure, now: now)) else {
                self.pendingQuits[pid] = nil
                // A cancelled action may have occupied the only pending slot
                // in the previous evaluation. Recompute when its turn returns.
                self.scheduleEvaluation(after: 1)
                completion?()
                return
            }
            var context = self.context(now: now)
            context.waitingToQuit.remove(pid)
            // 7.60 (line audit W16): the same launch of the same app, not
            // whatever holds that process number after the measurement.
            guard let current = self.system.runningApps().first(where: { $0.pid == pid }),
                  current.bundleID == decision.app.bundleID, current.launchDate == decision.app.launchDate,
                  FocusIdlePolicy.exclusion(for: current, rule: decision.rule, context: context,
                                            ignoresGlobalPause: manual) == nil else {
                self.pendingQuits[pid] = nil
                self.scheduleEvaluation(after: 1)
                completion?()
                return
            }
            if let bytes = totals[pid] {
                self.memory[pid] = bytes
                self.memoryOwners[pid] = current
            }
            self.pendingQuits[pid]?.memoryBytes = totals[pid]
            self.pendingQuits[pid]?.askedAt = now
            if !self.system.terminate(pid: pid) {
                self.pendingQuits[pid] = nil
                self.activity.add(FocusActivity(date: now, kind: .failed, appName: decision.app.name,
                                                bundleID: decision.app.bundleID, note: "macOS refused to quit it"))
            } else if underPressure {
                self.reliefDidRequest = true
            }
            // Start the follow-up clock when the quit is sent, not when a
            // potentially slow memory measurement starts.
            if self.pendingQuits[pid]?.askedAt != nil {
                if self.isActive { self.scheduleEvaluation(after: 30) } else { self.followQuits() }
            }
            self.onChange?()
            completion?()
        }
    }

    private func stillDue(_ decision: FocusIdleDecision, underPressure: Bool, now: Date) -> Bool {
        guard isActive, !away, now >= actionsAllowedAfter, pendingQuits[decision.app.pid] != nil,
              rules.contains(decision.rule) else { return false }
        if underPressure {
            return pressure.isHigh && settings.settings.memoryPressureEnabled
                && idleSeconds(for: decision.app, now: now) >= minimumIdle
        }
        guard let minutes = decision.rule.quitAfterMinutes else { return false }
        return idleSeconds(for: decision.app, now: now) >= TimeInterval(minutes * 60)
    }

    /// An app asked to quit a minute ago and still open is probably asking
    /// to save: say so once and leave it until someone uses it.
    private func checkPendingQuits(now: Date, running: [FocusRunningApp]? = nil) {
        guard !pendingQuits.isEmpty else { return }
        let apps = Dictionary((running ?? system.runningApps()).map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        for (pid, pending) in pendingQuits {
            let app = apps[pid]
            if app?.bundleID != pending.bundleID || app?.launchDate != pending.launchDate {
                // The process may already have been replaced. Don't reset the
                // replacement's idle clock or treat a measurement as a quit.
                if app == nil { appTerminated(bundleID: pending.bundleID, pid: pid) }
                else {
                    pendingQuits[pid] = nil
                    memory[pid] = nil
                    memoryOwners[pid] = nil
                }
            } else if let askedAt = pending.askedAt, !pending.reportedStillOpen, now.timeIntervalSince(askedAt) >= 60 {
                pendingQuits[pid]?.reportedStillOpen = true
                activity.add(FocusActivity(date: now, kind: .quitDeclined, appName: pending.name, bundleID: pending.bundleID,
                                           note: "It may be asking to save changes"))
            }
        }
    }

    /// Quit Idle Apps Now: the candidates, idlest first (for the confirmation).
    func quitNowCandidates() -> [FocusIdleDecision] {
        let now = clock()
        var context = context(now: now)
        context.waitingToQuit = Set(pendingQuits.keys)
        return FocusIdlePolicy.quitNowCandidates(apps: system.runningApps(), rules: rules,
                                                 idle: { self.idleSeconds(for: $0, now: now) }, context: context)
    }

    func quit(_ decisions: [FocusIdleDecision]) {
        for decision in decisions { quit(decision, underPressure: false, manual: true) }
    }

    /// 9.3.1: with the rules off nothing told that an app asked by hand had
    /// quit, or hadn't: its memory was missing from Freed Today, and one that
    /// had stayed open to save could not be asked again until AOM started anew.
    private func followQuits(after delay: TimeInterval = 5) {
        guard schedules, !isActive, pendingQuits.values.contains(where: { $0.askedAt != nil }) else { return }
        let date = clock().addingTimeInterval(delay)
        if let timer = manualSettleTimer, timer.isValid, timer.fireDate <= date { return }
        manualSettleTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.manualSettleTimer = nil
                self?.settleQuits()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        manualSettleTimer = timer
    }

    /// What became of the apps asked to quit while the rules are off. One that
    /// still runs after a minute is free to be asked again.
    func settleQuits() {
        guard !isActive else { return }
        let now = clock()
        checkPendingQuits(now: now)
        pendingQuits = pendingQuits.filter { !$0.value.reportedStillOpen }
        // Batch quit requests share one timer, including measurements that
        // complete after the first request. Don't poll while only measuring.
        if let oldest = pendingQuits.values.compactMap(\.askedAt).min() {
            followQuits(after: max(1, min(30, oldest.addingTimeInterval(60).timeIntervalSince(now))))
        }
    }

    // MARK: Memory pressure

    private func updatePressureSource() {
        let wanted = schedules && isActive && !away && settings.settings.memoryPressureEnabled
        if wanted, pressureSource == nil {
            let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
            source.setEventHandler { [weak self, weak source] in
                guard let event = source?.data else { return }
                MainActor.assumeIsolated { self?.pressureChanged(FocusMemoryPressure(event)) }
            }
            source.activate()
            pressureSource = source
            pressureChanged(system.memoryPressure())
        } else if !wanted, let source = pressureSource {
            source.cancel()
            pressureSource = nil
            reliefTicket = nil
        }
    }

    private func show(_ level: FocusMemoryPressure) {
        if level != pressure { pressure = level }
        let swap = FocusSystemProbes.swapUsedBytes()
        if swap != swapUsedBytes { swapUsedBytes = swap }
    }

    func pressureChanged(_ level: FocusMemoryPressure) {
        show(level)
        onChange?()
        if level.isHigh { relievePressure() }
        else if level == .normal { retirePressureEpisode() }
    }

    /// Pressure returned to normal (or was disabled). A later warning is a
    /// different episode even when an old footprint reply is still in flight.
    /// Already requested quits still need to be observed and reported.
    private func retirePressureEpisode() {
        if relieving, reliefDidRequest {
            reliefAllowedAfter = max(reliefAllowedAfter, clock().addingTimeInterval(Self.reliefCooldown))
        }
        reliefTicket = nil
        pendingQuits = pendingQuits.filter { !$0.value.underPressure || $0.value.askedAt != nil }
    }

    /// Quits the idlest listed app, waits for memory to come back, looks
    /// again, and stops when pressure is normal, after five apps, or when no
    /// app qualifies.
    func relievePressure() {
        let now = clock()
        guard isActive, settings.settings.memoryPressureEnabled, !relieving, now >= reliefAllowedAfter,
              !away, now >= actionsAllowedAfter else { return }
        let ticket = UUID()
        reliefTicket = ticket
        reliefQuits = 0
        reliefDidRequest = false
        reliefStep(ticket)
    }

    private func reliefStep(_ ticket: UUID) {
        guard reliefTicket == ticket else { return }
        let now = clock()
        // 9.3.1: the Mac may have slept since the last one; the first minutes
        // back belong to the person here too.
        guard isActive, settings.settings.memoryPressureEnabled, pressure.isHigh, reliefQuits < Self.reliefLimit,
              !away, now >= actionsAllowedAfter else { finishRelief(); return }
        let apps = system.runningApps()
        var context = context(now: now)
        context.waitingToQuit = Set(pendingQuits.keys)
        let byPID = Dictionary(apps.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let footprints = memory.filter { pid, _ in
            guard let current = byPID[pid], let owner = memoryOwners[pid] else { return false }
            return Self.sameLaunch(current, owner)
        }
        let candidates = FocusIdlePolicy.pressureCandidates(apps: apps, rules: rules, idle: { self.idleSeconds(for: $0, now: now) },
                                                            footprints: footprints, minimumIdle: minimumIdle, context: context)
        guard let first = candidates.first else { finishRelief(); return }
        reliefQuits += 1
        quit(first, underPressure: true) { [weak self] in
            guard let self, self.reliefTicket == ticket else { return }
            // Memory comes back over a few seconds; tests drive this inline.
            let next = { [weak self] in
                guard let self, self.reliefTicket == ticket, !self.away else { return }
                self.pressure = self.system.memoryPressure()
                self.reliefStep(ticket)
            }
            if self.schedules {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.reliefInterval) { MainActor.assumeIsolated { next() } }
            } else {
                next()
            }
        }
    }

    private func finishRelief() {
        guard relieving else { return }
        reliefTicket = nil
        guard reliefQuits > 0 else { return }
        reliefAllowedAfter = clock().addingTimeInterval(Self.reliefCooldown)
        if pressure.isHigh { scheduleEvaluation(at: reliefAllowedAfter.addingTimeInterval(1)) }
    }

    // MARK: Page

    /// Reads everything the page shows: every 10 seconds while it is in
    /// front. 9.2 (re-review 11-27): three loops did, the listed apps and every
    /// sound on the Mac each five seconds.
    func lookForPage() {
        show(system.memoryPressure())
        showRows()
        if hasRules { refreshMemory() }
    }

    private func showRows() {
        lookedAt = clock()
        let rows = hasRules ? rows(now: lookedAt) : []
        if rows != shownRows { shownRows = rows }
    }

    /// The rules with their live state. Reads audio state once.
    func rows(now: Date) -> [FocusIdleRow] {
        let apps = system.runningApps()
        let context = context(now: now)
        return rules.map { rule in
            guard let app = apps.first(where: { $0.bundleID == rule.bundleID }) else {
                return FocusIdleRow(rule: rule)
            }
            let bytes = memoryOwners[app.pid].flatMap { Self.sameLaunch($0, app) ? memory[app.pid] : nil }
            var row = FocusIdleRow(rule: rule, app: app, memoryBytes: bytes)
            row.exclusion = FocusIdlePolicy.exclusion(for: app, rule: rule, context: context)
            guard isActive else { return row }
            let idle = idleSeconds(for: app, now: now)
            row.idleSeconds = idle
            let idleSince = now.addingTimeInterval(-idle)
            let hideAt = app.isHidden ? nil : rule.hideAfterMinutes.map { idleSince.addingTimeInterval(TimeInterval($0) * 60) }
            let quitAt = rule.quitAfterMinutes.map { idleSince.addingTimeInterval(TimeInterval($0) * 60) }
            let upcoming = [(FocusIdleAction.hide, hideAt), (.quit, quitAt)]
                .compactMap { action, date in date.map { (action, $0) } }
                .filter { $0.1 > now }
                .min { $0.1 < $1.1 }
            row.nextAction = upcoming?.0
            row.nextActionAt = upcoming?.1
            return row
        }
    }

    /// Measures the listed apps that run.
    private var measuringPage = false

    private func refreshMemory() {
        guard !measuringPage else { return }
        let wanted = Set(rules.map(\.bundleID))
        let apps = system.runningApps().filter { wanted.contains($0.bundleID) }
        let measured = Dictionary(apps.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let pids = Array(measured.keys)
        measuringPage = true
        system.appFootprints(for: pids) { [weak self] totals in
            guard let self else { return }
            self.measuringPage = false
            let wanted = Set(self.rules.map(\.bundleID))
            let live = self.system.runningApps().filter { wanted.contains($0.bundleID) }
            let valid = Set(live.compactMap { app -> pid_t? in
                guard let before = measured[app.pid], Self.sameLaunch(before, app) else { return nil }
                return app.pid
            })
            let liveByPID = Dictionary(live.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
            var owners = self.memoryOwners.filter { pid, owner in
                liveByPID[pid].map { Self.sameLaunch(owner, $0) } ?? false
            }
            var updated = self.memory.filter { owners[$0.key] != nil }
            for (pid, bytes) in totals where valid.contains(pid) {
                updated[pid] = bytes
                owners[pid] = liveByPID[pid]
            }
            guard updated != self.memory || owners != self.memoryOwners else { return }
            self.memory = updated
            self.memoryOwners = owners
            self.showRows()
        }
    }
}
