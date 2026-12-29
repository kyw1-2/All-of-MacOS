import Foundation

/// 8.18 (spec UI 3, R02; Session, Focused Work, Opal): a Focus session runs a
/// plan — focus, a break, again, a longer break after the last round — and
/// shows how far along it is as a ring and "2 of 4". The plan is stored on
/// its own under `AOMFocusSessionPlan.v1`; a plan saved by AOM before 7.58
/// (inside `AOMFocusSettings.v1`) is read once as the starting value.
public struct FocusSessionPlan: Codable, Equatable {
    public enum Protection: String, Codable, CaseIterable, Identifiable {
        /// Pause for five minutes or end from the launcher or the band.
        case snoozable
        /// No pause and no end from the launcher or the band; quitting AOM or
        /// turning Focus off still ends it.
        case untilEnd

        public var id: String { rawValue }
        public var title: String { self == .snoozable ? "Can pause" : "Until it ends" }
        public var detail: String {
            self == .snoozable ? "Pause or end it from the launcher"
                : "Quitting AOM or turning Focus off still ends it"
        }
    }

    public var focusMinutes = 25
    public var breakMinutes = 5
    /// Rounds before the long break (1 runs a single session with no break).
    public var rounds = 4
    public var longBreakMinutes = 15
    public var longBreaksEnabled = true
    /// The next round starts by itself after a break.
    public var autoStartsNext = false
    public var protection: Protection = .snoozable
    /// A one-line "What did you get done?" when a round ends.
    public var asksForNote = true

    public static let storageKey = "AOMFocusSessionPlan.v1"
    public static let focusRange = 5...240
    public static let breakRange = 1...60
    public static let roundsRange = 1...8

    public init() {}

    public init(focusMinutes: Int, breakMinutes: Int, rounds: Int) {
        self.focusMinutes = FocusSettings.clamp(focusMinutes, Self.focusRange)
        self.breakMinutes = FocusSettings.clamp(breakMinutes, Self.breakRange)
        self.rounds = FocusSettings.clamp(rounds, Self.roundsRange)
    }

    enum CodingKeys: String, CodingKey {
        case focusMinutes, breakMinutes, rounds, longBreakMinutes, longBreaksEnabled, autoStartsNext, protection, asksForNote
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FocusSessionPlan()
        focusMinutes = FocusSettings.clamp((try? c.decodeIfPresent(Int.self, forKey: .focusMinutes)) ?? d.focusMinutes, Self.focusRange)
        breakMinutes = FocusSettings.clamp((try? c.decodeIfPresent(Int.self, forKey: .breakMinutes)) ?? d.breakMinutes, Self.breakRange)
        rounds = FocusSettings.clamp((try? c.decodeIfPresent(Int.self, forKey: .rounds)) ?? d.rounds, Self.roundsRange)
        longBreakMinutes = FocusSettings.clamp((try? c.decodeIfPresent(Int.self, forKey: .longBreakMinutes)) ?? d.longBreakMinutes, Self.breakRange)
        longBreaksEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .longBreaksEnabled)) ?? d.longBreaksEnabled
        autoStartsNext = (try? c.decodeIfPresent(Bool.self, forKey: .autoStartsNext)) ?? d.autoStartsNext
        protection = (try? c.decodeIfPresent(Protection.self, forKey: .protection)) ?? d.protection
        asksForNote = (try? c.decodeIfPresent(Bool.self, forKey: .asksForNote)) ?? d.asksForNote
    }

    /// The plan kept inside the old Focus settings (before 7.58 removed the
    /// session timer): `{"plan": {"focusMinutes": 90, "breakMinutes": 15,
    /// "sessionsBeforeLongBreak": 4, ...}}`. nil when there is none.
    public static func legacy(fromFocusSettings data: Data) -> FocusSessionPlan? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let plan = object["plan"] as? [String: Any],
              let focus = plan["focusMinutes"] as? Int else { return nil }
        var result = FocusSessionPlan(focusMinutes: focus, breakMinutes: plan["breakMinutes"] as? Int ?? 5,
                                      rounds: plan["sessionsBeforeLongBreak"] as? Int ?? 4)
        if let long = plan["longBreakMinutes"] as? Int { result.longBreakMinutes = FocusSettings.clamp(long, Self.breakRange) }
        if let on = plan["longBreaksEnabled"] as? Bool { result.longBreaksEnabled = on }
        if let auto = plan["autoStartsNextSession"] as? Bool { result.autoStartsNext = auto }
        if plan["breaksEnabled"] as? Bool == false { result.rounds = 1 }
        return result
    }

    /// "90 / 15 × 4".
    public var summary: String {
        rounds <= 1 ? "\(focusMinutes) min" : "\(focusMinutes) / \(breakMinutes) × \(rounds)"
    }
}

/// Where a running session is. Pure: the clock is passed in.
public struct FocusRun: Equatable {
    public enum Phase: String, Equatable {
        case focus, shortBreak, longBreak

        public var title: String {
            switch self {
            case .focus: "Focus"
            case .shortBreak: "Break"
            case .longBreak: "Long break"
            }
        }
        public var isBreak: Bool { self != .focus }
    }

    public var plan: FocusSessionPlan
    public var phase: Phase
    /// 1-based round.
    public var round: Int
    public var phaseStart: Date
    public var phaseEnd: Date
    /// A five-minute pause: blocked apps may come forward until then.
    public var pausedUntil: Date?

    public init(plan: FocusSessionPlan, start: Date, minutes: Int? = nil) {
        self.plan = plan
        phase = .focus
        round = 1
        phaseStart = start
        phaseEnd = start.addingTimeInterval(TimeInterval((minutes ?? plan.focusMinutes) * 60))
    }

    public func remaining(at now: Date) -> TimeInterval { max(0, phaseEnd.timeIntervalSince(now)) }

    /// The running phase's own length, whenever its end is noticed.
    public var phaseMinutes: Int { max(1, Int((phaseEnd.timeIntervalSince(phaseStart) / 60).rounded())) }

    /// Share of the phase already gone, 0...1 (the ring fills as time passes).
    public func progress(at now: Date) -> Double {
        let total = phaseEnd.timeIntervalSince(phaseStart)
        guard total > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(phaseStart) / total))
    }

    /// "2 of 4"; nil for a single session.
    public var roundText: String? { plan.rounds > 1 ? "\(round) of \(plan.rounds)" : nil }

    public func isPaused(at now: Date) -> Bool { pausedUntil.map { $0 > now } ?? false }

    /// When something next happens to it: its pause is over, or its phase.
    public func nextMoment(after now: Date) -> Date {
        guard let pausedUntil, pausedUntil > now, pausedUntil < phaseEnd else { return phaseEnd }
        return pausedUntil
    }

    /// What follows this phase; nil when the plan is done.
    public func next(at now: Date) -> FocusRun? {
        var run = self
        run.pausedUntil = nil
        switch phase {
        case .focus:
            guard round < plan.rounds else {
                guard plan.longBreaksEnabled, plan.rounds > 1 else { return nil }
                run.phase = .longBreak
                run.phaseStart = now
                run.phaseEnd = now.addingTimeInterval(TimeInterval(plan.longBreakMinutes * 60))
                return run
            }
            run.phase = .shortBreak
            run.phaseStart = now
            run.phaseEnd = now.addingTimeInterval(TimeInterval(plan.breakMinutes * 60))
            return run
        case .shortBreak:
            run.phase = .focus
            run.round += 1
            run.phaseStart = now
            run.phaseEnd = now.addingTimeInterval(TimeInterval(plan.focusMinutes * 60))
            return run
        case .longBreak:
            return nil
        }
    }

    /// 9.3.1: what a run is at `now`, when its phase has ended by then; nil when
    /// the plan is done. A break begins as its round ends, also when the Mac
    /// slept through that moment, and one that is over by now isn't begun: a lid
    /// closed for the break and opened after it found the break starting.
    public func following(at now: Date) -> FocusRun? {
        guard let next = self.next(at: phase == .focus ? min(phaseEnd, now) : now) else { return nil }
        guard next.phase.isBreak, next.phaseEnd <= now else { return next }
        return next.next(at: now)
    }
}

/// One line written after a round ("Drafted the essay intro"), kept on this
/// Mac only, in the Focus folder.
public struct FocusNote: Codable, Equatable, Identifiable {
    public var id: UUID
    public var ended: Date
    public var minutes: Int
    public var text: String

    public init(id: UUID = UUID(), ended: Date, minutes: Int, text: String) {
        self.id = id
        self.ended = ended
        self.minutes = max(0, minutes)
        self.text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
    }
}

/// A week of focus for the Focus page and the weekly recap.
public struct FocusWeek: Equatable {
    public var sessions: Int
    public var minutes: Int
    public var notes: [FocusNote]

    public static let keepDays = 90

    /// The rounds that ended today or in the six days before, newest note
    /// first: the days the bars draw. Seven times 24 hours were counted, which
    /// had an eighth day's evening in them.
    public static func summary(_ rounds: [FocusNote], now: Date, calendar: Calendar = .current) -> FocusWeek {
        let today = calendar.startOfDay(for: now)
        let start = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -6, to: today) ?? today)
        let week = rounds.filter { $0.ended >= start && $0.ended <= now }
        return FocusWeek(sessions: week.count, minutes: week.reduce(0) { $0 + $1.minutes },
                         notes: week.filter { !$0.text.isEmpty }.sorted { $0.ended > $1.ended })
    }

    /// One day of rounds, for the week's bars.
    public struct Day: Equatable, Identifiable {
        public let start: Date
        public var rounds = 0
        public var minutes = 0
        public var id: Date { start }
    }

    /// The last seven days, oldest first and today last, each with the rounds
    /// that ended in it.
    public static func days(_ rounds: [FocusNote], now: Date, calendar: Calendar = .current) -> [Day] {
        let today = calendar.startOfDay(for: now)
        return (0..<7).reversed().compactMap { back in
            // Some days begin at 01:00. Adding a day to that instant
            // would count the next day's first hour in both bars.
            guard let date = calendar.date(byAdding: .day, value: -back, to: today),
                  let day = calendar.dateInterval(of: .day, for: date) else { return nil }
            let start = day.start, end = day.end
            let ended = rounds.filter { $0.ended >= start && $0.ended < end && $0.ended <= now }
            return Day(start: start, rounds: ended.count, minutes: ended.reduce(0) { $0 + $1.minutes })
        }
    }

    /// Drops rounds older than `keepDays`.
    public static func pruned(_ rounds: [FocusNote], now: Date) -> [FocusNote] {
        rounds.filter { now.timeIntervalSince($0.ended) < TimeInterval(keepDays) * 86_400 }
    }
}
