import XCTest
@testable import AllOfMacOS

@MainActor
final class ActivityReportProfileTests: XCTestCase {
    typealias Period = StatisticsView.Period
    typealias ActivitySeries = StatisticsView.ActivitySeries
    typealias ActivityBucket = StatisticsView.ActivityBucket

    // Verbatim, except method name, from 99b8a111:AllOfMacOS/Views/StatisticsView.swift.
    nonisolated static func baseline(events: [GestureEvent], period: Period, now: Date,
                                           calendar: Calendar = .current) -> ActivitySeries {
        let since = period.interval.map { now.addingTimeInterval(-$0) }
            ?? events.lazy.map(\.timestamp).filter { $0 <= now }.min() ?? now
        let days = now.timeIntervalSince(since) / 86_400
        let unit: Calendar.Component = switch period {
        case .day: .hour
        case .week: .day
        case .all: days <= 1 ? .hour : (days <= 31 ? .day : (days <= 730 ? .month : .year))
        }
        var counts: [Date: Int] = [:]
        for event in events where event.fired && (since...now).contains(event.timestamp) {
            if let bin = calendar.dateInterval(of: unit, for: event.timestamp) { counts[bin.start, default: 0] += 1 }
        }
        guard !counts.isEmpty, var bin = calendar.dateInterval(of: unit, for: since) else {
            return ActivitySeries(buckets: [], unit: unit)
        }
        var buckets: [ActivityBucket] = []
        while bin.start <= now {
            buckets.append(ActivityBucket(start: bin.start, runs: counts[bin.start, default: 0]))
            guard let next = calendar.dateInterval(of: unit, for: bin.end), next.start > bin.start else { break }
            bin = next
        }
        return ActivitySeries(buckets: buckets, unit: unit)
    }

    func testMatchedChartPreparation() {
        let now = Date(timeIntervalSince1970: 1_800_001_800)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let rows: [(Int, String, Period, Double, Bool)] = [
            (10, "tiny", .week, 3, false),
            (2048, "fired-burst", .week, 1, false),
            (2048, "typical-mixed-week", .week, 580, true),
            (2048, "typical-mixed-day", .day, 83, true),
            (2048, "mixed-year", .all, 31200, true),
            (2048, "out-of-order", .week, 580, true)
        ]
        for (count, name, period, stride, mixed) in rows {
            let events: [GestureEvent] = (0..<count).map { i in
                let age = name == "out-of-order" ? ((i * 857) % count) : (count - i)
                let seconds = Double(age / (mixed ? 2 : 1)) * stride
                return GestureEvent(gesture: "⌘K", timestamp: now.addingTimeInterval(-seconds), fired: !mixed || i % 2 == 1)
            }
            func old() -> ActivitySeries { Self.baseline(events: events, period: period, now: now, calendar: cal) }
            func new() -> ActivitySeries { StatisticsView.activitySeries(events: events, period: period, now: now, calendar: cal) }
            let reference = old()
            let candidate = new()
            XCTAssertEqual(reference.buckets, candidate.buckets)
            XCTAssertEqual(reference.unit, candidate.unit)
            func timed(_ calc: () -> ActivitySeries) -> Double {
                let start = DispatchTime.now().uptimeNanoseconds
                let result = calc()
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                XCTAssertEqual(result.buckets, reference.buckets)
                XCTAssertEqual(result.unit, reference.unit)
                return Double(elapsed) / 1_000_000.0
            }
            var a = [Double](), b = [Double]()
            for round in 0..<24 {
                if round.isMultiple(of: 2) {
                    a.append(timed(old))
                    b.append(timed(new))
                } else {
                    b.append(timed(new))
                    a.append(timed(old))
                }
            }
            func percentile(_ source: [Double], at p: Double) -> Double {
                let sorted = source.sorted()
                return sorted[Int(ceil(Double(sorted.count) * p)) - 1]
            }
            let ap = percentile(a, at: 0.5), bp = percentile(b, at: 0.5)
            print("AOM811_CHART \(name) n=\(count) pairs=24 p50_before_ms=\(ap) p50_after_ms=\(bp) ratio=\(ap / bp) p95_before_ms=\(percentile(a, at: 0.95)) p95_after_ms=\(percentile(b, at: 0.95))")
        }
    }
}
extension ActivityReportProfileTests {
    // The 8.1.1 dashboard reads the complete ring for counts and again for the
    // chart; optional "Totals" stays closed. Compare exactly this work. Then
    // add selected-day event lookup, a separate interaction preparation metric.
    func testRepeatedCalendarProjectionAndSelectedLog() {
        let now = Date(timeIntervalSince1970: 1_800_001_800)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        typealias Readout = (chart: ActivitySeries, detected: Int, fired: Int)
        for count in [64, 2048] {
            let events = (0..<count).map { i in
                let age = Double((count - 1 - i) / 2) * 530
                return GestureEvent(gesture: "Action", timestamp: now.addingTimeInterval(-age), fired: i % 2 == 1)
            }
            let stats = GestureStatistics(testEvents: events)
            let cache = StatisticsView.ActivityProjection()
            func old(_ instant: Date) -> Readout {
                let since = instant.addingTimeInterval(-7 * 86_400)
                var detected = 0, fired = 0
                for event in stats.events where (since...instant).contains(event.timestamp) {
                    if event.fired { fired += 1 } else { detected += 1 }
                }
                return (Self.baseline(events: stats.events, period: .week, now: instant, calendar: cal), detected, fired)
            }
            func new(_ instant: Date) -> Readout {
                let report = cache.read(stats, period: .week, now: instant, includesBreakdown: false, calendar: cal)
                return (report.series, report.figures.detected, report.figures.fired)
            }
            func time(_ index: Int) -> Date { now.addingTimeInterval(0.021 * Double(index)) }
            func selected(_ chart: ActivitySeries, _ i: Int, _ instant: Date) -> [GestureEvent] {
                let start = chart.buckets[i % chart.buckets.count].start
                return AOMActivityLog.events(stats.events, now: instant, within: Period.week.interval,
                                             bucketStart: start, hourly: false, runsOnly: true, calendar: cal, bucketUnit: chart.unit)
            }
            for i in 0..<16 {
                let stamp = time(i)
                let a = old(stamp), b = new(stamp)
                XCTAssertEqual(a.chart.buckets, b.chart.buckets)
                XCTAssertEqual(a.detected, b.detected)
                XCTAssertEqual(a.fired, b.fired)
                XCTAssertEqual(selected(a.chart, i, stamp), selected(b.chart, i, stamp))
            }
            for log in [false, true] {
                func measure(_ f: (Date) -> Readout) -> (microseconds: Double, checksum: Int) {
                    var sum = 0
                    let start = DispatchTime.now().uptimeNanoseconds
                    for i in 0..<16 {
                        let stamp = time(i)
                        let read = f(stamp)
                        sum += read.chart.buckets[i % read.chart.buckets.count].runs + read.detected + read.fired
                        if log { sum += selected(read.chart, i, stamp).count }
                    }
                    return (Double(DispatchTime.now().uptimeNanoseconds - start) / 16_000, sum)
                }
                var oldTimes = [Double](), newTimes = [Double]()
                for turn in 0..<31 {
                    let results = turn % 2 == 0 ? (measure(old), measure(new)) : (measure(new), measure(old))
                    XCTAssertEqual(results.0.checksum, results.1.checksum)
                    oldTimes.append((turn % 2 == 0 ? results.0 : results.1).microseconds)
                    newTimes.append((turn % 2 == 0 ? results.1 : results.0).microseconds)
                }
                oldTimes.sort()
                newTimes.sort()
                print("AOM811_SCRUB log=\(log) n=\(count) pairs=31 moves=16 p50_before_us=\(oldTimes[15]) p50_after_us=\(newTimes[15]) ratio=\(oldTimes[15]/newTimes[15]) p95_before_us=\(oldTimes[29]) p95_after_us=\(newTimes[29])")
            }
        }
    }
}
