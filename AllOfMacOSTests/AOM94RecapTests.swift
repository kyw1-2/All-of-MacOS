import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.4 (U14): one period for every number on Recap, and hours in which nothing could run.
final class AOM94RecapTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .gmt
        calendar.locale = Locale(identifier: "en_US")
        calendar.firstWeekday = 2
        return calendar
    }()
    /// A Wednesday, 15:30 in Seoul.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 15, minute: 30)) ?? .distantPast }
    private let hour: TimeInterval = 3_600

    func testADayIsHeldAgainstTheDayBefore() {
        let runs = [now - hour, now - 5 * hour, now - 30 * hour], made = [now - 23 * hour, now - 47 * hour, now - 49 * hour]
        let recap = AOMRecap.day(runs: runs, focus: [(now - hour, 25), (now - 25 * hour, 50)], made: made, firstSeen: now - 20 * 24 * hour, now: now)
        XCTAssertEqual(recap.sentence, "In 24 hours AOM worked 3 times")
        XCTAssertEqual(recap.figures.map(\.value), [2, 25, 1])
        XCTAssertEqual(recap.figures.map(\.previous), [1, 50, 1])
        XCTAssertEqual(recap.figures.map(\.change), ["+100 % vs the day before", "\u{2212}50 % vs the day before", "Same as the day before"])
        XCTAssertEqual(recap.days.count, 8)
        XCTAssertEqual(recap.days.map(\.count).reduce(0, +), recap.total, "The columns add up to the sentence")
        XCTAssertNil(AOMRecap.day(runs: runs, focus: [], made: [], firstSeen: now - 40 * hour, now: now).figures[0].change, "AOM is two days old at most")
        XCTAssertNil(AOMRecap.day(runs: runs, focus: [], made: [], firstSeen: .distantPast, runsSince: now - 40 * hour, now: now).figures[0].change)
    }

    func testAllTimeCountsRunsTheLogNoLongerHas() {
        let runs = [now - hour, now - 8 * 24 * hour], made = [now - 2 * hour, now + hour]
        let recap = AOMRecap.everything(ran: 4_210, runs: runs, focus: [(now - 60 * 24 * hour, 25)], made: made, now: now, calendar: calendar)
        XCTAssertEqual(recap.figures.map(\.value), [4_210, 25, 1])
        XCTAssertTrue(recap.figures.allSatisfy { $0.change == nil })
        XCTAssertEqual(recap.total, 4_211)
        XCTAssertEqual(recap.days.map(\.count), [1, 2], "No columns from before the first thing AOM knows")
        XCTAssertEqual(AOMRecap.everything(ran: 0, runs: [], focus: [], made: [], now: now, calendar: calendar).days.count, 1)
    }

    func testTheHoursFollowThePeriod() {
        let runs = [now - hour, now - 25 * hour, now - 23 * hour, now - 7 * 24 * hour - hour]
        let day = AOMRecap.heat(runs: runs, span: .day, now: now, calendar: calendar)
        XCTAssertEqual(day.rows.count, 2)
        XCTAssertEqual(day.counts.joined().reduce(0, +), 2)
        XCTAssertFalse(day.canChoose(.init(row: 0, hour: 14)), "Before the 24 hours began")
        XCTAssertTrue(day.canChoose(.init(row: 0, hour: 15)))
        XCTAssertFalse(day.canChoose(.init(row: 1, hour: 16)), "Later today")
        let all = AOMRecap.heat(runs: runs, span: .all, now: now, calendar: calendar)
        XCTAssertEqual(all.rows.map(\.title).first, "Mon", "The week begins as it does here")
        XCTAssertEqual(all.counts[2][14], 2, "Every Wednesday together")
        XCTAssertEqual(all.counts[1][14], 1, "Tuesday's on its own")
        XCTAssertTrue(all.holds(now - 7 * 24 * hour - hour, in: .init(row: 2, hour: 14), calendar: calendar))
        XCTAssertFalse(all.holds(now - 25 * hour, in: .init(row: 2, hour: 14), calendar: calendar))
        for (heat, span) in [(day, AOMRecap.Span.day), (all, .all), (AOMRecap.heat(runs: runs, now: now, calendar: calendar), .week)] {
            for slot in heat.busy {
                XCTAssertEqual(runs.filter { heat.holds($0, in: slot, calendar: calendar) }.count, heat.counts[slot.row][slot.hour], "The log shows what the dot counts: \(span)")
            }
        }
    }

    func testAnHourAsleepIsNotAQuietHour() {
        let today = calendar.startOfDay(for: now)
        var rest = AOMRestLog()
        rest.begin(today + hour)
        rest.begin(today + 2 * hour)
        rest.end(today + 7.75 * hour)
        let heat = AOMRecap.heat(runs: [today + 7.8 * hour], rest: rest, now: now, calendar: calendar)
        XCTAssertEqual((0..<24).filter { heat.resting[6][$0] }, [1, 2, 3, 4, 5, 6, 7])
        XCTAssertTrue(heat.label(.init(row: 6, hour: 3)).hasSuffix("asleep or closed"))
        XCTAssertTrue(heat.label(.init(row: 6, hour: 7)).hasSuffix("1 run"), "It ran before the Mac slept again")
        XCTAssertTrue(heat.label(.init(row: 6, hour: 9)).hasSuffix("no runs"))
    }

    func testTheRestLogKeepsRestsApartAndOldOnesOut() {
        var log = AOMRestLog()
        log.end(now)
        XCTAssertTrue(log.rests.isEmpty, "AOM was killed: nobody knows since when")
        log.begin(now)
        log.end(now + hour)
        log.begin(now + hour)
        log.end(now + 2 * hour)
        XCTAssertEqual(log.rests, [DateInterval(start: now, duration: 2 * hour)])
        log.begin(now + 3 * hour)
        log.end(now + 2.5 * hour)
        XCTAssertEqual(log.rests.count, 1, "The clock was set back")
        XCTAssertNil(log.since)
        log.begin(now + 40 * 24 * hour)
        log.end(now + 41 * 24 * hour)
        XCTAssertEqual(log.rests.count, 1, "Only what Recap can show")
    }

    @MainActor func testTheRestLogIsKeptOverAQuit() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aom-rest-\(UUID().uuidString)/rest.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let first = AOMRestLogger(url: url)
        first.start(now: now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Nothing to write")
        first.stop(now: now + hour)
        let next = AOMRestLogger(url: url)
        next.start(now: now + 3 * hour)
        XCTAssertEqual(next.log.rests, [DateInterval(start: now + hour, duration: 2 * hour)])
        next.stop(now: now + 4 * hour)
    }

    func testTheLegendHasUpToFourRealCounts() {
        XCTAssertEqual(AOMRecapHeatmap.legend(0), [])
        XCTAssertEqual(AOMRecapHeatmap.legend(1), [1])
        XCTAssertEqual(AOMRecapHeatmap.legend(3), [1, 2, 3])
        XCTAssertEqual(AOMRecapHeatmap.legend(24), [1, 6, 12, 24])
    }
}
