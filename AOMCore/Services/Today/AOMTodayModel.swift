import Foundation

// What comes next as a departure board (Flighty's one line per flight, N014):
// a time, what, where or how, and its state in a word; and the day as one
// ribbon of blocks from 06 to 24. Pure: the menu bar's Now page and Today
// show the same rows.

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

    public enum Kind: String, CaseIterable {
        case classwork, event, focus, dday, agent, automation
        /// 9.8: a file to come back to.
        case file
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
        return AOMDayRibbon.clock(of: date, calendar: calendar)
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

    /// A class, guessed from its title and place: the board and the day say
    /// the same of it.
    public var isClass: Bool {
        let lowered = (title + " " + place).lowercased()
        if ["수업", "강의"].contains(where: { lowered.contains($0) }) { return true }
        // Whole words (9.3.1): a "Classic concert" is no class.
        let words = Set(lowered.split { !$0.isLetter }.map(String.init))
        return !words.isDisjoint(with: ["class", "classes", "lecture", "lectures", "seminar", "seminars", "classroom"])
    }
}

public enum AOMTodayBoard {
    /// Things to come: under what is on now on Today, and in all on the menu
    /// bar's Now page.
    public static let nextLimit = 3
    public static let panelLimit = 3

    /// - Parameters:
    ///   - events: today's and tomorrow's events.
    ///   - deadlines: pinned D-days (title, day), shown as due on their day.
    ///   - focus: the Focus round that runs, or waits for its Start.
    ///   - agents: coding agents waiting for you (id, name, detail).
    ///   - files: those to come back to today, and the ones whose time has passed.
    public static func rows(events: [AOMDayEvent], deadlines: [(id: String, title: String, day: Date)] = [],
                            focus: (start: Date, title: String, detail: String, status: AOMBoardItem.Status)? = nil,
                            agents: [(id: String, name: String, detail: String)] = [],
                            files: [(id: String, name: String, due: Date)] = [],
                            now: Date, calendar: Calendar = .current) -> [AOMBoardItem] {
        var rows: [AOMBoardItem] = []
        for agent in agents {
            rows.append(AOMBoardItem(id: "agent." + agent.id, kind: .agent, date: nil, title: agent.name,
                                     detail: agent.detail, status: .waiting))
        }
        let horizon = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        for event in events where !event.allDay && event.end > calendar.startOfDay(for: now) && event.start < horizon {
            let status: AOMBoardItem.Status = event.end <= now ? .past : event.start <= now ? .now : .planned
            rows.append(AOMBoardItem(id: "event." + event.id, kind: event.isClass ? .classwork : .event, date: event.start, title: event.title,
                                     detail: event.place, status: status))
        }
        if let focus {
            rows.append(AOMBoardItem(id: "focus", kind: .focus, date: focus.start, title: focus.title,
                                     detail: focus.detail, status: focus.status))
        }
        for deadline in deadlines {
            let day = calendar.startOfDay(for: deadline.day)
            guard day >= calendar.startOfDay(for: now) else { continue }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: day).day ?? 0
            rows.append(AOMBoardItem(id: "dday." + deadline.id, kind: .dday, date: day, title: deadline.title,
                                     detail: days == 0 ? "Today" : "D-\(days)", status: days == 0 ? .due : .planned,
                                     allDay: true))
        }
        for file in files {
            rows.append(AOMBoardItem(id: "file." + file.id, kind: .file, date: file.due, title: file.name,
                                     detail: "File to come back to", status: file.due <= now ? .due : .planned))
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

    /// "in 35 min" for a thing to come, "D-19" for a day to come, and the
    /// status' own word for the rest: what a line ends with.
    public static func ending(of item: AOMBoardItem, now: Date, calendar: Calendar = .current) -> String {
        guard item.status == .planned else { return item.status.word }
        return countdown(to: item, now: now, calendar: calendar) ?? (item.allDay && !item.detail.isEmpty ? item.detail : item.status.word)
    }

    /// Today's first list (9.0-p, N014): what is on now, then the next three.
    /// What waits for the person is a list of its own, and what has passed
    /// shows only on request.
    public static func nowAndNext(_ rows: [AOMBoardItem], limit: Int = nextLimit) -> (rows: [AOMBoardItem], more: Int) {
        let mine = rows.filter { $0.status != .waiting }
        let shown = mine.filter { $0.status == .now } + mine.filter { $0.status == .due || $0.status == .planned }.prefix(limit)
        return (shown, mine.count - shown.count)
    }

    /// What a list with nothing to come says: a day that is over isn't an empty one.
    public static func nothingLeft(_ rows: [AOMBoardItem]) -> String {
        rows.contains { $0.status == .past } ? "Nothing more today" : "Nothing planned today"
    }

    /// The rows a page shows and whether "Show All" has more.
    public static func shown(_ rows: [AOMBoardItem], limit: Int) -> (rows: [AOMBoardItem], more: Int) {
        (Array(rows.prefix(limit)), max(0, rows.count - limit))
    }
}

// MARK: - Day ribbon

public struct AOMRibbonBlock: Identifiable, Equatable {
    public enum Kind: String, CaseIterable {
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
    /// The hours it really has, which its tip says: `start` and `end` are cut
    /// where the ribbon is (9.3.1; a class from 05 to 07 read "06:00 to 07:00").
    public let begins: Double
    public let ends: Double

    public init(id: String, kind: Kind, title: String, start: Double, end: Double, lane: Int = 0) {
        self.id = id
        self.kind = kind
        self.title = title
        self.start = start
        self.end = max(start, end)
        self.lane = lane
        begins = start
        ends = max(start, end)
    }
}

public enum AOMDayRibbon {
    /// 06 to 24: with the weather in it the day starts when people get up.
    public static let hours: ClosedRange<Double> = 6...24
    /// Two lines at most; a third overlap shares the second.
    public static let laneLimit = 2

    /// The hour of `date` by the clock, from the midnight `day` began at:
    /// below 0 the day before, past 24 the day after. 9.3.1: the time since
    /// midnight is an hour more or less where the clocks changed that day, and
    /// Today's own clock went by it.
    public static func hour(_ date: Date, day: Date, calendar: Calendar = .current) -> Double {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: date)).day ?? 0
        let clock = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double(days * 24 + (clock.hour ?? 0)) + Double(clock.minute ?? 0) / 60 + Double(clock.second ?? 0) / 3600
    }

    /// The other way round (9.6.2): the time that clock shows on `day`. Hours
    /// counted from midnight were one off on a day the clocks change.
    public static func date(_ hour: Double, day: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: day), seconds = Int((max(0, hour) * 3600).rounded())
        guard seconds < 86_400 else { return calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400) }
        return calendar.date(bySettingHour: seconds / 3600, minute: seconds / 60 % 60, second: seconds % 60, of: start)
            ?? start.addingTimeInterval(Double(seconds))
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

    /// "18:30".
    public static func clock(_ hour: Double) -> String {
        // An hour of the day before or after is the clock's all the same.
        let minutes = ((Int((hour * 60).rounded()) % 1_440) + 1_440) % 1_440
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// "14:29" until it is 14:30, as the menu bar's clock has it. 9.3.1: as an
    /// hour it was rounded, and Today opened at 14:29:40 said 14:30.
    public static func clock(of date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// "09:10–10:25".
    public static func clock(of range: Range<Date>, calendar: Calendar = .current) -> String {
        clock(of: range.lowerBound, calendar: calendar) + "–" + clock(of: range.upperBound, calendar: calendar)
    }

    /// The band in one sentence, nil when nothing is on it: "Today's 3 events
    /// and 2 Focus rounds, the next at 18:30".
    public static func summary(_ blocks: [AOMRibbonBlock], nowHour: Double) -> String? {
        let rounds = blocks.filter { $0.kind == .focus }.count, events = blocks.count - rounds
        let parts = [events > 0 ? "\(events) \(events == 1 ? "event" : "events")" : nil,
                     rounds > 0 ? "\(rounds) Focus \(rounds == 1 ? "round" : "rounds")" : nil].compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        let next = blocks.map(\.start).filter { $0 > nowHour }.min().map { "the next at \(clock($0))" }
            ?? (blocks.contains { $0.end > nowHour } ? "none after this" : "all over")
        return "Today's \(parts.joined(separator: " and ")), \(next)"
    }

    /// 0…1 along the axis.
    public static func position(_ hour: Double) -> Double {
        (min(hours.upperBound, max(hours.lowerBound, hour)) - hours.lowerBound) / (hours.upperBound - hours.lowerBound)
    }

    // MARK: Today's bar

    /// One column per hour, each centred on its hour.
    public static let columns: [Int] = Array(6...24)
    public static func step(width: Double) -> Double { width / Double(columns.count) }
    /// Where an hour sits on a bar `width` wide: in the middle of its column.
    public static func x(_ hour: Double, width: Double) -> Double {
        (min(hours.upperBound, max(hours.lowerBound, hour)) - hours.lowerBound + 0.5) * step(width: width)
    }

    /// A block on the bar: a capsule as long as its name needs, and in it the
    /// part that is as long as the thing itself.
    public struct Placed: Identifiable, Equatable {
        public var id: String { block.id }
        public let block: AOMRibbonBlock
        public let lane: Int
        public let x: Double
        public let width: Double
        /// Where the thing's own time starts in the capsule, and how long it is.
        public let from: Double
        public let length: Double
        /// False for a third one at a time, which has no room for its name.
        public let isNamed: Bool
    }

    /// Room at both ends of a name in its capsule.
    public static let labelPadding = 9.0

    /// Blocks on as few lanes as they and their names need, two at most. 9.4:
    /// the name is always in the capsule, which begins where the thing does and
    /// may outlast it; beside a short capsule it read as a thing of its own. A
    /// thing that is over ends where it did, so the line at now, right after
    /// it, doesn't run through its name.
    public static func place(_ blocks: [AOMRibbonBlock], width: Double, nowHour: Double = 0, labelWidth: (String) -> Double) -> [Placed] {
        guard width > 0 else { return [] }
        var taken: [[ClosedRange<Double>]] = []
        func free(_ span: ClosedRange<Double>) -> Int? {
            if let lane = taken.firstIndex(where: { !$0.contains { $0.overlaps(span) } }) { return lane }
            return taken.count < laneLimit ? taken.count : nil
        }
        var placed: [Placed] = []
        for block in blocks.sorted(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            let start = Self.x(block.start, width: width)
            let length = max(4, Self.x(block.end, width: width) - start)
            let full = max(length, labelWidth(block.title) + 2 * labelPadding)
            let x = max(0, min(block.end <= nowHour ? start + length - full : start, width - full))
            var span = x...(x + full)
            var lane = free(span)
            let isNamed = lane != nil
            if lane == nil { span = start...(start + max(14, length)); lane = free(span) }
            let chosen = lane ?? laneLimit - 1
            while taken.count <= chosen { taken.append([]) }
            taken[chosen].append((span.lowerBound - 2)...(span.upperBound + 2))
            placed.append(Placed(block: block, lane: chosen, x: span.lowerBound, width: span.upperBound - span.lowerBound,
                                 from: start - span.lowerBound, length: length, isNamed: isNamed))
        }
        return placed
    }

    /// Blocks for today's events and Focus rounds. `focusTitle`: what the
    /// running phase is called, when its number isn't its place in `focus`.
    public static func blocks(events: [AOMDayEvent], focus: [(start: Date, end: Date)] = [], focusTitle: String? = nil,
                              day: Date, calendar: Calendar = .current) -> [AOMRibbonBlock] {
        var list: [AOMRibbonBlock] = []
        let midnight = calendar.startOfDay(for: day)
        // 9.3.1: one that began yesterday and goes on today is today's too, as
        // it is on the board.
        for event in events where !event.allDay && (calendar.isDate(event.start, inSameDayAs: day) || event.start < midnight && event.end > midnight) {
            list.append(AOMRibbonBlock(id: "event." + event.id, kind: event.isClass ? .classwork : .event, title: event.title,
                                       start: hour(event.start, day: day, calendar: calendar),
                                       end: hour(event.end, day: day, calendar: calendar)))
        }
        for (index, round) in focus.enumerated() where calendar.isDate(round.start, inSameDayAs: day) {
            list.append(AOMRibbonBlock(id: "focus.\(index)", kind: .focus, title: focusTitle ?? "Focus \(index + 1)",
                                       start: hour(round.start, day: day, calendar: calendar),
                                       end: hour(round.end, day: day, calendar: calendar)))
        }
        return layout(list)
    }
}

/// 9.15: one clock for the app. Today and the panel said "18:30" while Focus,
/// Recap, Files and the launcher said "6:30 PM" of the same evening.
public extension Date {
    /// "18:30".
    var aomTime: String { AOMDayRibbon.clock(of: self) }
    /// "Dec 30, 2026, 18:30", the day in the Mac's own order.
    var aomStamp: String { formatted(date: .abbreviated, time: .omitted) + ", " + aomTime }
    /// "18:30:05", where two of one minute have to be told apart.
    var aomTimeSeconds: String { aomTime + String(format: ":%02d", Calendar.current.component(.second, from: self)) }
    var aomStampSeconds: String { formatted(date: .abbreviated, time: .omitted) + ", " + aomTimeSeconds }
}

public extension Locale {
    /// The Mac's own locale on that clock, for the fields a time is typed in.
    static var aomClock: Locale {
        var parts = Locale.Components(locale: .current)
        parts.hourCycle = .zeroToTwentyThree
        return Locale(components: parts)
    }
}
