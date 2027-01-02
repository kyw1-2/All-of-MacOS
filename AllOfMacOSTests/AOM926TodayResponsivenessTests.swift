import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.26 follow-up: Today's cheap checks match what it draws, the work history
/// is cut to the window it can show before it is mapped, and the page doesn't
/// subscribe to a model that changes every second.
@MainActor
final class AOM926TodayResponsivenessTests: XCTestCase {
    private func utc() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
                      calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    func testWorkWindowIsTheSevenDaysWorkUsesWhenTodayIsEmpty() {
        let calendar = utc()
        let now = date(2027, 1, 2, 15, 30, calendar: calendar)
        let start = AOMWorkToday.windowStart(now: now, calendar: calendar)
        XCTAssertEqual(start, date(2026, 12, 27, calendar: calendar))

        // Nothing today: the fallback shows the week from exactly this start.
        let entries: [AOMWorkLine.Kind: [AOMTodayWork.Entry]] = [.automation: [
            .init(title: "Before the window", date: start.addingTimeInterval(-1)),
            .init(title: "At the window's start", date: start),
        ]]
        let work = AOMWorkToday.work(entries, now: now, calendar: calendar)
        XCTAssertFalse(work.isToday)
        XCTAssertEqual(work.lines.map(\.title), ["At the window's start"])
    }

    func testAgentPresenceCountsWhatTheCardCanShow() {
        let now = Date()
        let own = AgentLimit(agent: .codex, minutes: 300, used: 10, resets: nil, seen: now)
        XCTAssertTrue(AgentLimitsMonitor.hasCells(limits: [own], present: [], isOn: false, addedAccounts: 0))
        XCTAssertFalse(AgentLimitsMonitor.hasCells(limits: [], present: [], isOn: false, addedAccounts: 0))
        XCTAssertTrue(AgentLimitsMonitor.hasCells(limits: [], present: [.codex], isOn: false, addedAccounts: 0))

        // A limit of a saved account is not the Mac's own agent line. It is
        // drawn only while the monitor is on and the account is added here.
        var accountOnly = own
        accountOnly.account = "account"
        accountOnly.accountTitle = "Work"
        XCTAssertFalse(AgentLimitsMonitor.hasCells(limits: [accountOnly], present: [], isOn: false, addedAccounts: 0))
        XCTAssertTrue(AgentLimitsMonitor.hasCells(limits: [accountOnly], present: [], isOn: true, addedAccounts: 1))
        XCTAssertFalse(AgentLimitsMonitor.hasCells(limits: [accountOnly], present: [], isOn: true, addedAccounts: 0))
    }

    func testLookStateHoldsTheChosenHourWithoutThePageObservingIt() {
        let look = AOMTodayLook()
        XCTAssertNil(look.hour)
        look.hour = 9.5
        XCTAssertEqual(look.hour, 9.5)
        look.hour = nil
        XCTAssertNil(look.hour)
    }

    func testForecastDaysStartAtTheFirstDayAfterToday() {
        let now = Date()
        let today = AOMSkyNow.days([], in: nil, at: now).today
        let tomorrow = AOMSkyNow.nextDay(today)
        let after = tomorrow.flatMap { AOMSkyNow.nextDay($0) }
        XCTAssertNotNil(tomorrow)
        XCTAssertNotNil(after)
        guard let tomorrow, let after else { return }

        let future = [WeatherDay(date: tomorrow, code: 0, high: 10, low: 0),
                      WeatherDay(date: after, code: 0, high: 11, low: 1)]
        // A daily list with today's row missing still starts at tomorrow.
        XCTAssertEqual(AOMSkyNow.afterToday(future, in: nil, at: now).map(\.date), [tomorrow, after])
        // With today and an older day present, only the future days remain.
        let withToday = [WeatherDay(date: today, code: 0, high: 9, low: 0)] + future
        XCTAssertEqual(AOMSkyNow.afterToday(withToday, in: nil, at: now).map(\.date), [tomorrow, after])
        XCTAssertEqual(AOMSkyNow.nextDay("2026-12-31", calendar: utc()), "2027-01-01")
    }

    /// A model that publishes on every copy, capture and automation must not
    /// be the page's own observed state, or the whole board is rebuilt with it.
    func testTodayPageHandsWorkAndMadeStatesToChildViews() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("AllOfMacOS/Views/Today/AOMTodayPage.swift"), encoding: .utf8)
        XCTAssertFalse(text.contains("@StateObject private var work = AOMWorkToday()"))
        XCTAssertFalse(text.contains("@StateObject private var made = WorkspaceValueProjection"))
        XCTAssertTrue(text.contains("private let work = AOMWorkToday.shared"))
        // The four-part header tally has since been removed; it must not come
        // back as a page-level observer.
        XCTAssertFalse(text.contains("AOMTodayStatusText"))
        XCTAssertTrue(text.contains("AOMTodayMadeRowLive"))
    }
}
