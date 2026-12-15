import XCTest
@testable import AllOfMacOS

final class CalendarAxisTests: XCTestCase {
    func testScrubbingAndOutOfOrderEventsUseTheSameHalfOpenBoundaries() {
        let dates = (0...8).map { Date(timeIntervalSince1970: Double($0)) }
        let axis = AOMCalendarAxis(starts: [dates[1], dates[4], dates[5]], end: dates[8])
        XCTAssertNil(axis.index(of: dates[0]))
        XCTAssertNil(axis.index(of: dates[8]))
        XCTAssertEqual(axis.index(of: dates[5], near: 1), 2)
        XCTAssertEqual(axis.index(of: dates[3], near: 2), 0)
        XCTAssertEqual(axis.index(of: dates[4], near: -1), 1)
        XCTAssertEqual(axis.index(of: dates[1], near: Int.max), 0)
        XCTAssertEqual(axis.counts(dates.reversed()), [3, 1, 3])
        XCTAssertEqual(axis.counts([dates[2], dates[7], dates[2], dates[1]]), [3, 0, 1])
        XCTAssertEqual(AOMCalendarAxis(starts: [], end: dates[8]).counts(dates), [])
    }

    func testOneLocalDayCanContainTwentyThreeOrTwentyFiveHours() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let first = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: month, day: day)))
            let second = try XCTUnwrap(cal.date(byAdding: .day, value: 1, to: first))
            let end = try XCTUnwrap(cal.date(byAdding: .day, value: 2, to: first))
            let axis = AOMCalendarAxis(starts: [first, second], end: end)
            let events = (0...50).map { first.addingTimeInterval(Double($0) * 3600) }
            XCTAssertEqual(axis.counts(events), [hours, 24])
            XCTAssertEqual(axis.counts(events.reversed()), [hours, 24])
        }
    }
}
