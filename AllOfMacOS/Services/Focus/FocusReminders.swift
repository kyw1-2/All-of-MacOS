import AOMCore
import AppKit

/// The two optional break reminders: 20-20-20 eye breaks (every 20 minutes
/// at the screen, look 20 feet away for 20 seconds) and stand-up reminders.
enum FocusReminderKind: String, CaseIterable, Codable {
    case eyes, stand

    var symbol: String { self == .eyes ? "eye" : "figure.stand" }
    var title: String { self == .eyes ? "Eye Break" : "Time to Stand" }
}

enum FocusReminderDecision: Equatable {
    /// Not yet; look again then.
    case wait(until: Date)
    /// Show the reminder now.
    case remind
    /// The person was away long enough to count as a break.
    case rested
}

/// When a reminder is due. Time counts from the last rest: a shown
/// reminder, five minutes without any input, sleep or a locked screen.
struct FocusReminderClock: Equatable {
    var lastRestAt: Date
    static let awayThreshold: TimeInterval = 5 * 60

    mutating func evaluate(now: Date, interval: TimeInterval, secondsSinceInput: TimeInterval) -> FocusReminderDecision {
        if secondsSinceInput >= Self.awayThreshold {
            lastRestAt = now
            return .rested
        }
        let due = lastRestAt.addingTimeInterval(interval)
        if now >= due {
            lastRestAt = now
            return .remind
        }
        return .wait(until: due)
    }

    /// Pure: when to look next: when the reminder is due, or as soon as nobody
    /// can have been here for `awayThreshold`. 9.3.1: it was looked at only when
    /// due, so ten minutes at the coffee machine counted as a break only if they
    /// were the last ones, and the reminder came just after one was taken.
    static func nextLook(due: Date, now: Date, secondsSinceInput: TimeInterval) -> Date {
        let left = secondsSinceInput < awayThreshold ? awayThreshold - secondsSinceInput : awayThreshold
        return min(due, now.addingTimeInterval(left))
    }
}

/// Shows the reminders as a gentle HUD. One timer per reminder that is on,
/// none when both are off. A reminder waits while AOM is paused.
@MainActor
final class FocusReminderController {
    static let eyeInterval: TimeInterval = 20 * 60

    let settings: FocusSettingsStore
    private let system: FocusSystem
    private let clock: () -> Date
    private let schedules: Bool
    private(set) var clocks: [FocusReminderKind: FocusReminderClock] = [:]
    private var timers: [FocusReminderKind: Timer] = [:]
    private var observers: [NSObjectProtocol] = []
    enum Absence: Hashable { case system, screens, session }
    private var away: Set<Absence> = []

    init(system: FocusSystem, settings: FocusSettingsStore, clock: @escaping () -> Date = Date.init, schedules: Bool = true) {
        self.system = system
        self.settings = settings
        self.clock = clock
        self.schedules = schedules
    }

    func interval(for kind: FocusReminderKind) -> TimeInterval {
        kind == .eyes ? Self.eyeInterval : TimeInterval(settings.settings.standMinutes) * 60
    }

    /// 7.3: the Focus module switch.
    var moduleOn = true

    func isEnabled(_ kind: FocusReminderKind) -> Bool {
        moduleOn && (kind == .eyes ? settings.settings.eyeBreaksEnabled : settings.settings.standBreaksEnabled)
    }

    /// 7.68 (redesign P2): when a reminder that is on is next due, for the
    /// Focus page, which reads it once a minute — no timer of its own.
    func nextDue(_ kind: FocusReminderKind) -> Date? {
        guard away.isEmpty, isEnabled(kind), let reminderClock = clocks[kind] else { return nil }
        return reminderClock.lastRestAt.addingTimeInterval(interval(for: kind))
    }

    var isPaused: Bool { system.isAOMPaused }

    /// Starts or stops each reminder to match the settings.
    func refresh() {
        let now = clock()
        for kind in FocusReminderKind.allCases {
            if isEnabled(kind) {
                if clocks[kind] == nil { clocks[kind] = FocusReminderClock(lastRestAt: now) }
                if let due = nextDue(kind) { look(at: kind, due: due) }
            } else {
                clocks[kind] = nil
                timers[kind]?.invalidate()
                timers[kind] = nil
            }
        }
        if clocks.isEmpty { away.removeAll() }
        updateObservers()
    }

    // A screen can stay asleep through a system wake, and a switched-away
    // session can stay inactive through both. Only the last return starts work.
    func wentAway(_ reason: Absence) {
        away.insert(reason)
        for timer in timers.values { timer.invalidate() }
        timers.removeAll()
    }

    func returned(_ reason: Absence) {
        away.remove(reason)
        guard away.isEmpty else { return }
        let now = clock()
        for kind in clocks.keys { clocks[kind]?.lastRestAt = now }
        refresh()
    }

    /// Checks one reminder (its timer fired). Public for tests.
    @discardableResult
    func check(_ kind: FocusReminderKind) -> FocusReminderDecision? {
        guard away.isEmpty, isEnabled(kind), var reminderClock = clocks[kind] else { return nil }
        let now = clock()
        let due = reminderClock.lastRestAt.addingTimeInterval(interval(for: kind))
        // Until it is due only a break matters (9.3.1), and no input in a talk
        // or a film, or while AOM is paused, isn't one.
        if now < due, system.isAOMPaused || system.holdsReminders {
            look(at: kind, due: due)
            return .wait(until: due)
        }
        if system.isAOMPaused {
            reminderClock.lastRestAt = now
            clocks[kind] = reminderClock
            schedule(kind, at: now.addingTimeInterval(interval(for: kind)))
            return .rested
        }
        // 8.3: due while held (a call, a presentation, a full-screen app),
        // it looks again in a minute and shows once that ends.
        if system.holdsReminders {
            let retry = now.addingTimeInterval(60)
            schedule(kind, at: retry)
            return .wait(until: retry)
        }
        let decision = reminderClock.evaluate(now: now, interval: interval(for: kind),
                                              secondsSinceInput: system.secondsSinceLastInput)
        clocks[kind] = reminderClock
        switch decision {
        case .remind:
            if kind == .eyes {
                system.showHUD(symbol: kind.symbol, title: kind.title, detail: "Look about 20 feet away for 20 seconds",
                               seconds: 5)
            } else {
                system.showHUD(symbol: kind.symbol, title: kind.title,
                               detail: "\(settings.settings.standMinutes) min at the screen. Stand up and stretch", seconds: 5)
            }
            look(at: kind, due: now.addingTimeInterval(interval(for: kind)))
        case .rested:
            look(at: kind, due: now.addingTimeInterval(interval(for: kind)))
        case .wait(let until):
            look(at: kind, due: until)
        }
        return decision
    }

    private func look(at kind: FocusReminderKind, due: Date) {
        schedule(kind, at: FocusReminderClock.nextLook(due: due, now: clock(), secondsSinceInput: system.secondsSinceLastInput))
    }

    private func schedule(_ kind: FocusReminderKind, at date: Date) {
        timers[kind]?.invalidate()
        timers[kind] = nil
        guard schedules else { return }
        let delay = max(1, date.timeIntervalSince(clock()))
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.check(kind) }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        timers[kind] = timer
    }

    private func updateObservers() {
        let wanted = schedules && !clocks.isEmpty
        if wanted, observers.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            let events: [(Absence, Notification.Name, Notification.Name)] = [
                (.system, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
                (.screens, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
                (.session, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)
            ]
            for (reason, leave, resume) in events {
                observers.append(center.addObserver(forName: leave, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.wentAway(reason) }
                })
                observers.append(center.addObserver(forName: resume, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.returned(reason) }
                })
            }
        } else if !wanted, !observers.isEmpty {
            for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
            observers.removeAll()
        }
    }
}
