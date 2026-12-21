import Foundation

// 9.0 (redesign spec, "Today"; Flighty's one line per flight, Things 3's
// Today): what comes next as a departure board — a time, what, where or
// how, and its state in a word — and the day as one ribbon of blocks from
// 09 to 24. Pure: the menu bar's Now page shows three rows and the Today
// home shows six, from the same rows.

/// One line of the board.
public struct AOMBoardItem: Identifiable, Equatable {
    public enum Status: String, CaseIterable {
        case now, waiting, due, planned, past

        /// The word the row says; the colour only repeats it.
        public var word: String {
            switch self {
            case .now: "Now"
            case .waiting: "Waiting"
            case .due: "Due"
            case .planned: "Planned"
            case .past: "Past"
            }
        }

        /// Rows that need you come first.
        var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    }

    public enum Kind: String {
        case event, focus, dday, agent, automation
    }

    public var id: String
    public var kind: Kind
    /// When it happens; nil for a waiting agent (it is "now").
    public var date: Date?
    public var title: String
    /// Where or how: "Zoom", "90 min · can pause", "Approval · Terminal 2".
    public var detail: String
    public var status: Status
    /// A date-only item (a D-day) says its day, not a time.
    public var allDay: Bool

    public init(id: String, kind: Kind, date: Date?, title: String, detail: String = "", status: Status,
                allDay: Bool = false) {
        self.id = id
        self.kind = kind
        self.date = date
        self.title = title
        self.detail = detail
        self.status = status
        self.allDay = allDay
    }

    /// "22:30", "Jan 9", or "Now" for a waiting agent.
    public func timeLabel(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date else { return Status.now.word }
        if allDay || !calendar.isDate(date, inSameDayAs: now) {
            let format = DateFormatter()
            format.calendar = calendar
            format.locale = locale
            format.timeZone = calendar.timeZone
            format.setLocalizedDateFormatFromTemplate("MMMd")
            return format.string(from: date)
        }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}

/// An event as the board and ribbon read it (from the calendar AOM already
/// reads for Meeting Alerts).
public struct AOMDayEvent: Equatable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var place: String
    public var allDay: Bool

    public init(id: String, title: String, start: Date, end: Date, place: String = "", allDay: Bool = false) {
        self.id = id
        self.title = title
        self.start = start
        self.end = max(start, end)
        self.place = place
        self.allDay = allDay
    }
}

public enum AOMTodayBoard {
    /// Rows the Today page shows before "Show All"; the Now page shows three.
    public static let todayLimit = 6
    public static let panelLimit = 3

    /// - Parameters:
    ///   - events: today's and tomorrow's events.
    ///   - deadlines: pinned D-days (title, day), shown as due on their day.
    ///   - focus: the next Focus round, when one is planned or running.
    ///   - agents: coding agents waiting for you (id, name, detail).
    public static func rows(events: [AOMDayEvent], deadlines: [(id: String, title: String, day: Date)] = [],
                            focus: (start: Date, title: String, detail: String, running: Bool)? = nil,
                            agents: [(id: String, name: String, detail: String)] = [],
                            now: Date, calendar: Calendar = .current) -> [AOMBoardItem] {
        var rows: [AOMBoardItem] = []
        for agent in agents {
            rows.append(AOMBoardItem(id: "agent." + agent.id, kind: .agent, date: nil, title: agent.name,
                                     detail: agent.detail, status: .waiting))
        }
        let horizon = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        for event in events where !event.allDay && event.end > calendar.startOfDay(for: now) && event.start < horizon {
            let status: AOMBoardItem.Status = event.end <= now ? .past : event.start <= now ? .now : .planned
            rows.append(AOMBoardItem(id: "event." + event.id, kind: .event, date: event.start, title: event.title,
                                     detail: event.place, status: status))
        }
        if let focus {
            rows.append(AOMBoardItem(id: "focus", kind: .focus, date: focus.start, title: focus.title,
                                     detail: focus.detail, status: focus.running ? .now : .planned))
        }
        for deadline in deadlines {
            let day = calendar.startOfDay(for: deadline.day)
            guard day >= calendar.startOfDay(for: now) else { continue }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: day).day ?? 0
            rows.append(AOMBoardItem(id: "dday." + deadline.id, kind: .dday, date: day, title: deadline.title,
                                     detail: days == 0 ? "Today" : "D-\(days)", status: days == 0 ? .due : .planned,
                                     allDay: true))
        }
        return order(rows)
    }

    /// Waiting and running first, then by time; past rows last, dimmed.
    public static func order(_ rows: [AOMBoardItem]) -> [AOMBoardItem] {
        rows.sorted { a, b in
            let pastA = a.status == .past, pastB = b.status == .past
            if pastA != pastB { return !pastA }
            let urgentA = a.status == .now || a.status == .waiting, urgentB = b.status == .now || b.status == .waiting
            if urgentA != urgentB { return urgentA }
            switch (a.date, b.date) {
            case let (x?, y?) where x != y: return x < y
            case (nil, _?): return true
            case (_?, nil): return false
            default: return a.id < b.id
            }
        }
    }

    /// "in 2 h 20 min", "in 5 min", "3 min left" for a row with a time today;
    /// nil for a date-only row, one that has passed or a waiting agent.
    public static func countdown(to item: AOMBoardItem, now: Date, calendar: Calendar = .current) -> String? {
        guard let date = item.date, !item.allDay, item.status == .planned, calendar.isDate(date, inSameDayAs: now) else { return nil }
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes > 0 else { return nil }
        if minutes < 60 { return "in \(minutes) min" }
        return minutes % 60 == 0 ? "in \(minutes / 60) h" : "in \(minutes / 60) h \(minutes % 60) min"
    }

    /// The rows a page shows and whether "Show All" has more.
    public static func shown(_ rows: [AOMBoardItem], limit: Int) -> (rows: [AOMBoardItem], more: Int) {
        (Array(rows.prefix(limit)), max(0, rows.count - limit))
    }
}

// MARK: - Day ribbon

public struct AOMRibbonBlock: Identifiable, Equatable {
    public enum Kind: String {
        case classwork, event, focus, recording, automation
    }

    public var id: String
    public var kind: Kind
    public var title: String
    /// Hours from midnight, e.g. 13.5.
    public var start: Double
    public var end: Double
    /// 0 for the first line; overlapping blocks take the next.
    public var lane: Int

    public init(id: String, kind: Kind, title: String, start: Double, end: Double, lane: Int = 0) {
        self.id = id
        self.kind = kind
        self.title = title
        self.start = start
        self.end = max(start, end)
        self.lane = lane
    }
}

public enum AOMDayRibbon {
    /// 09 to 24 (the spec's axis).
    public static let hours: ClosedRange<Double> = 9...24
    public static let ticks: [Int] = [9, 12, 15, 18, 21, 24]
    /// Two lines at most; a third overlap shares the second.
    public static let laneLimit = 2

    public static func hour(_ date: Date, day: Date, calendar: Calendar = .current) -> Double {
        date.timeIntervalSince(calendar.startOfDay(for: day)) / 3600
    }

    /// Blocks clipped to the axis, each given the first lane it fits in.
    public static func layout(_ blocks: [AOMRibbonBlock]) -> [AOMRibbonBlock] {
        var laneEnds: [Double] = []
        var placed: [AOMRibbonBlock] = []
        let sorted = blocks
            .map { block -> AOMRibbonBlock in
                var copy = block
                copy.start = min(hours.upperBound, max(hours.lowerBound, block.start))
                copy.end = min(hours.upperBound, max(hours.lowerBound, block.end))
                return copy
            }
            .filter { $0.end > $0.start }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        for block in sorted {
            var copy = block
            if let free = laneEnds.firstIndex(where: { $0 <= block.start }) {
                copy.lane = free
                laneEnds[free] = block.end
            } else if laneEnds.count < laneLimit {
                copy.lane = laneEnds.count
                laneEnds.append(block.end)
            } else {
                copy.lane = laneLimit - 1
                laneEnds[laneLimit - 1] = max(laneEnds[laneLimit - 1], block.end)
            }
            placed.append(copy)
        }
        return placed
    }

    /// 0…1 along the axis.
    public static func position(_ hour: Double) -> Double {
        (min(hours.upperBound, max(hours.lowerBound, hour)) - hours.lowerBound) / (hours.upperBound - hours.lowerBound)
    }

    /// Blocks for today's events, guessing a class from its calendar or title.
    public static func blocks(events: [AOMDayEvent], focus: [(start: Date, end: Date)] = [],
                              day: Date, calendar: Calendar = .current) -> [AOMRibbonBlock] {
        var list: [AOMRibbonBlock] = []
        for event in events where !event.allDay && calendar.isDate(event.start, inSameDayAs: day) {
            let lowered = (event.title + " " + event.place).lowercased()
            let isClass = ["class", "lecture", "seminar", "수업", "강의"].contains { lowered.contains($0) }
            list.append(AOMRibbonBlock(id: "event." + event.id, kind: isClass ? .classwork : .event, title: event.title,
                                       start: hour(event.start, day: day, calendar: calendar),
                                       end: hour(event.end, day: day, calendar: calendar)))
        }
        for (index, round) in focus.enumerated() where calendar.isDate(round.start, inSameDayAs: day) {
            list.append(AOMRibbonBlock(id: "focus.\(index)", kind: .focus, title: "Focus \(index + 1)",
                                       start: hour(round.start, day: day, calendar: calendar),
                                       end: hour(round.end, day: day, calendar: calendar)))
        }
        return layout(list)
    }
}
