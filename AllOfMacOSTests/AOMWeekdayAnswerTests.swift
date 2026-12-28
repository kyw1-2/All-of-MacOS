import Foundation
import XCTest
@testable import AOMCore

final class AOMWeekdayAnswerTests: XCTestCase {
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return cal
    }()

    private func date(_ month: Int, _ day: Int, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 22))!
    }

    private func answer(_ text: String, on day: Date? = nil) -> AOMWorldAnswer? {
        AOMWeekdayAnswer.answer(text, now: day ?? date(1, 9), calendar: calendar, locale: Locale(identifier: "en_US"))
    }

    func testForwardPhrases() throws {
        for query in ["평일 5일 후", "평일 5일 뒤", "영업일 5일 후", "5 weekdays from now", "5 weekdays from today",
                      " IN  5  BUSINESS DAYS "] {
            let value = try XCTUnwrap(answer(query), query)
            XCTAssertEqual(value.copy, "2026-01-16")
            XCTAssertTrue(value.subtitle.contains("Weekends skipped, holidays not"))
            XCTAssertEqual(value.kind, .date)
        }
    }

    func testEarlierAndWeekendOrigins() {
        XCTAssertEqual(answer("평일 5일 전")?.copy, "2026-01-02")
        XCTAssertEqual(answer("3 weekdays ago")?.copy, "2026-01-06")
        for start in [date(1, 10), date(1, 11)] {
            XCTAssertEqual(answer("in 1 business day", on: start)?.copy, "2026-01-12")
            XCTAssertEqual(answer("1 weekday ago", on: start)?.copy, "2026-01-09")
            XCTAssertEqual(answer("평일 5일 뒤", on: start)?.copy, "2026-01-16")
        }
    }

    func testDeadlineIncludesTargetButNotToday() throws {
        for query in ["weekdays until 1/15", "1월 15일까지 평일", "2026년 1월 15일까지 평일", "weekdays until 2026-01-15"] {
            let result = try XCTUnwrap(answer(query))
            XCTAssertEqual(result.copy, "4")
            XCTAssertTrue(result.subtitle.contains("Weekends skipped, holidays not"))
        }
        XCTAssertEqual(answer("weekdays until 1/9")?.copy, "0")
        XCTAssertEqual(answer("weekdays until 1/11")?.copy, "0")
        XCTAssertEqual(answer("weekdays until 1/12", on: date(1, 10))?.copy, "1")
        XCTAssertEqual(answer("weekdays until 1/1", on: date(12, 31))?.copy, "1")
        XCTAssertNil(answer("weekdays until 2025-01-01"))
    }

    func testDaylightSavingLeapYearAndHolidays() {
        XCTAssertEqual(answer("평일 1일 후", on: date(3, 6))?.copy, "2026-03-09")
        XCTAssertEqual(answer("weekdays until 11/2", on: date(10, 30))?.copy, "1")
        XCTAssertEqual(answer("평일 1일 후", on: date(2, 28, year: 2024))?.copy, "2024-02-29")
        XCTAssertEqual(answer("평일 1일 후", on: date(12, 24))?.copy, "2026-12-25")
        XCTAssertEqual(answer("평일 0일 후")?.copy, "2026-01-09")
    }

    func testArithmeticAgainstShortCalendarWalk() throws {
        for start in 1...7 {
            let day = date(3, start)
            for direction in [-1, 1] {
                var expected = calendar.startOfDay(for: day)
                for n in 1...20 {
                    repeat { expected = try XCTUnwrap(calendar.date(byAdding: .day, value: direction, to: expected)) }
                    while [1, 7].contains(calendar.component(.weekday, from: expected))
                    XCTAssertEqual(AOMWeekdayAnswer.offset(from: day, by: n * direction, calendar: calendar), expected)
                    if direction > 0 { XCTAssertEqual(AOMWeekdayAnswer.count(from: day, until: expected, calendar: calendar), n) }
                }
            }
        }
    }

    func testLimitsAndUnrelatedQueries() throws {
        for query in ["5 days from now", "in 3 weeks", "days until 1/15", "1월 15일까지", "100일 후", "3pm pst in seoul",
                      "평일 3일 후 회의", "평일 -1일 후", "weekdays until 2/30", "weekdays until 1/15/", "13월 2일까지 평일",
                      "in 100001 weekdays", String(repeating: " ", count: 200) + "평일 1일 후"] { XCTAssertNil(answer(query), query) }
        let day = date(1, 11), max = AOMWeekdayAnswer.maximumWeekdays
        XCTAssertNil(AOMWeekdayAnswer.offset(from: day, by: .min, calendar: calendar))
        XCTAssertNil(AOMWeekdayAnswer.offset(from: day, by: max + 1, calendar: calendar))
        let end = try XCTUnwrap(AOMWeekdayAnswer.offset(from: day, by: max, calendar: calendar))
        XCTAssertEqual(AOMWeekdayAnswer.count(from: day, until: end, calendar: calendar), max)
        let beyond = try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: end))
        XCTAssertNil(AOMWeekdayAnswer.count(from: day, until: beyond, calendar: calendar))
    }
}
