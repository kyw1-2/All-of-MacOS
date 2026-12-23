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
}
