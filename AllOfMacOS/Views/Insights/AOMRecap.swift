import AOMCore
import Foundation

/// 9.0-h (spec §7; Any Distance's share cards, Gentler Streak's "you against
/// your own last week"): this week on one poster. Pure, for the tests: the
/// page hands it dates, never names, so a saved poster carries no app names
/// or window titles.
struct AOMRecap: Equatable {
    struct Figure: Equatable, Identifiable {
        var id: String { title }
        let title: String
        let value: Int
        /// Last week's value; nil in the first week, when there is none, and
        /// where AOM no longer has all of it.
        let previous: Int?

        /// "+12 % vs last week", in words, never only a colour. Only against
        /// your own last week: no averages, no other people.
        var change: String? {
            guard let previous else { return nil }
            if previous == 0 { return value == 0 ? "Same as last week" : "None last week" }
            let percent = Int(((Double(value - previous) / Double(previous)) * 100).rounded())
            if percent == 0 { return "Same as last week" }
            return percent > 0 ? "+\(percent) % vs last week" : "\u{2212}\(-percent) % vs last week"
        }
    }

    struct Day: Equatable, Identifiable {
        var id: Date { start }
        let start: Date
        let count: Int
    }

    let sentence: String
    let figures: [Figure]
    /// The last seven days, oldest first; today is last.
    let days: [Day]
    let isFirstWeek: Bool
    let total: Int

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
            Figure(title: "Focus minutes", value: minutes(in: thisWeek), previous: firstWeek ? nil : minutes(in: lastWeek)),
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

    static func sentence(total: Int, firstWeek: Bool) -> String {
        let times = "\(total.formatted()) \(total == 1 ? "time" : "times")"
        if firstWeek { return total == 0 ? "AOM's first week starts here" : "AOM's first week: \(times) so far" }
        return total == 0 ? "A quiet week for AOM" : "This week AOM worked \(times)"
    }

    /// Hour × day: seven rows (oldest first, today last) of 24 hourly run
    /// counts. A cell is one real hour, so choosing it narrows the log to it.
    struct Heat: Equatable {
        let days: [Date]
        let counts: [[Int]]
        let busiest: Int

        init(days: [Date], counts: [[Int]]) {
            self.days = days
            self.counts = counts
            busiest = counts.joined().max() ?? 0
        }

        func start(day: Int, hour: Int, calendar: Calendar = .current) -> Date? {
            guard days.indices.contains(day) else { return nil }
            return calendar.date(byAdding: .hour, value: hour, to: days[day])
        }

        /// The cell with the most runs (the latest of ties); nil when none ran.
        var peak: (day: Int, hour: Int)? {
            var best: (day: Int, hour: Int, count: Int)?
            for (day, row) in counts.enumerated() {
                for (hour, count) in row.enumerated() where count > 0 && count >= (best?.count ?? 0) {
                    best = (day, hour, count)
                }
            }
            return best.map { ($0.day, $0.hour) }
        }
    }

    static func heat(runs: [Date], now: Date, calendar: Calendar = .current) -> Heat {
        let today = calendar.startOfDay(for: now)
        let days = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var counts = Array(repeating: Array(repeating: 0, count: 24), count: days.count)
        guard let first = days.first else { return Heat(days: days, counts: counts) }
        for run in runs where run >= first && run <= now {
            guard let day = days.lastIndex(where: { $0 <= run }) else { continue }
            let hour = calendar.component(.hour, from: run)
            if counts[day].indices.contains(hour) { counts[day][hour] += 1 }
        }
        return Heat(days: days, counts: counts)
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
    }

    private var last: (sources: Sources, week: Week)?

    func week(now: Date) -> Week {
        let stats = GestureStatistics.shared, clips = ClipboardStore.shared
        let notes = FocusNotes.shared
        notes.load()
        let rounds = notes.rounds, captures = CaptureHistory.shared.entries
        let sources = Sources(runs: stats.eventRevision, clips: clips.revision, captures: captures.count, rounds: rounds.count,
                              ends: [captures.first?.capturedAt, captures.last?.capturedAt, rounds.first?.ended, rounds.last?.ended],
                              minute: Int(now.timeIntervalSinceReferenceDate / 60))
        if let last, last.sources == sources { return last.week }
        let runs = stats.events.filter(\.fired).map(\.timestamp)
        let focus = rounds.map { (ended: $0.ended, minutes: $0.minutes) }
        let made = captures.map(\.capturedAt) + clips.entries.map(\.createdAt)
        // The run log keeps only the latest events; totals beyond it mean
        // older history, so it is not the first week.
        let older = stats.totalFired > runs.count
        let firstSeen = older ? Date.distantPast : (runs + focus.map(\.ended) + made).min()
        let since = stats.events.count >= GestureStatistics.recentEventLimit ? stats.events.first?.timestamp : nil
        let week = Week(recap: AOMRecap.make(runs: runs, focus: focus, made: made, firstSeen: firstSeen, runsSince: since, now: now),
                        heat: AOMRecap.heat(runs: runs, now: now))
        last = (sources, week)
        return week
    }
}
