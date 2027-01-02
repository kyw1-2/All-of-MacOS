import AOMCore
import AppKit

/// What the scheduled automations did last. 9.2: it outlives a registration.
/// All of them are registered again when one is edited, letter by letter, and
/// when AOM is turned off and on; what was forgotten each time ran a 09:00
/// automation again for every letter typed at 09:00, and an automation for
/// every 30 minutes counted them from the start.
struct ScheduleMemory {
    /// The day and minute a daily or weekly automation last ran, so a tick
    /// inside the same minute does not repeat it while the next day still
    /// does. The time of day alone would suppress every later day.
    private var ranAt: [UUID: Int] = [:]
    private var counts: [UUID: (minutes: Int, since: Date)] = [:]
    private var activeIntervals = Set<UUID>()

    /// The automations registered now that run every so many minutes. One that
    /// is new, changed, or was due while AOM was off counts from now.
    mutating func adopt(_ intervals: [UUID: Int], now: Date) {
        for (id, minutes) in intervals {
            if let count = counts[id], count.minutes == minutes, now >= count.since,
               activeIntervals.contains(id) || now.timeIntervalSince(count.since) < (Double(minutes) + 1) * 60 { continue }
            counts[id] = (minutes, now)
        }
        activeIntervals = Set(intervals.keys)
        counts = counts.filter { intervals[$0.key] != nil || now.timeIntervalSince($0.value.since) < 86_400 }
    }

    /// Whether one is due in the minute `stamp`; it is only once.
    mutating func runs(_ id: UUID, at stamp: Int) -> Bool {
        guard ranAt[id] != stamp else { return false }
        ranAt[id] = stamp
        return true
    }

    mutating func runs(_ id: UUID, every minutes: Int, now: Date) -> Bool {
        guard minutes > 0 else { return false }
        guard let count = counts[id], now >= count.since else { counts[id] = (minutes, now); return false }
        guard now.timeIntervalSince(count.since) >= Double(minutes) * 60 else { return false }
        counts[id] = (minutes, now)
        return true
    }

    /// 9.5: since when the time of one that runs late is watched: when it was
    /// made or changed, or last ran. Kept on disk, for the time AOM isn't open.
    struct Seen: Codable, Equatable {
        var time: String
        var since: Date
        /// The local day already accounted for, even after a zone change or relaunch.
        var scheduledDay: Int?
    }
    var seen: [UUID: Seen] = [:]

    /// The automations registered now that run late. A new or changed one
    /// counts from now, so one for 09:00 that is made at 10:00 missed nothing.
    mutating func follow(late: [UUID: SystemTriggerKind], now: Date) {
        seen = seen.filter { late[$0.key] != nil }
        for (id, kind) in late {
            let time = Self.time(kind)
            if seen[id]?.time != time || seen[id].map({ $0.since > now }) == true { seen[id] = Seen(time: time, since: now) }
        }
    }

    mutating func ran(_ id: UUID, now: Date, day: Int? = nil) {
        seen[id]?.since = now
        seen[id]?.scheduledDay = day
    }

    /// The time that passed unseen before this minute. It is told of once,
    /// however many there were.
    mutating func missed(_ id: UUID, _ kind: SystemTriggerKind, now: Date, calendar: Calendar = .current) -> Date? {
        guard let previous = seen[id], var due = next(id, kind, after: previous.since, calendar: calendar),
              let minute = calendar.dateInterval(of: .minute, for: now)?.start, due < minute else { return nil }
        // Moving west can make the same local 09:00 appear after the absolute
        // checkpoint. Skip that occurrence, not a later day slept through.
        if let day = previous.scheduledDay, day == calendar.ordinality(of: .day, in: .era, for: due) {
            guard let end = calendar.dateInterval(of: .day, for: due)?.end,
                  let following = next(id, kind, after: end.addingTimeInterval(-1), calendar: calendar),
                  following < minute else { return nil }
            due = following
        }
        ran(id, now: now, day: calendar.ordinality(of: .day, in: .era, for: due))
        return due
    }

    private static func time(_ kind: SystemTriggerKind) -> String {
        switch kind {
        case .daily(let hour, let minute): return "\(hour):\(minute)"
        case .weekly(let days, let hour, let minute): return days.sorted().map(String.init).joined(separator: ",") + " \(hour):\(minute)"
        default: return ""
        }
    }

    /// When an automation is due next, nil for one that isn't about the time.
    func next(_ id: UUID, _ kind: SystemTriggerKind, after now: Date, calendar: Calendar = .current) -> Date? {
        func time(_ hour: Int, _ minute: Int, on weekday: Int? = nil, after date: Date) -> Date? {
            guard (0...23).contains(hour), (0...59).contains(minute), weekday.map({ (1...7).contains($0) }) ?? true else { return nil }
            return calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday),
                                     matchingPolicy: .nextTime)
        }
        switch kind {
        case .daily(let hour, let minute): return time(hour, minute, after: now)
        case .weekly(let days, let hour, let minute): return days.compactMap { time(hour, minute, on: $0, after: now) }.min()
        case .everyMinutes(let minutes): return counted(id, minutes, after: now)
        case .everyMinutesInWindow(let minutes, let window):
            guard let due = counted(id, minutes, after: now) else { return nil }
            if window.contains(due, calendar: calendar) { return due }
            // When the window opens after that, at the latest a week on.
            var date = due
            if let first = window.firstDate.map({ calendar.startOfDay(for: $0) }), first > due {
                if window.contains(first, calendar: calendar) { return first }
                date = first
            }
            for _ in 0..<8 {
                guard let opening = time(window.startMinute / 60, window.startMinute % 60, after: date) else { return nil }
                if window.contains(opening, calendar: calendar) { return opening }
                date = opening
            }
            return nil
        default: return nil
        }
    }

    private func counted(_ id: UUID, _ minutes: Int, after now: Date) -> Date? {
        guard minutes > 0 else { return nil }
        let since = min(counts[id]?.since ?? now, now)
        let due = since.addingTimeInterval(Double(minutes) * 60)
        guard due <= Date.distantFuture else { return nil }
        return max(now, due)
    }
}

extension SystemTriggerKind {
    /// 9.5: at a time of day, which can be missed. One that runs every so many
    /// minutes goes on after waking anyway.
    var isAtATime: Bool {
        switch self {
        case .daily, .weekly: return true
        default: return false
        }
    }
}

/// Whether the Mac went from the power adapter to its battery, or back. 9.3.1:
/// macOS sends the same notice for every percent and each new estimate of the
/// time left, and "Switched to battery" and "Power connected" ran again for
/// all of them, for as long as the Mac was charging or on its battery.
struct PowerSourceTurns {
    private var onAC: Bool?
    init(onAC: Bool? = nil) { self.onAC = onAC }

    mutating func turned(onAC now: Bool) -> Bool {
        defer { onAC = now }
        return onAC != nil && now != onAC
    }
}

/// Fires triggers that have no physical input: scheduled times and system
/// events. This is the AOM counterpart of BTT's Other Triggers section, which
/// covers everything that is not a trackpad, keyboard, or mouse gesture.
///
/// The monitor owns one timer, for the next time anything is due, plus a set
/// of notification observers, and only
/// installs the ones its registered triggers actually need. A preset with no
/// scheduled triggers therefore costs nothing.
final class SystemTriggerMonitor {

    private struct Entry: Equatable {
        let id: UUID
        let kind: SystemTriggerKind
        let actions: [TriggerAction]
        let appBundleID: String?
        let activationGroupID: UUID?
        /// 9.5: a missed time is made up for.
        let runsLate: Bool
        /// Set when this entry drives a continuous value instead of firing.
        var valueBinding: ContinuousValueBinding? = nil
    }

    /// A missed time belongs to the rule which was registered when it was noticed.
    /// Re-registering unchanged inputs is common; a change or a removal must cancel
    /// the old delivery even if that same rule is put back a moment later.
    private struct LateRun {
        let token = UUID()
        let entry: Entry
        let group: ActivationGroup?
    }
    private var lateRuns: [UUID: LateRun] = [:]
    private var entries: [Entry] = []
    private var activationGroups: [ActivationGroup] = []
    /// Receives MIDI and Force Touch values of value-bound entries. Tests
    /// replace it with an engine whose sink only records.
    var continuousEngine: ContinuousValueEngine = .shared
    private var pressureStages = PressureStageTracker()

    // BTT §2.6 additions. The provider supplies raw OS signals; tests pass a
    // fake so no real sleep / USB / Bluetooth / Wi-Fi is ever involved.
    private let provider: SystemSignalProvider
    private let screenFrames: () -> [CGRect]
    private let clock: () -> TimeInterval
    private let execute: (UUID, [TriggerAction]) -> Void
    private let scheduler: (TimeInterval, @escaping () -> Void) -> Void
    private var tracker = SystemTransitionTracker()
    private var hover = ScreenHoverRecognizer(zones: [])
    /// The dwell a wake is planned for already.
    private var hoverWake: TimeInterval?

    static let seenKey = "AOMScheduleSeen"
    /// After waking or opening AOM: the network and the screens are back then.
    static let lateDelay: TimeInterval = 5
    private let defaults: UserDefaults
    private var hasReadSeen = false
    private var savedSeen: [UUID: ScheduleMemory.Seen] = [:]

    init(provider: SystemSignalProvider = LiveSystemSignalProvider(),
         defaults: UserDefaults = .standard,
         screenFrames: @escaping () -> [CGRect] = { AOMScreenCoords.screenFrames },
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         execute: @escaping (UUID, [TriggerAction]) -> Void = { ActionExecutor.fire(triggerID: $0, fallbackActions: $1) },
         scheduler: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) }) {
        self.provider = provider; self.defaults = defaults; self.screenFrames = screenFrames
        self.clock = clock; self.execute = execute; self.scheduler = scheduler
    }

    private var timer: Timer?
    private var schedule = ScheduleMemory()
    private var clockObservers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    /// Tracks which apps were running so launches and quits can be told apart.
    private var runningBundleIDs: Set<String> = []

    deinit { unregisterAll() }

    // MARK: - Registration

    func registerTriggers(_ triggers: [Trigger], groups: [ActivationGroup] = []) {
        stopSources()
        activationGroups = groups
        entries = triggers.compactMap { trigger in
            guard trigger.isEnabled, case .systemEvent(let kind) = trigger.input,
                  TriggerValidation.problem(for: trigger) == nil else { return nil }
            return Entry(id: trigger.id, kind: kind,
                         actions: trigger.actions,
                         appBundleID: trigger.appBundleID,
                         activationGroupID: trigger.activationGroupID,
                         runsLate: trigger.runsWhenMissed && kind.isAtATime,
                         valueBinding: trigger.valueBinding)
        }
        if !lateRuns.isEmpty {
            let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            lateRuns = lateRuns.filter { id, run in
                byID[id] == run.entry && group(for: run.entry) == run.group
            }
        }
        // Before the first tick, which would count from itself otherwise.
        schedule.adopt(Dictionary(entries.compactMap { entry -> (UUID, Int)? in
            switch entry.kind {
            case .everyMinutes(let interval), .everyMinutesInWindow(let interval, _): return (entry.id, interval)
            default: return nil
            }
        }, uniquingKeysWith: { first, _ in first }), now: Date())
        if !hasReadSeen {
            hasReadSeen = true
            schedule.seen = StoredPreference.read([UUID: ScheduleMemory.Seen].self, key: Self.seenKey, in: defaults) ?? [:]
            savedSeen = schedule.seen
        }
        schedule.follow(late: Dictionary(entries.filter(\.runsLate).map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first }), now: Date())
        saveSeen()
        followSchedule()
        guard !entries.isEmpty else { return }

        runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        installObserversIfNeeded()
        installSignalSources()
    }

    private func installSignalSources() {
        let kinds = entries.map(\.kind)
        watchesCharge = kinds.contains { kind in
            switch kind { case .batteryAbove, .batteryBelow: return true; default: return false }
        }
        let needs = SignalSource.needs(for: kinds)
        tracker.reset()
        pressureStages = PressureStageTracker()
        hover = ScreenHoverRecognizer(zones: Set(kinds.compactMap(Self.hoverZone)))
        for case .variableChanged(let name) in kinds where !name.isEmpty {
            tracker.seedVariable(name, value: WorkflowVariables.value(name))
        }
        guard !needs.isEmpty else { return }
        provider.start(needs) { [weak self] signal in self?.handle(signal) }
    }

    private static func hoverZone(_ kind: SystemTriggerKind) -> ScreenHoverRecognizer.Zone? {
        switch kind {
        case .screenCornerHover(let corner, let dwell): return .corner(corner, dwellMs: max(0, dwell))
        case .screenEdgeHover(let edge, let dwell, let distance): return .edge(edge, dwellMs: max(0, dwell), minDistance: distance)
        default: return nil
        }
    }

    /// Entry point for every OS-derived signal. Stateful kinds are reduced to
    /// transitions here, then matched against the registered triggers.
    func handle(_ signal: SystemSignal) {
        switch signal {
        case .battery(let percent, let onAC):
            if let onAC, powerTurns.turned(onAC: onAC) {
                fireMatching {
                    if case .powerSourceChanged(let wantsAC) = $0 { return wantsAC == onAC }
                    return false
                }
            }
            guard watchesCharge, let percent else { return }
            let ids = tracker.batteryTransitions(percent: percent, entries: entries.map { ($0.id, $0.kind) })
            for entry in entries where ids.contains(entry.id) { fire(entry, reason: entry.kind.displayName) }
        case .wifi(let ssid):
            for transition in tracker.wifiTransitions(ssid) {
                switch transition {
                case .connected(let name):
                    fireMatching { if case .wifiConnected(let f) = $0 { return SystemSignalMatcher.networkMatches(f, name) }; return false }
                case .disconnected(let name):
                    fireMatching { if case .wifiDisconnected(let f) = $0 { return SystemSignalMatcher.networkMatches(f, name) }; return false }
                }
            }
        case .variable(let name, let value):
            let seed = WorkflowVariables.value(name) == value ? nil : WorkflowVariables.value(name)
            guard tracker.variableChanged(name: name, value: value, seed: seed) else { return }
            fireMatching { if case .variableChanged(let wanted) = $0 { return wanted.isEmpty || wanted == name }; return false }
        case .pointer(let point):
            hover.move(to: point, screens: screenFrames(), now: clock())
            pollHover()
        case .midi(let device, let status, let channel, let number, let value):
            if let type = MIDIMessageType(rawValue: status), type.isContinuous {
                for entry in entries where entry.valueBinding != nil &&
                    SystemSignalMatcher.midiMatches(entry.kind, device: device, status: status, channel: channel,
                                                    number: number, value: value, checkValue: false) {
                    driveValue(entry, input: type.normalized(value))
                }
            }
            fireMatching { SystemSignalMatcher.matches($0, signal) }
        case .forceTouch(let stage, let pressure):
            for entered in pressureStages.feed(stage: stage, pressure: pressure) {
                fireMatching { if case .forceTouchStage(let wanted) = $0 { return wanted == entered }; return false }
            }
            // A bound stage follows the pressure while it is held.
            for entry in entries where entry.valueBinding != nil {
                guard case .forceTouchStage(let wanted) = entry.kind else { continue }
                if pressureStages.isHeld(wanted) { driveValue(entry, input: pressureStages.progress(from: wanted)) }
                else { continuousEngine.release(entry.id) }
            }
        default:
            fireMatching { SystemSignalMatcher.matches($0, signal) }
        }
    }

    /// Fires dwell-complete zones and schedules a wake for the next pending one.
    func pollHover() {
        for zone in hover.poll(now: clock()) {
            fireMatching { Self.hoverZone($0) == zone }
        }
        // 9.2 (re-review 08-14): one wake for each dwell. The pointer moving
        // on inside the corner planned another one each time.
        guard hover.nextDeadline != hoverWake else { return }
        hoverWake = hover.nextDeadline
        guard let deadline = hoverWake else { return }
        scheduler(max(0, deadline - clock()) + 0.005) { [weak self] in
            guard let self, self.hoverWake == deadline else { return }
            self.hoverWake = nil
            self.pollHover()
        }
    }

    func unregisterAll() {
        lateRuns.removeAll()
        stopSources()
        schedule.adopt([:], now: Date())
        followSchedule()
    }

    /// Everything but the clock, which goes on while automations are edited.
    private func stopSources() {
        provider.stop()
        hoverWake = nil; hover.reset(); tracker.reset()
        powerTurns = PowerSourceTurns()
        observers.forEach { NotificationCenter.default.removeObserver($0); DistributedNotificationCenter.default().removeObserver($0) }
        observers.removeAll()
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        entries.removeAll()
    }

    // MARK: - Scheduled triggers

    private var needsTimer: Bool {
        entries.contains {
            switch $0.kind {
            case .daily, .weekly, .everyMinutes, .everyMinutesInWindow: return true
            default: return false
            }
        }
    }

    /// Follows the clock while an automation needs it. The minute AOM starts
    /// in counts, and so does a time that has come while the automations were
    /// registered again.
    private func followSchedule() {
        guard needsTimer else {
            timer?.invalidate(); timer = nil
            clockObservers.forEach { $0.center.removeObserver($0.token) }
            clockObservers.removeAll()
            return
        }
        if clockObservers.isEmpty {
            // A timer stands still while the Mac sleeps, and doesn't know of
            // another time or time zone.
            for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
                                   (.default, .NSSystemClockDidChange), (.default, .NSSystemTimeZoneDidChange)] {
                clockObservers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.lookAtClock()
                }))
            }
        }
        // A newly registered rule may be due in the current minute even if
        // another rule already has a timer for later.
        lookAtClock()
    }

    private func lookAtClock() {
        let now = Date()
        tick(now: now)
        planNextLook(now: now)
    }

    /// 9.2 (re-review 08-18): one timer, for the next time anything is due. It
    /// looked at the clock every 20 seconds, 4,320 times a day for one
    /// automation at 09:00.
    private func planNextLook(now: Date = Date()) {
        timer?.invalidate(); timer = nil
        guard let next = entries.compactMap({ schedule.next($0.id, $0.kind, after: now) }).min() else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in self?.lookAtClock() }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Evaluates the clock against every scheduled entry.
    func tick(now: Date = Date(), calendar: Calendar = .current) {
        let components = calendar.dateComponents([.hour, .minute, .weekday, .year, .day], from: now)
        guard let hour = components.hour, let minute = components.minute,
              let weekday = components.weekday else { return }
        let start = calendar.dateInterval(of: .minute, for: now)?.start ?? now
        let before = start.addingTimeInterval(-1)
        let jumpedForward = calendar.timeZone.secondsFromGMT(for: start) > calendar.timeZone.secondsFromGMT(for: before)
        // A day-scoped stamp so "09:00" on one day is distinct from "09:00" on
        // the next, while still collapsing repeat ticks within one minute.
        let dayStamp = calendar.ordinality(of: .day, in: .era, for: now) ?? 0

        for entry in entries {
            switch entry.kind {
            case .daily(let h, let m), .weekly(_, let h, let m):
                let weekly: Bool
                if case .weekly(let days, _, _) = entry.kind {
                    guard days.contains(weekday) else { makeUp(entry, now: now, calendar: calendar); continue }
                    weekly = true
                } else { weekly = false }
                // The timer uses .nextTime for a nonexistent spring-forward
                // minute. Accept exactly that same minute when the timer fires.
                guard (h == hour && m == minute) || (jumpedForward && schedule.next(entry.id, entry.kind, after: before, calendar: calendar) == start) else {
                    makeUp(entry, now: now, calendar: calendar); continue
                }
                guard schedule.seen[entry.id]?.scheduledDay != dayStamp,
                      schedule.runs(entry.id, at: dayStamp * 1440 + h * 60 + m) else { continue }
                lateRuns.removeValue(forKey: entry.id)
                schedule.ran(entry.id, now: now, day: dayStamp)
                fire(entry, reason: weekly ? "weekly" : "daily \(String(format: "%02d:%02d", h, m))")

            case .everyMinutes(let interval), .everyMinutesInWindow(let interval, _):
                if case .everyMinutesInWindow(_, let window) = entry.kind, !window.contains(now, calendar: calendar) { continue }
                guard schedule.runs(entry.id, every: interval, now: now) else { continue }
                fire(entry, reason: "every \(interval)m")

            default:
                continue
            }
        }
        saveSeen()
    }

    /// 9.5: runs an automation whose time passed while nobody looked.
    private func makeUp(_ entry: Entry, now: Date, calendar: Calendar) {
        guard entry.runsLate, let due = schedule.missed(entry.id, entry.kind, now: now, calendar: calendar) else { return }
        let run = LateRun(entry: entry, group: group(for: entry))
        lateRuns[entry.id] = run
        scheduler(Self.lateDelay) { [weak self] in
            guard let self, self.lateRuns[entry.id]?.token == run.token else { return }
            self.lateRuns.removeValue(forKey: entry.id)
            self.fire(entry, reason: "late, it was due \(due.aomStamp)")
        }
    }

    private func group(for entry: Entry) -> ActivationGroup? {
        entry.activationGroupID.flatMap { id in activationGroups.first { $0.id == id }?.unnamed }
    }

    private func saveSeen() {
        guard schedule.seen != savedSeen else { return }
        savedSeen = schedule.seen
        if savedSeen.isEmpty { defaults.removeObject(forKey: Self.seenKey) }
        else if let data = try? JSONEncoder().encode(savedSeen) { defaults.set(data, forKey: Self.seenKey) }
    }

    // MARK: - Event triggers

    private func installObserversIfNeeded() {
        let needsDisplay = entries.contains { if case .displayChanged = $0.kind { return true }; return false }
        if needsDisplay {
            observers.append(NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                self?.fireMatching { if case .displayChanged = $0 { return true }; return false }
            })
        }

        let needsLock = entries.contains {
            switch $0.kind { case .screenLocked, .screenUnlocked: return true; default: return false }
        }
        if needsLock {
            // The distributed notification is how lock state is observable
            // without a private API; the payload key distinguishes lock/unlock.
            let center = DistributedNotificationCenter.default()
            observers.append(center.addObserver(
                forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
            ) { [weak self] _ in
                self?.fireMatching { if case .screenLocked = $0 { return true }; return false }
            })
            observers.append(center.addObserver(
                forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
            ) { [weak self] _ in
                self?.fireMatching { if case .screenUnlocked = $0 { return true }; return false }
            })
        }

        let needsWorkspace = entries.contains {
            switch $0.kind { case .appLaunched, .appQuit: return true; default: return false }
        }
        if needsWorkspace {
            let center = NSWorkspace.shared.notificationCenter
            workspaceObservers.append(center.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                self?.applicationChanged(note, launched: true)
            })
            workspaceObservers.append(center.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                self?.applicationChanged(note, launched: false)
            })
        }
    }

    private var powerTurns = PowerSourceTurns()
    private var watchesCharge = false

    private func applicationChanged(_ notification: Notification, launched: Bool) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundleID = app.bundleIdentifier else { return }
        if launched {
            guard !runningBundleIDs.contains(bundleID) else { return }
            runningBundleIDs.insert(bundleID)
        } else {
            guard runningBundleIDs.contains(bundleID) else { return }
            // 9.3.1: a second copy of it still runs. The first one to go
            // counted as the app, and the last one went unnoticed.
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: {
                $0.processIdentifier != app.processIdentifier && !$0.isTerminated
            }) else { return }
            runningBundleIDs.remove(bundleID)
        }
        fireMatching {
            switch $0 {
            case .appLaunched(let wanted): return launched && wanted == bundleID
            case .appQuit(let wanted): return !launched && wanted == bundleID
            default: return false
            }
        }
    }

    // MARK: - Firing

    private func fireMatching(_ predicate: (SystemTriggerKind) -> Bool) {
        // Value-bound entries drive their value instead (see `driveValue`).
        for entry in entries where entry.valueBinding == nil && predicate(entry.kind) {
            fire(entry, reason: entry.kind.displayName)
        }
    }

    /// The same scoping as `fire`, plus the master switch and suppression,
    /// which `ActionExecutor` would otherwise apply.
    private func driveValue(_ entry: Entry, input: Double) {
        guard let binding = entry.valueBinding, AutomationGate.isOn,
              TriggerSuppression.shared.allows(kind: .system) else { return }
        let allowed = TriggerResolver.resolve(
            [entry], payload: entry.kind, frontBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            payloadOf: { $0.kind }, appBundleIDOf: { $0.appBundleID },
            groups: activationGroups, activationGroupIDOf: { $0.activationGroupID })
        guard !allowed.isEmpty else { return }
        continuousEngine.drive(binding, input: input, from: entry.id)
    }

    /// Reuses the shared resolver so a scheduled trigger honours the same
    /// app-scoping and activation-group rules as a gesture. A system trigger
    /// with no matching context is skipped rather than forced to run.
    private func fire(_ entry: Entry, reason: String) {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let allowed = TriggerResolver.resolve(
            [entry],
            payload: entry.kind,
            frontBundleID: front,
            payloadOf: { $0.kind },
            appBundleIDOf: { $0.appBundleID },
            groups: activationGroups,
            activationGroupIDOf: { $0.activationGroupID }
        )
        guard !allowed.isEmpty else {
            AutomationRuns.missedScope([(entry.id, entry.appBundleID, entry.activationGroupID)])
            return
        }
        GestureLog.shared.logFromAnyThread("System trigger fired: \(reason)", level: .action)
        execute(entry.id, entry.actions)
    }
}
