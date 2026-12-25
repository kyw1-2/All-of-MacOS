import AOMCore
import Foundation

/// 9.0-h (spec §7; Any Distance's share cards, Gentler Streak's "you against
/// your own last week"): this week on one poster. Pure, for the tests: the
/// page hands it dates, never names, so a saved poster carries no app names
/// or window titles.
struct AOMRecap: Equatable {
    /// 9.4 (U14): the page's one period, which every number on it follows.
    enum Span: CaseIterable {
        case day, week, all

        var length: TimeInterval? {
            switch self {
            case .day: 86_400
            case .week: 7 * 86_400
            case .all: nil
            }
        }

        /// "vs last week".
        var before: String { self == .day ? "the day before" : "last week" }

        var barsTitle: String {
            switch self {
            case .day: "The last 24 hours, three at a time"
            case .week: "The last seven days"
            case .all: "By week"
            }
        }

        func barTitle(_ start: Date, isLast: Bool) -> String {
            switch self {
            case .day: isLast ? "Now" : start.formatted(.dateTime.hour())
            case .week: isLast ? "Today" : start.formatted(.dateTime.weekday(.abbreviated))
            case .all: isLast ? "This Week" : start.formatted(.dateTime.month(.abbreviated).day())
            }
        }
    }

    struct Figure: Equatable, Identifiable {
        var id: String { title }
        var isDuration = false
        var displayValue: String {
            guard isDuration else { return value.formatted() }
            if value < 60 { return "\(value)m" }
            return value % 60 == 0 ? "\(value / 60)h" : "\(value / 60)h \(value % 60)m"
        }
        let title: String
        let value: Int
        /// Last week's value; nil in the first week, when there is none, and
        /// where AOM no longer has all of it.
        let previous: Int?
        var before = "last week"

        /// "+12 % vs last week", in words, never only a colour. Only against
        /// your own last week: no averages, no other people.
        var change: String? {
            guard let previous else { return nil }
            if previous == 0 { return value == 0 ? "Same as \(before)" : "None \(before)" }
            let percent = Int(((Double(value - previous) / Double(previous)) * 100).rounded())
            if percent == 0 { return "Same as \(before)" }
            return percent > 0 ? "+\(percent) % vs \(before)" : "\u{2212}\(-percent) % vs \(before)"
        }
    }

    struct Day: Equatable, Identifiable {
        var id: Date { start }
        let start: Date
        let count: Int
    }

    let sentence: String
    let figures: [Figure]
    /// The columns, oldest first: the last seven days with today last, eight
    /// times three hours, or the last weeks.
    let days: [Day]
    let isFirstWeek: Bool
    let total: Int
    var span = Span.week

    static let week: TimeInterval = 7 * 86_400

    /// `runs`: automation runs. `focus`: each Focus round's end and minutes.
    /// `made`: captures and clipboard copies. `firstSeen`: the oldest record
    /// AOM still has; under seven days old it is the first week. `runsSince`:
    /// how far back `runs` go when older ones were let go; nil: all are there.
    ///
    /// 9.3.1: the week is the seven days drawn as columns, whose figures add up
    /// to the sentence above them (it began at this hour a week ago, on an
    /// eighth day), and last week is the seven days before, up to the same hour.
    static func make(runs: [Date], focus: [(ended: Date, minutes: Int)], made: [Date], firstSeen: Date?,
                     runsSince: Date? = nil, now: Date, calendar: Calendar = .current) -> AOMRecap {
        let today = calendar.startOfDay(for: now)
        func daysBack(_ days: Int, from date: Date) -> Date {
            calendar.date(byAdding: .day, value: -days, to: date) ?? date.addingTimeInterval(-Double(days) * 86_400)
        }
        let thisWeek = DateInterval(start: daysBack(6, from: today), end: now)
        let lastWeek = DateInterval(start: daysBack(13, from: today), end: daysBack(7, from: now))
        func count(_ dates: [Date], in span: DateInterval) -> Int {
            dates.reduce(0) { $0 + (span.contains($1) ? 1 : 0) }
        }
        func minutes(in span: DateInterval) -> Int {
            focus.reduce(0) { $0 + (span.contains($1.ended) ? $1.minutes : 0) }
        }
        let firstWeek = firstSeen.map { now.timeIntervalSince($0) < week } ?? true
        // A full log has lost last week's first runs: this week's are no "+300 %" of the rest.
        let comparesRuns = !firstWeek && (runsSince.map { $0 <= lastWeek.start } ?? true)
        let runsNow = count(runs, in: thisWeek)
        let madeNow = count(made, in: thisWeek)
        let figures = [
            Figure(title: "Automation runs", value: runsNow, previous: comparesRuns ? count(runs, in: lastWeek) : nil),
            Figure(isDuration: true, title: "Focus minutes", value: minutes(in: thisWeek), previous: firstWeek ? nil : minutes(in: lastWeek)),
            Figure(title: "Captures and copies", value: madeNow, previous: firstWeek ? nil : count(made, in: lastWeek))
        ]
        let total = runsNow + madeNow
        let days: [Day] = (0..<7).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: .day, value: -back, to: today),
                  let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
            let span = DateInterval(start: start, end: end)
            let inDay = { (date: Date) in span.start <= date && date < span.end && date <= now }
            return Day(start: start, count: runs.filter(inDay).count + made.filter(inDay).count)
        }
        return AOMRecap(sentence: sentence(total: total, firstWeek: firstWeek), figures: figures, days: days,
                        isFirstWeek: firstWeek, total: total)
    }

    /// The last 24 hours against the 24 before them, in columns of three.
    static func day(runs: [Date], focus: [(ended: Date, minutes: Int)], made: [Date], firstSeen: Date?,
                    runsSince: Date? = nil, now: Date) -> AOMRecap {
        let start = now.addingTimeInterval(-86_400), before = now.addingTimeInterval(-2 * 86_400)
        func count(_ dates: [Date], _ from: Date, _ to: Date) -> Int { dates.reduce(0) { $0 + ($1 > from && $1 <= to ? 1 : 0) } }
        func minutes(_ from: Date, _ to: Date) -> Int { focus.reduce(0) { $0 + ($1.ended > from && $1.ended <= to ? $1.minutes : 0) } }
        let isNew = firstSeen.map { $0 > before } ?? true, comparesRuns = !isNew && (runsSince.map { $0 <= before } ?? true)
        let ran = count(runs, start, now), madeNow = count(made, start, now), total = ran + madeNow
        let firstWeek = firstSeen.map { now.timeIntervalSince($0) < week } ?? true
        return AOMRecap(
            sentence: total == 0 ? "A quiet day for AOM" : "In 24 hours AOM worked \(times(total))",
            figures: [
                Figure(title: "Automation runs", value: ran, previous: comparesRuns ? count(runs, before, start) : nil, before: Span.day.before),
                Figure(isDuration: true, title: "Focus minutes", value: minutes(start, now), previous: isNew ? nil : minutes(before, start), before: Span.day.before),
                Figure(title: "Captures and copies", value: madeNow, previous: isNew ? nil : count(made, before, start), before: Span.day.before)
            ],
            days: (0..<8).map { part in
                let from = start.addingTimeInterval(Double(part) * 3 * 3_600), to = part == 7 ? now : from.addingTimeInterval(3 * 3_600)
                return Day(start: from, count: count(runs, from, to) + count(made, from, to))
            },
            isFirstWeek: firstWeek && isNew, total: total, span: .day)
    }

    /// Everything AOM still knows. `ran`: all runs ever, of which `runs` keeps
    /// the latest. The columns are the weeks both lists go back to, at most eight.
    static func everything(ran: Int, runs: [Date], focus: [(ended: Date, minutes: Int)], made: [Date], now: Date,
                           calendar: Calendar = .current) -> AOMRecap {
        let past = made.filter { $0 <= now }, total = max(ran, runs.count) + past.count
        var days: [Day] = []
        if let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start {
            let first = min(runs.min() ?? now, past.min() ?? now)
            for back in 0..<8 {
                guard let start = calendar.date(byAdding: .weekOfYear, value: -back, to: thisWeek),
                      let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start), back == 0 || end > first else { break }
                let inside = { (date: Date) in date >= start && date < end && date <= now }
                days.insert(Day(start: start, count: runs.filter(inside).count + past.filter(inside).count), at: 0)
            }
        }
        return AOMRecap(sentence: total == 0 ? "AOM's first week starts here" : "So far AOM worked \(times(total))",
                        figures: [Figure(title: "Automation runs", value: max(ran, runs.count), previous: nil),
                                  Figure(isDuration: true, title: "Focus minutes", value: focus.reduce(0) { $0 + $1.minutes }, previous: nil),
                                  Figure(title: "Captures and copies", value: past.count, previous: nil)],
                        days: days, isFirstWeek: false, total: total, span: .all)
    }

    private static func times(_ total: Int) -> String { "\(total.formatted()) \(total == 1 ? "time" : "times")" }

    static func sentence(total: Int, firstWeek: Bool) -> String {
        let times = times(total)
        if firstWeek { return total == 0 ? "AOM's first week starts here" : "AOM's first week: \(times) so far" }
        return total == 0 ? "A quiet week for AOM" : "This week AOM worked \(times)"
    }

    /// A place in the drawing of the hours.
    struct Slot: Hashable {
        var row: Int
        var hour: Int
    }

    /// Hours across, days down: yesterday and today, the last seven days, or
    /// the days of the week with every kept run in them.
    struct Heat: Equatable {
        struct Row: Equatable {
            let title: String
            let spoken: String
            /// The day; nil where a row stands for every Monday.
            let start: Date?
            var isToday = false
        }

        let rows: [Row]
        let counts: [[Int]]
        /// Hours in which nothing could run.
        let resting: [[Bool]]
        /// What the rows cover; an hour outside it can't be chosen.
        let covers: DateInterval?
        let busiest: Int

        init(rows: [Row], counts: [[Int]], resting: [[Bool]]? = nil, covers: DateInterval? = nil) {
            self.rows = rows
            self.counts = counts
            self.resting = resting ?? counts.map { $0.map { _ in false } }
            self.covers = covers
            busiest = counts.joined().max() ?? 0
        }

        func start(_ slot: Slot, calendar: Calendar = .current) -> Date? {
            guard rows.indices.contains(slot.row), let day = rows[slot.row].start else { return nil }
            return calendar.date(byAdding: .hour, value: slot.hour, to: day)
        }

        /// The cell with the most runs (the latest of ties); nil when none ran.
        var peak: Slot? {
            var best: (slot: Slot, count: Int)?
            for slot in busy where counts[slot.row][slot.hour] >= (best?.count ?? 0) { best = (slot, counts[slot.row][slot.hour]) }
            return best?.slot
        }

        /// The hours with runs, in order.
        var busy: [Slot] {
            rows.indices.flatMap { row in (0..<24).compactMap { counts[row][$0] > 0 ? Slot(row: row, hour: $0) : nil } }
        }

        func canChoose(_ slot: Slot) -> Bool {
            guard rows.indices.contains(slot.row), counts[slot.row].indices.contains(slot.hour) else { return false }
            guard let covers, let start = start(slot) else { return true }
            return start < covers.end && start.addingTimeInterval(3_600) > covers.start
        }

        /// Whether a run at `date` is counted in that hour.
        func holds(_ date: Date, in slot: Slot, calendar: Calendar = .current) -> Bool {
            guard rows.indices.contains(slot.row) else { return false }
            if let covers, !(date >= covers.start && date <= covers.end) { return false }
            guard calendar.component(.hour, from: date) == slot.hour else { return false }
            guard let day = rows[slot.row].start else { return AOMRecap.weekdayRow(date, calendar) == slot.row }
            return calendar.isDate(date, inSameDayAs: day)
        }

        /// "Tuesday 3 PM", "Tuesdays 3 PM".
        func name(_ slot: Slot) -> String {
            guard rows.indices.contains(slot.row) else { return "" }
            return "\(rows[slot.row].spoken) \(AOMRecapHeatmap.hourLabel(slot.hour))"
        }

        /// The hour and its count in words, not only a dot.
        func label(_ slot: Slot) -> String {
            guard rows.indices.contains(slot.row), counts[slot.row].indices.contains(slot.hour) else { return "" }
            let count = counts[slot.row][slot.hour]
            return "\(name(slot)): " + (count > 0 ? "\(count.formatted()) \(count == 1 ? "run" : "runs")" : resting[slot.row][slot.hour] ? "asleep or closed" : "no runs")
        }

        func words(_ slot: Slot?) -> String { slot.map { label($0) } ?? "No runs" }

        func spoken(row: Int) -> String {
            let hours = (0..<24).filter { counts[row][$0] > 0 }.map { "\(AOMRecapHeatmap.hourLabel($0)) \(counts[row][$0])" }
            return hours.isEmpty ? "No runs" : hours.joined(separator: ", ")
        }
    }

    /// Where a day stands in a week that begins as it does here.
    static func weekdayRow(_ date: Date, _ calendar: Calendar) -> Int {
        (calendar.component(.weekday, from: date) - calendar.firstWeekday + 7) % 7
    }

    static func heat(runs: [Date], span: Span = .week, rest: AOMRestLog = AOMRestLog(), now: Date, calendar: Calendar = .current) -> Heat {
        let today = calendar.startOfDay(for: now)
        if span == .all {
            let rows = (0..<7).map { row -> Heat.Row in
                let day = (calendar.firstWeekday - 1 + row) % 7
                return .init(title: calendar.shortWeekdaySymbols[day], spoken: calendar.weekdaySymbols[day], start: nil)
            }
            var counts = Array(repeating: Array(repeating: 0, count: 24), count: 7)
            for run in runs where run <= now { counts[weekdayRow(run, calendar)][calendar.component(.hour, from: run)] += 1 }
            return Heat(rows: rows, counts: counts)
        }
        let days = (0..<(span == .day ? 2 : 7)).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        guard let first = days.first else { return Heat(rows: [], counts: []) }
        let covers = DateInterval(start: span == .day ? min(now, now.addingTimeInterval(-86_400)) : first, end: now)
        var counts = Array(repeating: Array(repeating: 0, count: 24), count: days.count)
        for run in runs where run >= covers.start && run <= now {
            guard let day = days.lastIndex(where: { $0 <= run }) else { continue }
            let hour = calendar.component(.hour, from: run)
            if counts[day].indices.contains(hour) { counts[day][hour] += 1 }
        }
        let resting = days.map { day in
            (0..<24).map { hour -> Bool in
                guard let start = calendar.date(byAdding: .hour, value: hour, to: day), start < now, start >= covers.start else { return false }
                return rest.covers(DateInterval(start: start, end: min(now, start.addingTimeInterval(3_600))))
            }
        }
        return Heat(rows: days.map { day in
            let isToday = day == today
            return .init(title: isToday ? "Today" : day.formatted(.dateTime.weekday(.abbreviated).day()),
                         spoken: isToday ? "Today" : day.formatted(.dateTime.weekday(.wide)), start: day, isToday: isToday)
        }, counts: counts, resting: resting, covers: covers)
    }
}

/// Reads the week from what AOM keeps on this Mac: runs, Focus rounds,
/// captures and clipboard copies. Only dates leave each store.
///
/// 9.2 (re-review 11-23): the week is made anew when something was added or
/// a minute passed. Every run, capture and copy was gone through whenever the
/// page was drawn, a letter typed into its log included.
@MainActor
final class AOMRecapSource {
    struct Week {
        let recap: AOMRecap
        let heat: AOMRecap.Heat
    }

    private struct Sources: Equatable {
        let runs: UInt64, clips: Int
        let captures: Int, rounds: Int
        let ends: [Date?]
        let minute: Int
        let rest: Int
        let span: AOMRecap.Span
    }

    private var last: (sources: Sources, week: Week)?

    func week(_ span: AOMRecap.Span = .week, now: Date) -> Week {
        let stats = GestureStatistics.shared, clips = ClipboardStore.shared
        let notes = FocusNotes.shared
        notes.load()
        let rounds = notes.rounds, captures = CaptureHistory.shared.entries
        let sources = Sources(runs: stats.eventRevision, clips: clips.revision, captures: captures.count, rounds: rounds.count,
                              ends: [captures.first?.capturedAt, captures.last?.capturedAt, rounds.first?.ended, rounds.last?.ended],
                              minute: Int(now.timeIntervalSinceReferenceDate / 60), rest: AOMRestLogger.shared.revision, span: span)
        if let last, last.sources == sources { return last.week }
        var runs = stats.events.filter(\.fired).map(\.timestamp), rest = AOMRestLogger.shared.log
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-insights-sample") { (runs, rest) = Self.sample(runs, now) }
#endif
        let focus = rounds.map { (ended: $0.ended, minutes: $0.minutes) }
        let made = captures.map(\.capturedAt) + clips.entries.map(\.createdAt)
        // The run log keeps only the latest events; totals beyond it mean
        // older history, so it is not the first week.
        let older = stats.totalFired > runs.count
        let firstSeen = older ? Date.distantPast : (runs + focus.map(\.ended) + made).min()
        let since = stats.events.count >= GestureStatistics.recentEventLimit ? stats.events.first?.timestamp : nil
        let recap = switch span {
        case .day: AOMRecap.day(runs: runs, focus: focus, made: made, firstSeen: firstSeen, runsSince: since, now: now)
        case .week: AOMRecap.make(runs: runs, focus: focus, made: made, firstSeen: firstSeen, runsSince: since, now: now)
        case .all: AOMRecap.everything(ran: stats.totalFired, runs: runs, focus: focus, made: made, now: now)
        }
        let week = Week(recap: recap, heat: AOMRecap.heat(runs: runs, span: span, rest: rest, now: now))
        last = (sources, week)
        return week
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// A week for the pictures: busy mornings, nights asleep.
    private static func sample(_ runs: [Date], _ now: Date) -> ([Date], AOMRestLog) {
        let today = Calendar.current.startOfDay(for: now)
        var runs = runs, rest = AOMRestLog()
        for back in 0..<7 {
            let day = today.addingTimeInterval(Double(-back) * 86_400)
            for (hour, count) in [(9, 6), (10, 14), (11, 9), (14, 4), (16, 7), (21, 2)] {
                for run in 0..<max(1, count - back) { runs.append(day.addingTimeInterval(Double(hour) * 3_600 + Double(run) * 90)) }
            }
        }
        for back in (0..<7).reversed() {
            let day = today.addingTimeInterval(Double(-back) * 86_400)
            rest.begin(day.addingTimeInterval(3_600))
            rest.end(min(now, day.addingTimeInterval(7.5 * 3_600)))
        }
        return (runs.filter { $0 <= now }, rest)
    }
#endif
}
