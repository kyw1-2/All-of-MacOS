import XCTest
@testable import AllOfMacOS

@MainActor
final class InstrumentReadoutTests: XCTestCase {
    func testBusiestIntervalOpensTheLatestTieAndUsesOnlyRetainedRuns() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_800_001_800)
        let events = [
            GestureEvent(gesture: "older", timestamp: now.addingTimeInterval(-7_200), fired: true),
            GestureEvent(gesture: "input", timestamp: now.addingTimeInterval(-7_200), fired: false),
            GestureEvent(gesture: "newer", timestamp: now.addingTimeInterval(-3_600), fired: true),
            GestureEvent(gesture: "future", timestamp: now.addingTimeInterval(1), fired: true)
        ]
        let series = StatisticsView.activitySeries(events: events, period: .day, now: now, calendar: calendar)
        let start = series.busiest?.start
        XCTAssertEqual(start, calendar.dateInterval(of: .hour, for: events[2].timestamp)?.start)
        let log = AOMActivityLog.events(events, now: now, within: 86_400, bucketStart: start,
                                        hourly: true, runsOnly: true, calendar: calendar, bucketUnit: series.unit)
        XCTAssertEqual(log.map(\.gesture), ["newer"])
        XCTAssertEqual(series.busiest?.runs, 1)
        XCTAssertNil(StatisticsView.activitySeries(events: [events[1]], period: .day, now: now,
                                                  calendar: calendar).busiest)
    }

    func testChartExpandsToIncludeAllReadingsAndReportsASingleSampleHonestly() {
        let now = SystemCPUChart.Point(secondsAgo: 0, percent: 19.7, run: 1)
        func span(_ age: Double) -> TimeInterval {
            let oldest = SystemCPUChart.Point(secondsAgo: -age, percent: 90, run: 0)
            return SystemCPUChart.visibleSpan([oldest, now])
        }
        XCTAssertEqual(span(14), 15)
        XCTAssertEqual(span(15.1), 30)
        XCTAssertEqual(span(30), 30)
        XCTAssertEqual(span(30.1), 60)
        XCTAssertEqual(span(60), 60)
        XCTAssertEqual(SystemCPUChart.accessibilityLabel([now]), "Processor: one reading, 20 %")
    }

    func testEachStarterShowsAnActualWindowPositionInItsSet() {
        let sets = CustomSnapZone.Collection.allCases
        XCTAssertEqual(Set(sets.map { $0.previewLayout.rawValue }).count, sets.count)
        for set in sets {
            XCTAssertTrue(set.layouts.contains(set.previewLayout))
            XCTAssertNotEqual(set.previewLayout, .nextDisplay)
        }
    }
}
