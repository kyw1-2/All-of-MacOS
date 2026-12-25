import Foundation

/// 8.18 (spec UI 2 and U04; Dot, Dato, One Thing): the text beside AOM's
/// icon is built from tokens the person picks — the next event, a pinned
/// D-day, a running Focus session — after the one live state and before the
/// pinned value. When the line grows past its budget, the token of lowest
/// priority folds first; with every token off, AOM's icon stands as before.
public enum MenuBarToken: String, CaseIterable, Codable, Identifiable {
    /// 9.4: `desktop` and `agentLimits` are helpers of their own (`AOMExtra`),
    /// whose switch is this one; they aren't in the stored list.
    case focus, agentLimits, desktop, nextEvent, dday

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .focus: "Focus session"
        case .agentLimits: "Agent limits"
        case .desktop: "Desktop"
        case .nextEvent: "Next event"
        case .dday: "D-day"
        }
    }

    public var detail: String {
        switch self {
        case .focus: "Time left while a session runs"
        case .agentLimits: "A small ring for each agent, as full as its limit is used"
        case .desktop: "The number and name of the one you are on"
        case .nextEvent: "Today's next event and how soon"
        case .dday: "Dates pinned from the launcher"
        }
    }

    public var symbol: String {
        switch self {
        case .focus: "moon.fill"
        case .agentLimits: "gauge.with.dots.needle.67percent"
        case .desktop: "rectangle.split.3x1"
        case .nextEvent: "calendar"
        case .dday: "flag.checkered"
        }
    }

    /// Lower keeps its place longer when the line is too long.
    public var priority: Int {
        switch self {
        case .focus: 0
        case .desktop: 1
        case .agentLimits: 2
        case .nextEvent: 3
        case .dday: 4
        }
    }

    /// On for new installs: each shows only while it has something to say.
    public static let defaults: [MenuBarToken] = [.focus, .dday]
}

public enum MenuBarTokenLine {
    /// Characters beside the icon before tokens fold (the live state and the
    /// pinned value always stay).
    public static let budget = 34

    /// Joins the live text, the tokens that fit and the pinned value with
    /// " | ". Tokens fold lowest priority first.
    public static func compose(live: String?, tokens: [(MenuBarToken, String)], pinned: String?,
                               budget: Int = budget, measure: (String) -> Int = { $0.count }) -> (text: String, folded: [MenuBarToken]) {
        let fixed = [live, pinned].compactMap { $0 }.filter { !$0.isEmpty }
        var kept = tokens.filter { !$0.1.isEmpty }
        var folded: [MenuBarToken] = []
        func length(_ tokens: [(MenuBarToken, String)]) -> Int {
            let parts = fixed + tokens.map(\.1)
            return measure(parts.joined(separator: " | "))
        }
        while !kept.isEmpty, length(kept) > budget {
            let worst = kept.indices.max { kept[$0].0.priority < kept[$1].0.priority }!
            folded.append(kept[worst].0)
            kept.remove(at: worst)
        }
        var parts: [String] = []
        if let live, !live.isEmpty { parts.append(live) }
        parts += kept.map(\.1)
        if let pinned, !pinned.isEmpty { parts.append(pinned) }
        return (parts.isEmpty ? "" : " " + parts.joined(separator: " | "), folded)
    }

    /// "Class 12m", "Class 14:30": minutes within the hour, the clock time after.
    /// The title is cut to 12 characters with "…".
    public static func nextEvent(title: String, start: Date, now: Date, calendar: Calendar = .current) -> String? {
        let seconds = start.timeIntervalSince(now)
        guard seconds > -60, seconds <= 12 * 3600, calendar.isDate(start, inSameDayAs: now) || seconds <= 3 * 3600 else { return nil }
        let name = cut(title.trimmingCharacters(in: .whitespacesAndNewlines), to: 12)
        let when: String
        if seconds <= 60 { when = "now" }
        else if seconds < 3600 { when = "\(Int((seconds / 60).rounded(.up)))m" }
        else {
            let parts = calendar.dateComponents([.hour, .minute], from: start)
            when = String(format: "%d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        return name.isEmpty ? when : "\(name) \(when)"
    }

    public static func cut(_ text: String, to limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(max(1, limit - 1))) + "…"
    }
}

/// A date kept beside AOM's icon until a day after it passes ("Finals D-3").
public struct DDayPin: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    /// The day, at its start in the calendar it was pinned in.
    public var day: Date

    public init(id: UUID = UUID(), name: String, day: Date) {
        self.id = id
        self.name = name
        self.day = day
    }

    public static let storageKey = "AOMMenuBarDDays.v1"
    public static let limit = 5

    public func days(from now: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).day ?? 0
    }

    /// "D-3", "D-Day", "D+1".
    public func mark(now: Date, calendar: Calendar = .current) -> String {
        let count = days(from: now, calendar: calendar)
        return count == 0 ? "D-Day" : count > 0 ? "D-\(count)" : "D+\(-count)"
    }

    /// "Finals D-3"; the name cut to 12 characters.
    public func text(now: Date, calendar: Calendar = .current) -> String {
        let name = MenuBarTokenLine.cut(name.trimmingCharacters(in: .whitespacesAndNewlines), to: 12)
        return name.isEmpty ? mark(now: now, calendar: calendar) : "\(name) \(mark(now: now, calendar: calendar))"
    }

    /// Gone from the day after the date (spec U04: "날짜가 지나면 하루 뒤 스스로 빠진다").
    public func isExpired(now: Date, calendar: Calendar = .current) -> Bool { days(from: now, calendar: calendar) < -1 }

    /// The pins still shown, soonest first.
    public static func active(_ pins: [DDayPin], now: Date, calendar: Calendar = .current) -> [DDayPin] {
        pins.filter { !$0.isExpired(now: now, calendar: calendar) }.sorted { $0.day < $1.day }
    }

    /// The menu bar shows the soonest pin only.
    public static func token(_ pins: [DDayPin], now: Date, calendar: Calendar = .current) -> String? {
        active(pins, now: now, calendar: calendar).first?.text(now: now, calendar: calendar)
    }
}
