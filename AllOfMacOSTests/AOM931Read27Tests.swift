import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 27: the first half of the day pages and AI: Today and its
/// calendar, Recap, timers, what Ask AI reads and how its chats are kept, and
/// the automation list.
@MainActor
final class AOM931Read27Tests: XCTestCase {
    private func calendar(_ zone: String) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return calendar
    }

    private func date(_ calendar: Calendar, _ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0, month: Int = 12) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second)))
    }

    // MARK: Today

    func testTheHourIsTheClocksOnADayTheClocksChange() throws {
        let newYork = try calendar("America/New_York")
        // 8 March 2026: two o'clock is three.
        let afternoon = try date(newYork, 8, 14, 30, month: 3)
        XCTAssertEqual(AOMDayRibbon.hour(afternoon, day: afternoon, calendar: newYork), 14.5)
        let seoul = try calendar("Asia/Seoul")
        let noon = try date(seoul, 24, 12)
        XCTAssertEqual(AOMDayRibbon.hour(try date(seoul, 23, 22), day: noon, calendar: seoul), -2)
        XCTAssertEqual(AOMDayRibbon.hour(try date(seoul, 25, 1, 30), day: noon, calendar: seoul), 25.5)
        XCTAssertEqual(AOMDayRibbon.clock(-2), "22:00")
        XCTAssertEqual(AOMDayRibbon.clock(25.5), "01:30")
        XCTAssertEqual(AOMDayRibbon.clock(7.75), "07:45")
        XCTAssertEqual(AOMDayRibbon.clock(of: try date(seoul, 24, 14, 29, 45), calendar: seoul), "14:29", "not yet 14:30")
    }

    func testAnEventThatBeganYesterdayIsOnTodaysRibbonWithItsOwnTimes() throws {
        let seoul = try calendar("Asia/Seoul")
        let noon = try date(seoul, 24, 12)
        func event(_ id: String, _ from: Date, _ to: Date) -> AOMDayEvent { AOMDayEvent(id: id, title: id, start: from, end: to) }
        let blocks = AOMDayRibbon.blocks(events: [
            event("night", try date(seoul, 23, 22), try date(seoul, 24, 8)),
            event("early", try date(seoul, 24, 5), try date(seoul, 24, 7)),
            event("over", try date(seoul, 23, 9), try date(seoul, 23, 10)),
            event("tomorrow", try date(seoul, 25, 9), try date(seoul, 25, 10)),
        ], day: noon, calendar: seoul)
        XCTAssertEqual(Set(blocks.map(\.title)), ["night", "early"])
        let night = try XCTUnwrap(blocks.first { $0.title == "night" })
        XCTAssertEqual([night.start, night.end], [6, 8], "drawn from the ribbon's first hour")
        XCTAssertEqual([night.begins, night.ends], [-2, 8])
        XCTAssertEqual(blocks.first { $0.title == "early" }?.begins, 5)
        XCTAssertEqual(AOMDayRibbon.blocks(events: [], focus: [(try date(seoul, 24, 13), try date(seoul, 24, 14))], focusTitle: "Break",
                                           day: noon, calendar: seoul).map(\.title), ["Break"])
    }

    func testTheCalendarIsReadAgainOnAnotherDay() {
        let day = Date(timeIntervalSince1970: 1_800_000_000), late = day.addingTimeInterval(86_390)
        let next = day.addingTimeInterval(86_400)
        func isDue(_ now: Date, on day: Date) -> Bool { AOMTodaySource.isDue(loadedAt: late, loadedDay: self.day0, day: day, now: now) }
        XCTAssertTrue(AOMTodaySource.isDue(loadedAt: nil, loadedDay: nil, day: day, now: late))
        XCTAssertFalse(isDue(late.addingTimeInterval(5), on: day))
        XCTAssertTrue(isDue(late.addingTimeInterval(20), on: next), "midnight went by")
        XCTAssertTrue(isDue(late.addingTimeInterval(300), on: day))
        XCTAssertTrue(isDue(late.addingTimeInterval(-3_600), on: day), "the clock was set back")
        XCTAssertTrue(isDue(late.addingTimeInterval(5), on: day.addingTimeInterval(-3_600)), "another time zone")
    }

    private let day0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testABreakHasItsOwnLengthAndIsNotPaused() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var plan = FocusSessionPlan(focusMinutes: 90, breakMinutes: 15, rounds: 4)
        let round = FocusRun(plan: plan, start: now)
        func line(_ run: FocusRun, awaits: Bool = false) -> [String] {
            let line = AOMTodaySource.focusLine(run, awaits: awaits, now: now)
            return [line.title, line.detail]
        }
        XCTAssertEqual(line(round), ["Focus round 1 of 4", "90 min · can pause"])
        var paused = round
        paused.pausedUntil = now.addingTimeInterval(60)
        XCTAssertEqual(line(paused), ["Focus round 1 of 4", "90 min · paused"])
        let rest = try XCTUnwrap(round.next(at: now))
        XCTAssertEqual(line(rest), ["Break", "15 min"])
        let second = try XCTUnwrap(rest.next(at: now))
        XCTAssertEqual(line(second, awaits: true), ["Focus round 2 of 4", "90 min"])
        plan.rounds = 1
        plan.protection = .untilEnd
        XCTAssertEqual(line(FocusRun(plan: plan, start: now, minutes: 50)), ["Focus", "50 min · until it ends"])
    }

    func testTheNextHoursBeginWithTheOneItIsInTheCity() throws {
        let hours = (13...20).map { WeatherHour(time: "2026-12-24T\($0):00", temperature: Double($0), code: 0, isDay: true) }
        let utc = try calendar("UTC")
        let now = try date(utc, 24, 6, 10) // ten past three in Seoul
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        XCTAssertEqual(AOMSkyNow.ahead(hours, zone: zone, now: now).first?.temperature, 15)
        XCTAssertEqual(AOMSkyNow.ahead(hours, zone: zone, now: now).count, 6)
        XCTAssertEqual(AOMSkyNow.ahead(hours, zone: utc.timeZone, now: now).count, 8, "all still to come")
        XCTAssertTrue(AOMSkyNow.ahead(hours, zone: zone, now: now.addingTimeInterval(86_400)).isEmpty)
    }

    // MARK: Recap

    /// The columns add up to the sentence above them, and last week is the
    /// seven days before, up to the same hour.
    func testTheWeekIsTheSevenDaysOnThePoster() throws {
        let seoul = try calendar("Asia/Seoul")
        let now = try date(seoul, 24, 10)
        let runs = [try date(seoul, 24, 9), try date(seoul, 18, 0, 5), // the first of the seven days
                    try date(seoul, 17, 9), try date(seoul, 11, 8), // last week, up to ten o'clock
                    try date(seoul, 17, 20), try date(seoul, 10, 23)] // neither
        func recap(since: Date? = nil) -> AOMRecap {
            AOMRecap.make(runs: runs, focus: [], made: [], firstSeen: .distantPast, runsSince: since, now: now, calendar: seoul)
        }
        XCTAssertEqual(recap().total, 2)
        XCTAssertEqual(recap().days.map(\.count).reduce(0, +), recap().total)
        XCTAssertEqual(recap().figures.first?.previous, 2)
        let full = recap(since: try date(seoul, 14, 0))
        XCTAssertNil(full.figures.first?.change, "the log no longer has all of last week")
        XCTAssertEqual(full.figures.last?.previous, 0, "copies and captures are another list")
        XCTAssertEqual(recap(since: try date(seoul, 1, 0)).figures.first?.previous, 2)
    }

    func testThePostersFileHasTheDateHere() throws {
        let seoul = try calendar("Asia/Seoul")
        XCTAssertEqual(AOMRecapPoster.fileName(for: try date(seoul, 24, 1), calendar: seoul), "Recap 2026-12-24.png")
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = seoul.timeZone
        XCTAssertEqual(AOMRecapPoster.fileName(for: try date(seoul, 24, 1), calendar: buddhist), "Recap 2026-12-24.png")
    }
}
