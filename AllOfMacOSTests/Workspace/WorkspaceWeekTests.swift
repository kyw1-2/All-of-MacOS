import XCTest
@testable import AllOfMacOS

@MainActor
final class WorkspaceWeekTests: XCTestCase {
    func testLocalDaysSurviveDSTBothWaysAndMissingMidnight() throws {
        let cache = WorkspaceWeekCache()
        for (zone, year, month, day, hours) in [
            ("America/Los_Angeles", 2026, 3, 8, 23),
            ("America/Los_Angeles", 2026, 11, 1, 25),
            ("America/Sao_Paulo", 2018, 11, 4, 23)
        ] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
            let start = calendar.startOfDay(for: noon)
            let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: noon))
            let end = calendar.startOfDay(for: tomorrow)
            XCTAssertEqual(end.timeIntervalSince(start), Double(hours * 3600))
            let first = calendar.startOfDay(for: try XCTUnwrap(calendar.date(byAdding: .day, value: -6, to: noon)))
            let dates = [end, first, end.addingTimeInterval(-1), first.addingTimeInterval(-1),
                         start, start.addingTimeInterval(-1), start]
            let days = cache.days(actions: dates, captures: [end], copies: [start], now: noon, calendar: calendar)
            XCTAssertEqual(days.map(\.actions), [1, 0, 0, 0, 0, 1, 3], zone)
            XCTAssertEqual(days.map(\.captures).reduce(0, +), 0)
            XCTAssertEqual(days.last?.copies, 1)
            XCTAssertEqual(days.first?.date, first)
            XCTAssertEqual(days.last?.date, start)
            let rolled = cache.days(actions: dates, captures: [end], copies: [start], now: end, calendar: calendar)
            XCTAssertEqual(rolled.last?.actions, 1)
            XCTAssertEqual(rolled.last?.captures, 1)
            XCTAssertEqual(rolled.dropLast().last?.actions, 3)
        }
    }

    func testFirstCopySparklineAndLastCopyTotalsNeverReplaceEachOther() throws {
        let cache = WorkspaceWeekCache()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let now = Date(timeIntervalSinceReferenceDate: 790_000_000)
        let previous = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: now))
        let created = [previous, previous, now]
        let copied = [previous, now, now]
        let dates = [now, previous]
        let rows = cache.days(actions: dates, captures: [now], copies: copied, now: now, calendar: calendar)
        XCTAssertEqual(rows.last?.copies, 2)
        XCTAssertEqual(cache.counts(.created, dates: created, now: now, calendar: calendar),
                       [0, 0, 0, 0, 0, 2, 1])
        XCTAssertEqual(cache.counts(.actions, dates: dates, now: now, calendar: calendar), rows.map(\.actions))
        XCTAssertEqual(cache.days(actions: dates, captures: [now], copies: copied, now: now, calendar: calendar), rows)
        XCTAssertEqual(cache.counts(.captures, dates: [previous], now: now, calendar: calendar).last, 0)
        let next = cache.days(actions: dates, captures: [previous], copies: copied, now: now, calendar: calendar)
        XCTAssertEqual(next.last?.captures, 0)
        XCTAssertEqual(next.dropLast().last?.captures, 1)
        XCTAssertEqual(next.map(\.copies), rows.map(\.copies))
        XCTAssertEqual(next.map(\.actions), rows.map(\.actions))
    }
}
