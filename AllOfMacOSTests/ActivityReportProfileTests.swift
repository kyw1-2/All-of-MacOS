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
