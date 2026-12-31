@testable import AllOfMacOS
import XCTest

@MainActor
final class AOM916DayPickerTests: XCTestCase {
    func testAPickedDayKeepsTheTimeAndIsNeverInThePast() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        func at(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute)))
        }
        let now = try at(1, 10, 15), kept = try at(1, 11, 9, 30)
        XCTAssertEqual(AOMDayPicker.moved(kept, to: try at(2, 3), today: now, calendar: calendar), try at(2, 3, 9, 30))
        XCTAssertEqual(AOMDayPicker.moved(kept, to: try at(1, 10), today: now, calendar: calendar), try at(1, 10, 9, 30), "today can be picked; its time is checked by the button")
        XCTAssertNil(AOMDayPicker.moved(kept, to: try at(1, 9), today: now, calendar: calendar))
    }
}
