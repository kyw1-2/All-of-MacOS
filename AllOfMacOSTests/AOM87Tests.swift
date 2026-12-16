import XCTest
@testable import AOMCore

/// 8.7: the launcher answers ported from the unreleased 8.5 branch — time
/// zones, day counts, currencies and Focus session lengths. Closed grammars:
/// anything else stays an ordinary search.
final class AOM87Tests: XCTestCase {
    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let posix = Locale(identifier: "en_US_POSIX")

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoul
        return calendar
    }

    /// 2026-12-16 12:00 in Seoul.
    private var noon: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))!
    }

    func testFocusSessionLengths() {
        XCTAssertEqual(KeepAwakeDurationQuery.focusMinutes("focus 50m"), 50)
        XCTAssertEqual(KeepAwakeDurationQuery.focusMinutes("집중 1시간"), 60)
        XCTAssertEqual(KeepAwakeDurationQuery.focusMinutes("pomodoro 25"), 25)
        XCTAssertEqual(KeepAwakeDurationQuery.focusMinutes("Focus Session 1h30m"), 90)
        XCTAssertNil(KeepAwakeDurationQuery.focusMinutes("focus"))
        XCTAssertNil(KeepAwakeDurationQuery.focusMinutes("focus mode settings"))
        XCTAssertNil(KeepAwakeDurationQuery.focusMinutes("awake 50m"))
    }

    func testTimeZones() {
        XCTAssertEqual(AOMWorldClock.zone(named: "tokyo")?.identifier, "Asia/Tokyo")
        XCTAssertEqual(AOMWorldClock.zone(named: "도쿄")?.identifier, "Asia/Tokyo")
        XCTAssertEqual(AOMWorldClock.zone(named: "new york")?.identifier, "America/New_York")
        let now = AOMWorldClock.answer("time in tokyo", now: noon, here: seoul, locale: posix)
        XCTAssertEqual(now?.kind, .time)
        XCTAssertNotNil(AOMWorldClock.answer("도쿄 시간", now: noon, here: seoul, locale: posix))
        // Seoul and Tokyo share an offset: 3 PM here is 3 PM there.
        let converted = AOMWorldClock.answer("3pm in tokyo", now: noon, here: seoul, locale: posix)
        XCTAssertEqual(converted?.kind, .time)
        XCTAssertTrue(converted?.title.hasPrefix("3:00") == true, converted?.title ?? "nil")
        XCTAssertNil(AOMWorldClock.answer("notes in est", now: noon, here: seoul, locale: posix))
        XCTAssertNil(AOMWorldClock.answer("safari", now: noon, here: seoul, locale: posix))
    }

    func testDayCounts() {
        let until = AOMDateMath.answer("days until 2027-01-01", now: noon, calendar: calendar, locale: posix)
        XCTAssertEqual(until?.copy, "16")
        XCTAssertEqual(until?.kind, .date)
        XCTAssertEqual(AOMDateMath.answer("크리스마스까지", now: noon, calendar: calendar, locale: posix)?.copy, "9")
        XCTAssertEqual(AOMDateMath.answer("100일 후", now: noon, calendar: calendar, locale: posix)?.copy, "2027-03-26")
        XCTAssertEqual(AOMDateMath.answer("today + 30 days", now: noon, calendar: calendar, locale: posix)?.copy, "2027-01-15")
        XCTAssertNil(AOMDateMath.answer("2 days", now: noon, calendar: calendar, locale: posix))
        XCTAssertNil(AOMDateMath.answer("calendar", now: noon, calendar: calendar, locale: posix))
    }

    func testCurrencyParsing() {
        let known: Set<String> = ["USD", "KRW", "JPY", "EUR"]
        let first = AOMCurrency.parse("100 usd in krw", known: known)
        XCTAssertEqual(first?.amount, 100)
        XCTAssertEqual(first?.from, "USD")
        XCTAssertEqual(first?.to, "KRW")
        let won = AOMCurrency.parse("10만원 to usd", known: known)
        XCTAssertEqual(won?.amount, 100_000)
        XCTAssertEqual(won?.from, "KRW")
        XCTAssertEqual(won?.to, "USD")
        let bare = AOMCurrency.parse("$100", known: known)
        XCTAssertEqual(bare?.from, "USD")
        XCTAssertNil(bare?.to)
        XCTAssertNil(AOMCurrency.parse("100 gbp", known: known), "a code without rates is not money")
        XCTAssertNil(AOMCurrency.parse("hello world", known: known))
        XCTAssertNil(AOMCurrency.parse("100", known: known))
    }

    func testCurrencyConversionFromECBRates() throws {
        let xml = """
        <Cube><Cube time='2026-12-16'><Cube currency='USD' rate='1.10'/><Cube currency='KRW' rate='1500.00'/></Cube></Cube>
        """
        let rates = AOMCurrency.rates(fromECB: Data(xml.utf8))
        XCTAssertEqual(rates["EUR"], 1)
        XCTAssertEqual(rates["USD"], 1.10)
        XCTAssertEqual(rates["KRW"], 1500)
        XCTAssertTrue(AOMCurrency.rates(fromECB: Data("<html>error</html>".utf8)).isEmpty)
        let request = try XCTUnwrap(AOMCurrency.parse("110 usd in krw", known: Set(rates.keys)))
        XCTAssertEqual(try XCTUnwrap(AOMCurrency.convert(request, to: "KRW", rates: rates)), 150_000, accuracy: 0.001)
        let answer = AOMCurrency.answer(request, home: "KRW", rates: rates, date: "2026-12-16", locale: posix)
        XCTAssertEqual(answer?.copy, "150000")
        XCTAssertEqual(answer?.kind, .currency)
    }
}
