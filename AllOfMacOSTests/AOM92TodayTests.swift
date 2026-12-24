import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 11, 12): what Today and the menu bar work out, and when.
@MainActor
final class AOM92TodayTests: XCTestCase {
    func testTheNextMeetingIsSaidAgainOnlyWhenItReadsDifferently() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func event(_ title: String, in seconds: TimeInterval) -> PaletteSchedule.Event {
            PaletteSchedule.Event(id: title, title: title, start: now.addingTimeInterval(seconds), end: now.addingTimeInterval(seconds + 3_600),
                                  isAllDay: false, calendar: "Work", location: nil, meetingLink: nil)
        }
        let standup = event("Standup", in: 610)
        let first = MeetingAlerts.Standing(event: standup, now: now)
        XCTAssertEqual(first.minutes, 11)
        XCTAssertNotEqual(first, MeetingAlerts.Standing(event: standup, now: now.addingTimeInterval(15)), "ten minutes to go")
        XCTAssertEqual(MeetingAlerts.Standing(event: standup, now: now.addingTimeInterval(15)),
                       MeetingAlerts.Standing(event: standup, now: now.addingTimeInterval(60)))
        XCTAssertNotEqual(first, MeetingAlerts.Standing(event: event("Review", in: 610), now: now))
        XCTAssertNotEqual(first, MeetingAlerts.Standing(event: standup, now: now, hasOwnItem: true))
        XCTAssertEqual(MeetingAlerts.Standing(event: nil, now: now), MeetingAlerts.Standing(event: nil, now: now.addingTimeInterval(900)))
    }

    func testATimerThatEndedWhileTheMacSleptRingsAtTheWake() throws {
        let suite = "AOM92Today-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = AOMTimers(defaults: defaults), now = Date()
        center.start(seconds: 60, label: "Tea", now: now)
        center.start(seconds: 600, label: "Rice", now: now)
        center.clockMoved(now: now.addingTimeInterval(30))
        XCTAssertEqual(center.timers.count, 2)
        center.clockMoved(now: now.addingTimeInterval(300))
        XCTAssertEqual(center.done.map(\.label), ["Tea"])
        XCTAssertEqual(center.timers.map(\.label), ["Rice"])
    }

    func testARefusedChargeLimitIsAskedForAFewMoreTimes() {
        var retry = ChargeLimitRetry(), now = Date()
        XCTAssertTrue(retry.mayTry(at: now))
        for wait in ChargeLimitRetry.waits {
            XCTAssertTrue(retry.refused(at: now))
            XCTAssertFalse(retry.mayTry(at: now.addingTimeInterval(wait - 1)))
            now += wait
            XCTAssertTrue(retry.mayTry(at: now))
        }
        XCTAssertFalse(retry.refused(at: now), "enough")
    }

    /// 11-33: an event's row joins its call when that is on or near, and shows it in Calendar otherwise.
    func testAnEventsRowJoinsItsCallOnlyNearIt() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func event(from start: Double, to end: Double, link: Bool = true) -> PaletteSchedule.Event {
            PaletteSchedule.Event(id: "e", title: "Call", start: now.addingTimeInterval(start * 60), end: now.addingTimeInterval(end * 60), isAllDay: false,
                                  calendar: "Work", location: nil, meetingLink: link ? URL(string: "https://example.com/call") : nil)
        }
        XCTAssertTrue(MeetingAlerts.joins(event(from: 90, to: 120), now: now))
        XCTAssertTrue(MeetingAlerts.joins(event(from: -40, to: 20), now: now))
        XCTAssertFalse(MeetingAlerts.joins(event(from: 180, to: 240), now: now))
        XCTAssertFalse(MeetingAlerts.joins(event(from: -60, to: -10), now: now))
        XCTAssertFalse(MeetingAlerts.joins(event(from: 10, to: 20, link: false), now: now))
    }

    /// 11-36: a day whose events are over isn't an empty one.
    func testADayThatIsOverIsNotAnEmptyOne() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_766_400_000) // 10:40
        let over = AOMDayEvent(id: "a", title: "Standup", start: now.addingTimeInterval(-3_600), end: now.addingTimeInterval(-1_800))
        XCTAssertEqual(AOMTodayBoard.nothingLeft(AOMTodayBoard.rows(events: [over], now: now, calendar: calendar)), "Nothing more today")
        XCTAssertEqual(AOMTodayBoard.nothingLeft([]), "Nothing planned today")
    }

    /// 11-34: VoiceOver reads the panel's band as one sentence.
    func testTheDaysBandIsOneSentence() {
        func block(_ id: String, _ kind: AOMRibbonBlock.Kind, _ start: Double, _ end: Double) -> AOMRibbonBlock {
            AOMRibbonBlock(id: id, kind: kind, title: id, start: start, end: end)
        }
        let day = [block("class", .classwork, 9, 10), block("lunch", .event, 12, 13), block("focus", .focus, 18.5, 19)]
        XCTAssertEqual(AOMDayRibbon.summary(day, nowHour: 11), "Today's 2 events and 1 Focus round, the next at 12:00")
        XCTAssertEqual(AOMDayRibbon.summary(day, nowHour: 14), "Today's 2 events and 1 Focus round, the next at 18:30")
        XCTAssertEqual(AOMDayRibbon.summary(day, nowHour: 18.75), "Today's 2 events and 1 Focus round, none after this")
        XCTAssertEqual(AOMDayRibbon.summary(day, nowHour: 20), "Today's 2 events and 1 Focus round, all over")
        XCTAssertNil(AOMDayRibbon.summary([], nowHour: 8))
    }

    /// 13-35: a class turns the Class context on without Meeting Alerts.
    func testAClassCountsFromTenMinutesBeforeUntilItEnds() {
        let noon = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ minutes: Double) -> Date { noon.addingTimeInterval(minutes * 60) }
        let events = [AOMDayEvent(id: "a", title: "Dentist", start: at(5), end: at(30)),
                      AOMDayEvent(id: "b", title: "영어 수업", start: at(60), end: at(110)),
                      AOMDayEvent(id: "c", title: "Class trip", start: at(0), end: at(600), allDay: true)]
        func isSoon(_ minutes: Double) -> Bool { AOMContextState.isClassSoon(events, now: at(minutes)) }
        XCTAssertEqual([0, 49, 50, 80, 110].map(isSoon), [false, false, true, true, false])
        XCTAssertEqual(AOMContextState.nextClassChange(events, now: at(0)), at(50))
        XCTAssertEqual(AOMContextState.nextClassChange(events, now: at(50)), at(110))
        XCTAssertNil(AOMContextState.nextClassChange(events, now: at(110)))
    }
}
