import XCTest
@testable import AOMCore

final class FocusCalendar913Tests: XCTestCase {
    func testMissingMidnightDoesNotShiftOtherDaysOrLoseAnEarlyRound() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        func local(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2018, month: 11, day: day, hour: hour, minute: 30)))
        }
        // Nov 4 started at 01:00. Nov 3 and Nov 5 both started at 00:00.
        let rounds = try [FocusNote(ended: local(3, 0), minutes: 25, text: ""),
                          FocusNote(ended: local(5, 0), minutes: 15, text: "")]
        let now = try local(5, 10)
        let days = FocusWeek.days(rounds, now: now, calendar: calendar)
        XCTAssertEqual(days.suffix(3).map(\.minutes), [25, 0, 15])
        XCTAssertEqual(days.reduce(0) { $0 + $1.minutes }, FocusWeek.summary(rounds, now: now, calendar: calendar).minutes)
        let skipped = try local(4, 10)
        let earlier = try XCTUnwrap(calendar.date(from: DateComponents(year: 2018, month: 10, day: 29, hour: 0, minute: 30)))
        let first = FocusNote(ended: earlier, minutes: 10, text: "")
        XCTAssertEqual(FocusWeek.summary([first], now: skipped, calendar: calendar).minutes, 10)
        XCTAssertEqual(FocusWeek.days(rounds, now: skipped, calendar: calendar).dropLast().last?.minutes, 25)
        XCTAssertEqual(FocusWeek.summary(rounds, now: skipped, calendar: calendar).minutes, 25)
    }
}
