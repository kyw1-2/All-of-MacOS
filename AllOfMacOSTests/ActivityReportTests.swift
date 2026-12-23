import XCTest
@testable import AllOfMacOS

final class ActivityReportTests: XCTestCase {
    private var utc: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    func testSameInputWithTwoAutomationsKeepsSeparateHistoricalNamesAndIDs() throws {
        let a = UUID(), b = UUID()
        let now = Date(timeIntervalSince1970: 1_800_003_600)
        func entry(_ age: TimeInterval, _ id: UUID?, _ name: String?, fired: Bool = true) -> GestureEvent {
            GestureEvent(gesture: "⌘K", timestamp: now.addingTimeInterval(-age), fired: fired, triggerID: id, triggerName: name)
        }
        let groups = AOMActivityLog.days([
            entry(0, a, "Search"), entry(1, a, "Search"), entry(2, b, "Search"),
            entry(3, b, "Lookup"), entry(4, b, "Lookup", fired: false),
            entry(5, nil, nil), entry(6, nil, nil)
        ], calendar: utc)
        XCTAssertEqual(groups.count, 1)
        let lines = try XCTUnwrap(groups.first?.lines)
        XCTAssertEqual(lines.map(\.count), [2, 1, 1, 1, 2])
        XCTAssertEqual(lines.map(\.triggerID), [a, b, b, b, nil])
        XCTAssertEqual(lines.map(\.title), ["Search", "Search", "Lookup", "⌘K", "⌘K"])
        XCTAssertEqual(lines.map(\.detail), ["⌘K", "⌘K", "⌘K", nil, nil])
        XCTAssertEqual(lines.map(\.status), ["Ran", "Ran", "Ran", "Detected", "Ran"])
    }

    @MainActor func testFindSearchesRetainedEventsBeforeApplyingTheVisibleCap() throws {
        let now = Date(timeIntervalSince1970: 1_800_003_600)
        let earlier = GestureEvent(gesture: "⌥E", timestamp: now.addingTimeInterval(-500), fired: true,
                                   triggerID: UUID(), triggerName: "정리 Work")
        let latest = (0...AOMActivityLog.limit).map { n in
            GestureEvent(gesture: "Click", timestamp: now.addingTimeInterval(-Double(n)), fired: true)
        }.reversed()
        let stats = GestureStatistics(testEvents: [earlier] + Array(latest))
        let projection = StatisticsView.ActivityProjection()
        let snapshot = projection.read(stats, period: .week, now: now, includesBreakdown: false, calendar: utc)
        let bar = try XCTUnwrap(snapshot.series.busiest?.start)
        func find(_ query: String) -> [GestureEvent] {
            projection.log(stats, snapshot: snapshot, period: .week, now: now, bucketStart: bar,
                           runsOnly: true, calendar: utc, query: query)
        }
        let initial = find("")
        XCTAssertEqual(initial.count, AOMActivityLog.limit)
        XCTAssertFalse(initial.contains(earlier))
        XCTAssertEqual(find(" 정리 "), [earlier])
        XCTAssertEqual(find("work"), [earlier])
        XCTAssertEqual(find("⌥E"), [earlier])
        XCTAssertTrue(find("missing").isEmpty)
        XCTAssertEqual(find("   "), initial)
        XCTAssertEqual(find(""), initial)
        XCTAssertEqual(snapshot.series.total, AOMActivityLog.limit + 2)
        stats.reset()
        XCTAssertTrue(find("정리").isEmpty)
    }

    func testEventFindNeverWidensThePeriodBarOrType() {
        let now = Date(timeIntervalSince1970: 1_800_003_600)
        func item(_ age: TimeInterval, fired: Bool = true) -> GestureEvent {
            GestureEvent(gesture: "Wheel", timestamp: now.addingTimeInterval(-age), fired: fired, triggerName: "Mac")
        }
        let history = [item(86400), item(180), item(10), item(0, fired: false), item(-1)]
        func find(_ query: String, runsOnly: Bool) -> [GestureEvent] {
            AOMActivityLog.events(history, now: now, within: 60, bucketStart: now,
                                  hourly: false, runsOnly: runsOnly, calendar: utc, query: query)
        }
        XCTAssertEqual(find("wheel", runsOnly: true), [item(10)])
        XCTAssertEqual(find("wheel", runsOnly: false), [item(0, fired: false), item(10)])
        XCTAssertEqual(find("Mac", runsOnly: false), [item(10)], "A detection hides its run name")
        XCTAssertTrue(AOMActivityLog.events(history, now: now, within: 60,
                                            bucketStart: now.addingTimeInterval(-86400), hourly: false,
                                            runsOnly: false, calendar: utc, query: "Wheel").isEmpty)
    }

    @MainActor func testNoRecentRunsCanStillRevealDetectedInputsOrLifetimeTotals() {
        typealias Route = StatisticsView.EmptyRoute
        XCTAssertEqual(Route(hasInputs: true, olderRuns: true), .inputs)
        XCTAssertEqual(Route(hasInputs: true, olderRuns: false), .inputs)
        XCTAssertEqual(Route(hasInputs: false, olderRuns: true), .totals)
        XCTAssertEqual(Route(hasInputs: false, olderRuns: false), .automation)
    }

    @MainActor func testMostUsedInputNeverPicksAnArbitraryAutomation() {
        let input = TriggerInput.keyboardShortcut(KeyboardShortcut(keyCode: 17, modifiers: .option))
        let one = Trigger(name: "One", input: input)
        let two = Trigger(name: "Two", input: input)
        let name = input.displayName
        XCTAssertEqual(StatisticsView.uniqueOwner(of: name, among: [one])?.id, one.id)
        XCTAssertNil(StatisticsView.uniqueOwner(of: name, among: [one, two]))
        XCTAssertNil(StatisticsView.uniqueOwner(of: name, among: []))
    }

    func testAxisTicksStayInsideTheirOwnSampledBinsAndSeparateRepeatedHours() throws {
        var local = utc
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        let now = start.addingTimeInterval(20 * 3_600)
        let history = [GestureEvent(gesture: "Tap", timestamp: now, fired: true)]
        let day = StatisticsView.activitySeries(events: history, period: .day, now: now, calendar: local)
        let before = start.addingTimeInterval(3_600)
        let after = start.addingTimeInterval(7_200)
        XCTAssertEqual(day.repeatedHourSuffix(before, calendar: local), " GMT−7")
        XCTAssertEqual(day.repeatedHourSuffix(after, calendar: local), " GMT−8")
        XCTAssertEqual(day.repeatedHourSuffix(start, calendar: local), "")
        for period in [StatisticsView.Period.day, .week] {
            let series = StatisticsView.activitySeries(events: history, period: period, now: now, calendar: local)
            let starts = series.axisDates(limit: 6)
            let ticks = series.axisTicks(limit: 6, calendar: local)
            XCTAssertEqual(starts.count, ticks.count)
            for (start, tick) in zip(starts, ticks) {
                let interval = try XCTUnwrap(local.dateInterval(of: series.unit, for: tick))
                XCTAssertEqual(start, interval.start)
                XCTAssertEqual(tick.timeIntervalSince(start), interval.duration / 2)
            }
        }
    }

    func testAxisIncludesLatestDayForAnyNumberOfBars() {
        let now = Date(timeIntervalSince1970: 1_800_001_800)
        let events = [GestureEvent(gesture: "Key", timestamp: now, fired: true)]
        for period in [StatisticsView.Period.week, .day, .all] {
            let series = StatisticsView.activitySeries(events: events, period: period, now: now, calendar: utc)
            for count in 1...10 {
                let dates = series.axisDates(limit: count)
                XCTAssertEqual(dates.count, min(count, series.buckets.count))
                XCTAssertEqual(Set(dates).count, dates.count)
                XCTAssertEqual(dates.last, series.buckets.last?.start)
                if count > 1 { XCTAssertEqual(dates.first, series.buckets.first?.start) }
            }
            XCTAssertEqual(series.axisDates(limit: 0), [])
        }
    }

    func testCalendarRunsHonorExactEdgesReentryAndUnorderedInputs() {
        let now = Date(timeIntervalSince1970: 1_800_001_800)
        let times: [TimeInterval] = [-86401, -86400, -1430, -1801, -1800, -1, 0, 1, -5000, -86000]
        let events = times.enumerated().map { index, time in
            GestureEvent(gesture: "Key", timestamp: now.addingTimeInterval(time), fired: index != 5)
        }
        assertMatchesIndependentCounts(events: events, period: .day, now: now, calendar: utc)
        assertMatchesIndependentCounts(events: events, period: .week, now: now, calendar: utc)
        assertMatchesIndependentCounts(events: events, period: .all, now: now, calendar: utc)
    }

    func testSpringForwardAndRepeatedFallHoursStaySeparate() throws {
        var local = utc
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let parser = ISO8601DateFormatter()
        for date in ["2026-11-01T11:30:00Z", "2026-03-08T12:30:00Z"] {
            let now = try XCTUnwrap(parser.date(from: date))
            let events = stride(from: -86_401, through: 1, by: 90).map {
                GestureEvent(gesture: "Tap", timestamp: now.addingTimeInterval(Double($0)), fired: true)
            }
            assertMatchesIndependentCounts(events: events, period: .day, now: now, calendar: local)
            assertMatchesIndependentCounts(events: events, period: .week, now: now, calendar: local)
        }
    }

    func testMonthAndYearBoundariesAndAnEmptyLog() {
        let now = Date(timeIntervalSince1970: 1_800_001_800)
        let history = (0...1000).map {
            GestureEvent(gesture: "Click", timestamp: now.addingTimeInterval(-Double($0) * 86_400), fired: true)
        }
        for count in [0, 1, 90, 1001] {
            assertMatchesIndependentCounts(events: Array(history.prefix(count)), period: .all, now: now, calendar: utc)
        }
    }

    @MainActor func testScrubbingUsesOneProjectionUntilAnExactTimeBoundary() {
        let now = Date(timeIntervalSince1970: 1_800_001_800)
        let stats = GestureStatistics(testEvents: [
            GestureEvent(gesture: "old", timestamp: now.addingTimeInterval(-86_390), fired: true),
            GestureEvent(gesture: "future", timestamp: now.addingTimeInterval(30), fired: true),
            GestureEvent(gesture: "input", timestamp: now, fired: false)
        ])
        let projection = StatisticsView.ActivityProjection()
        func read(_ advance: TimeInterval) -> StatisticsView.ActivityProjection.Snapshot {
            projection.read(stats, period: .day, now: now.addingTimeInterval(advance), includesBreakdown: false, calendar: utc)
        }
        let initial = read(0)
        XCTAssertEqual(initial.figures.detected, 1)
        XCTAssertEqual(initial.series.total, 1)
        XCTAssertTrue(read(9.99) === initial)
        XCTAssertEqual(read(10).series.total, 1, "the rolling period includes the exact boundary")
        XCTAssertEqual(read(10.01).series.total, 0)
        XCTAssertEqual(read(30).series.total, 1, "a future event entered the window without a write")
        XCTAssertEqual(read(29).series.total, 0, "the clock moved back")
        XCTAssertEqual(read(-1).figures.detected, 0)
    }

    @MainActor func testProjectionExpiresOnCalendarPeriodAndDetailChanges() throws {
        let now = Date(timeIntervalSince1970: 1_800_001_800)
        let stats = GestureStatistics(testEvents: [GestureEvent(gesture: "Key", timestamp: now, fired: true)])
        let projection = StatisticsView.ActivityProjection()
        let first = projection.read(stats, period: .day, now: now, includesBreakdown: false, calendar: utc)
        let edge = try XCTUnwrap(utc.dateInterval(of: .hour, for: now)).end
        let next = projection.read(stats, period: .day, now: edge, includesBreakdown: false, calendar: utc)
        XCTAssertNotEqual(next.series.buckets.last?.start, first.series.buckets.last?.start)
        var alternate = utc
        alternate.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 19_800))
        let other = projection.read(stats, period: .day, now: edge, includesBreakdown: false, calendar: alternate)
        XCTAssertNotEqual(other.series.buckets.last?.start, next.series.buckets.last?.start)
        let weekly = projection.read(stats, period: .week, now: edge, includesBreakdown: false, calendar: alternate)
        XCTAssertEqual(weekly.series.unit, .day)
        XCTAssertTrue(weekly.figures.entries.isEmpty)
        let expanded = projection.read(stats, period: .week, now: edge, includesBreakdown: true, calendar: alternate)
        XCTAssertEqual(expanded.figures.entries.map(\.gesture), ["Key"])
        XCTAssertEqual(expanded.figures.fired, 1)
    }

    @MainActor func testRevisitedBarsKeepFiltersAndGenerationSeparate() throws {
        let now = utc.startOfDay(for: Date(timeIntervalSince1970: 1_800_001_800)).addingTimeInterval(54_000)
        let history = (0..<256).map { index in
            GestureEvent(gesture: "Event \(index)", timestamp: now.addingTimeInterval(-Double(255 - index) * 90),
                         fired: index.isMultiple(of: 2))
        }
        let stats = GestureStatistics(testEvents: history)
        let projection = StatisticsView.ActivityProjection()
        let snapshot = projection.read(stats, period: .week, now: now, includesBreakdown: false, calendar: utc)
        let busy = try XCTUnwrap(snapshot.series.busiest?.start)
        let empty = try XCTUnwrap(snapshot.series.buckets.first?.start)
        func read(_ date: Date?, _ runs: Bool) -> [GestureEvent] {
            projection.log(stats, snapshot: snapshot, period: .week, now: now, bucketStart: date,
                           runsOnly: runs, calendar: utc)
        }
        for _ in 0..<3 {
            XCTAssertTrue(read(empty, true).isEmpty)
            XCTAssertEqual(read(nil, true), Array(history.reversed().filter(\.fired).prefix(AOMActivityLog.limit)))
            XCTAssertEqual(read(busy, true), Array(history.reversed().filter(\.fired).prefix(AOMActivityLog.limit)))
            XCTAssertEqual(read(busy, false), Array(history.reversed().prefix(AOMActivityLog.limit)))
        }
        stats.reset()
        XCTAssertTrue(read(busy, false).isEmpty, "A late redraw cannot dereference offsets from before reset")
    }

    @MainActor func testFullHistoryReplacementAndResetCannotServeAStaleChart() {
        let stamp = Date().addingTimeInterval(-60)
        let now = stamp.addingTimeInterval(90)
        let stats = GestureStatistics(testEvents: (0..<GestureStatistics.recentEventLimit).map { index in
            GestureEvent(gesture: "Key", timestamp: stamp, fired: index == 0)
        })
        let projection = StatisticsView.ActivityProjection()
        func read() -> StatisticsView.ActivityProjection.Snapshot {
            projection.read(stats, period: .week, now: now, includesBreakdown: false, calendar: utc)
        }
        let initial = read()
        XCTAssertTrue(initial.partial)
        XCTAssertEqual(initial.series.total, 1)
        stats.recordDetection("Key")
        XCTAssertEqual(stats.events.count, GestureStatistics.recentEventLimit)
        XCTAssertEqual(read().series.total, 0, "a detection displaced the only recorded run")
        stats.recordFire("Key")
        XCTAssertEqual(read().series.total, 1)
        stats.reset()
        XCTAssertEqual(read().figures.fired, 0)
        XCTAssertEqual(read().figures.detected, 0)
        XCTAssertFalse(read().partial)
    }

    private func assertMatchesIndependentCounts(events: [GestureEvent], period: StatisticsView.Period, now: Date, calendar: Calendar,
                                                file: StaticString = #filePath, line: UInt = #line) {
        let result = StatisticsView.activitySeries(events: events, period: period, now: now, calendar: calendar)
        let start = period.interval.map { now.addingTimeInterval(-$0) } ?? .distantPast
        var expected: [Date: Int] = [:]
        for event in events where event.fired && (start...now).contains(event.timestamp) {
            if let bin = calendar.dateInterval(of: result.unit, for: event.timestamp) {
                expected[bin.start, default: 0] += 1
            }
        }
        let actual = result.buckets.filter { $0.runs > 0 }.map { ($0.start, $0.runs) }
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: actual), expected, file: file, line: line)
        XCTAssertEqual(result.total, expected.values.reduce(0, +), file: file, line: line)
    }

    /// 12-12: All Time and the inputs of More Numbers are worked out once until something changes them.
    @MainActor func testAllTimeAndTheBreakdownAreKeptUntilSomethingChangesThem() {
        let now = Date(timeIntervalSince1970: 1_800_001_800)
        let stats = GestureStatistics(testEvents: [
            GestureEvent(gesture: "Tap", timestamp: now.addingTimeInterval(-86_390), fired: true),
            GestureEvent(gesture: "Key", timestamp: now, fired: false),
            GestureEvent(gesture: "Later", timestamp: now.addingTimeInterval(600), fired: true)
        ])
        let projection = StatisticsView.ActivityProjection()
        func read(_ advance: TimeInterval, _ period: StatisticsView.Period = .all, breakdown: Bool = true) -> StatisticsView.ActivityProjection.Snapshot {
            projection.read(stats, period: period, now: now.addingTimeInterval(advance), includesBreakdown: breakdown, calendar: utc)
        }
        let first = read(0)
        XCTAssertEqual(first.series.unit, .hour)
        XCTAssertEqual(Set(first.figures.entries.map(\.gesture)), ["Tap", "Key", "Later"])
        XCTAssertTrue(read(9) === first)
        XCTAssertTrue(read(9, breakdown: false) === first, "what has the inputs serves the page without them too")
        XCTAssertEqual(read(11).series.unit, .day, "the history is longer than a day now")
        let before = read(599)
        XCTAssertFalse(read(600) === before, "an event of the future is due")
        XCTAssertEqual(read(600).series.total, 2)
        let week = read(600, .week)
        XCTAssertTrue(read(601, .week) === week)
        let folded = read(601, .day, breakdown: false)
        XCTAssertFalse(read(601, .day) === folded, "opening More Numbers needs the inputs")
        stats.recordDetection("Key")
        XCTAssertFalse(read(601, .week) === week)
    }
}
