import Foundation

// 9.4: Today shows the day itself, 06 to 24 as a ruler, with
// what is planned and what AOM kept — captures and copies — where they
// happened (Timing's stacked day, Dayflow's one line, Procreate Dreams' pictures
// on a time line). Pure: where things sit, what stands for several, and which
// things a moment shows.

/// Something AOM kept today, at its hour.
public struct AOMMadeMark: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case capture, clip }

    public let id: UUID
    public let kind: Kind
    public let date: Date

    public init(id: UUID, kind: Kind, date: Date) {
        self.id = id
        self.kind = kind
        self.date = date
    }
}

/// A stretch of the day mostly spent in one app.
public struct AOMDayAppRun: Identifiable, Equatable, Sendable {
    public var id: Double { start }
    public let bundleID: String
    public let app: String
    /// Hours from midnight.
    public let start: Double
    public let end: Double

    public init(bundleID: String, app: String, start: Double, end: Double) {
        self.bundleID = bundleID
        self.app = app
        self.start = start
        self.end = end
    }
}

public enum AOMDayRuler {
    /// A press of an arrow key, and one with Shift, in minutes.
    public static let step = 5.0
    public static let longStep = 60.0

    /// The hour under `x`: `AOMDayRibbon.x` the other way round.
    public static func hour(at x: Double, width: Double) -> Double {
        guard width > 0 else { return AOMDayRibbon.hours.lowerBound }
        let hour = x / AOMDayRibbon.step(width: width) - 0.5 + AOMDayRibbon.hours.lowerBound
        return min(AOMDayRibbon.hours.upperBound, max(AOMDayRibbon.hours.lowerBound, hour))
    }

    /// The moment looked at, or nil at now and after it: only what has
    /// happened can be looked back at.
    public static func look(at hour: Double, now: Double) -> Double? {
        let low = AOMDayRibbon.hours.lowerBound
        guard now > low, hour < now - 1 / 60 else { return nil }
        return max(low, hour)
    }

    /// The moment some minutes from `hour`, on a round five.
    public static func moved(_ hour: Double, by minutes: Double, now: Double) -> Double? {
        look(at: ((hour * 60 + minutes) / step).rounded() * step / 60, now: now)
    }

    // MARK: Marks

    /// Marks that would touch are one, with how many it stands for. It shows
    /// the newest of them, where the first one is.
    public struct Cluster: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let x: Double
        public let count: Int
    }

    public static func clusters(_ marks: [(id: UUID, hour: Double)], width: Double, side: Double) -> [Cluster] {
        var found: [Cluster] = []
        for mark in marks.sorted(by: { ($0.hour, $0.id.uuidString) < ($1.hour, $1.id.uuidString) }) where AOMDayRibbon.hours.contains(mark.hour) {
            let x = AOMDayRibbon.x(mark.hour, width: width)
            if let last = found.last, x - last.x < side + 2 {
                found[found.count - 1] = Cluster(id: mark.id, x: last.x, count: last.count + 1)
            } else {
                found.append(Cluster(id: mark.id, x: x, count: 1))
            }
        }
        return found
    }

    /// The last things made by `date`, newest first.
    public static func made(_ marks: [AOMMadeMark], by date: Date, limit: Int) -> [AOMMadeMark] {
        Array(marks.filter { $0.date <= date }.sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }.prefix(limit))
    }

    // MARK: Apps

    /// The day in ten-minute pieces, each the app that had most of it, and
    /// neighbours of one app as one run. Four switches in five minutes are not
    /// four bars nobody could tell apart.
    public static func runs(_ samples: [AOMDayAppRun]) -> [AOMDayAppRun] {
        let slots = 6.0, least = 3.0 / 60
        var time: [Int: [String: Double]] = [:]
        var names: [String: String] = [:]
        for sample in samples where sample.end > sample.start {
            names[sample.bundleID] = sample.app
            var from = max(0, sample.start)
            let end = min(24, sample.end)
            while from < end {
                let slot = Int((from * slots + 1e-9).rounded(.down))
                let to = min(end, Double(slot + 1) / slots)
                time[slot, default: [:]][sample.bundleID, default: 0] += to - from
                from = max(to, from + 1e-6)
            }
        }
        var runs: [AOMDayAppRun] = []
        for slot in time.keys.sorted() {
            guard let share = time[slot], share.values.reduce(0, +) >= least,
                  let most = share.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { continue }
            let start = Double(slot) / slots, end = Double(slot + 1) / slots
            if let last = runs.last, last.bundleID == most, abs(last.end - start) < 1e-6 {
                runs[runs.count - 1] = AOMDayAppRun(bundleID: most, app: last.app, start: last.start, end: end)
            } else {
                runs.append(AOMDayAppRun(bundleID: most, app: names[most] ?? "", start: start, end: end))
            }
        }
        return runs
    }

    // MARK: Words

    /// The event that is on, or the next one and how far off it is; nil when
    /// the day has nothing more, or nothing `within` that many seconds.
    public static func headline(_ rows: [AOMBoardItem], now: Date, within: TimeInterval = .infinity,
                                calendar: Calendar = .current) -> (title: String, when: String)? {
        let events = rows.filter { $0.kind == .classwork || $0.kind == .event }
        if let on = events.first(where: { $0.status == .now }) { return (on.title, "now") }
        let next = events.filter { $0.status == .planned }.min { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        guard let next, next.date.map({ $0.timeIntervalSince(now) <= within }) ?? false,
              let when = AOMTodayBoard.countdown(to: next, now: now, calendar: calendar) else { return nil }
        return (next.title, when)
    }
}

extension AOMDaySky {
    /// The whole day's sky from left to right, one colour for each half hour
    /// from 06 to 24: what is high up in the sky at that time, on which white
    /// type keeps 4.5:1.
    public static func strip(daylight sun: ClosedRange<Double> = daylight, cover: Double = 0) -> [(hour: Double, color: AOMRGB)] {
        stride(from: AOMDayRibbon.hours.lowerBound, through: AOMDayRibbon.hours.upperBound, by: 0.5)
            .map { ($0, at(hour: $0, daylight: sun, cover: cover).top) }
    }

    /// The light low in the sky as the sun rises and sets. Burnt rather than
    /// bright, so white type keeps 4.5:1 also in the middle of it.
    public static let sunriseGlow = AOMRGB(0.64, 0.35, 0.37)
    public static let sunsetGlow = AOMRGB(0.69, 0.31, 0.16)
}
